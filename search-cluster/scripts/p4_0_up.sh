#!/usr/bin/env bash
# P4-0: kind(제어 1 + 작업 3) → 이미지 적재(작업 노드 3대) → S3 호환 저장소 + 버킷 → OpenSearch 3노드 → green.
source "$(dirname "$0")/p4_lib.sh"
kv cluster_start "$(now)"

# OpenSearch 부트스트랩 검사(vm.max_map_count ≥ 262144). kind 노드는 러너 커널을 같이 쓴다.
mmc=$(sysctl -n vm.max_map_count)
if [ "$mmc" -lt 262144 ]; then sudo sysctl -q -w vm.max_map_count=262144; fi
kv vm_max_map_count "$mmc → $(sysctl -n vm.max_map_count)"

t=$(epoch)
kind create cluster --name "$CLUSTER" --config "$P4/k8s/kind.yaml" --wait 180s
note kind "노드 $(kubectl --context "kind-$CLUSTER" get nodes --no-headers | wc -l)개($(kubectl --context "kind-$CLUSTER" get nodes --no-headers | awk '{print $1"="$3}' | tr '\n' ' ')) · kubelet $(kubectl --context "kind-$CLUSTER" get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}') · $(since "$t")초"

t=$(epoch)
kind load docker-image "$IMAGE" --name "$CLUSTER" --nodes "$CLUSTER-worker,$CLUSTER-worker2,$CLUSTER-worker3"
note image-load "$IMAGE → 작업 노드 3대 · $(since "$t")초 · 러너 디스크 남음 $(df -h / | awk 'NR==2{print $4" ("$5" 사용)"}')"

kubectl --context "kind-$CLUSTER" create namespace "$NS"
# 저장소 자격 증명은 실행 때마다 무작위(값은 출력하지 않음)
sk=$(openssl rand -hex 24)
echo "::add-mask::$sk"
"${KC[@]}" create secret generic s3-cred --from-literal=access=p4lab --from-literal=secret="$sk" >/dev/null
unset sk
sed -e 's/namespace: p2-artifacts/namespace: p4-search/' "$LAB/artifacts-pipeline/k8s/storage.yaml" | "${KC[@]}" apply -f -
"${KC[@]}" apply -f "$P4/k8s/s3-access.yaml"
if ! "${KC[@]}" rollout status deploy/s3 --timeout=180s; then
	"${KC[@]}" describe pods -l app=s3 >"$OUT/s3.describe.txt" 2>&1 || true
	fail s3-up "저장소 파드가 180초 안에 준비되지 않음 · $(tail -c 400 "$OUT/s3.describe.txt")"
fi
ok=""
for i in $(seq 1 20); do
	if out=$(s3cli s3api create-bucket --bucket "$BUCKET" 2>&1); then ok=1; break; fi
	sleep 2
done
[ -n "$ok" ] || fail bucket "버킷 만들기 실패: $out"
s3pod=$("${KC[@]}" get pods -l app=s3 -o jsonpath='{.items[0].metadata.name}')
note storage "versitygw v1.11.0(P2 storage.yaml 재사용) pod=$s3pod · 노드 $("${KC[@]}" get pod "$s3pod" -o jsonpath='{.spec.nodeName}') · 버킷 $BUCKET 만듦 · $(aws --version 2>&1 | cut -d' ' -f1)"

# OpenSearch
t=$(epoch)
"${KC[@]}" apply -f "$P4/k8s/opensearch.yaml"
if ! "${KC[@]}" rollout status sts/opensearch --timeout=420s; then
	fail opensearch-up "StatefulSet이 420초 안에 준비되지 않음 · $("${KC[@]}" get pods -l app=opensearch --no-headers 2>&1 | tr '\n' ' ')"
fi
t_ready=$(since "$t")
for i in $(seq 1 60); do
	curl -fsS -m 3 "$OS/" >/dev/null 2>&1 && break
	sleep 2
done
wait_green 240 || { state p4_0_fail; fail green "처음 green이 되지 않음 · $(osjq '/_cluster/health' -c)"; }
note opensearch-up "3노드 Ready $t_ready초 · green $(since "$t")초(apply부터)"

ver=$(osjq / .version.number)
cm=$(cluster_manager)
nodes=$(osreq GET '/_cat/nodes?h=name,node.role,heap.max' | sort | tr -s ' ' | tr '\n' ';')
placement=$("${KC[@]}" get pods -l app=opensearch -o jsonpath='{range .items[*]}{.metadata.name}={.spec.nodeName} {end}')
distinct=$("${KC[@]}" get pods -l app=opensearch -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | wc -l)
plugins=$(osreq GET '/_cat/plugins?h=component' | sort -u | wc -l)
has_s3=$(osreq GET '/_cat/plugins?h=component' | grep -c '^repository-s3' || true)
pdb=$("${KC[@]}" get pdb opensearch -o jsonpath='maxUnavailable={.spec.maxUnavailable} disruptionsAllowed={.status.disruptionsAllowed} currentHealthy={.status.currentHealthy}')
note cluster "OpenSearch $ver · cluster manager $cm · 노드 $nodes"
note placement "$placement(서로 다른 작업 노드 $distinct대)"
note plugins "플러그인 종류 $plugins개(노드당) · repository-s3 노드 $has_s3개 · 보안 플러그인 끔(DISABLE_SECURITY_PLUGIN=true)"
note pdb "$pdb"
[ "$distinct" -eq 3 ] || fail placement "파드가 서로 다른 노드 3대에 있지 않음: $placement"
[ "$has_s3" -eq 3 ] || fail plugins "repository-s3가 노드 3개 모두에 없음"
image_id=$("${KC[@]}" get pod opensearch-0 -o jsonpath='{.status.containerStatuses[0].imageID}')
kv os_image_id "$image_id"
kv os_version "$ver"
state p4_0_up
kv cluster_ready "$(now)"
