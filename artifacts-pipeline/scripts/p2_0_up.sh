#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2-0: kind 클러스터 + 이미지 적재 + S3 호환 저장소(PVC) + 버킷.
source "$(dirname "$0")/p2_lib.sh"
kv cluster_start "$(now)"
kind create cluster --name "$CLUSTER" --wait 120s
kind load docker-image p2-artifacts:ci --name "$CLUSTER"
kubectl --context "kind-$CLUSTER" create namespace "$NS"
# 자격 증명은 실행 때마다 무작위(값은 출력하지 않음)
"${KC[@]}" create secret generic s3-cred --from-literal=access=p2lab --from-literal=secret="$(openssl rand -hex 24)" >/dev/null
"${KC[@]}" apply -f "$P2/k8s/storage.yaml"
if ! "${KC[@]}" rollout status deploy/s3 --timeout=180s; then
	"${KC[@]}" describe pods -l app=s3 >"$OUT/s3.describe.txt" 2>&1 || true
	"${KC[@]}" logs deploy/s3 --tail=50 >"$OUT/s3.log" 2>&1 || true
	echo "::error title=P2 s3 events::$(_esc "$(tail -c 700 "$OUT/s3.describe.txt")")"
	fail s3-up "저장소 파드가 180초 안에 준비되지 않음 · 로그 끝: $(tail -c 400 "$OUT/s3.log")"
fi
"${KC[@]}" apply -f "$P2/k8s/toolbox.yaml"
"${KC[@]}" wait --for=condition=Ready pod/toolbox --timeout=120s

ok=""
for i in $(seq 1 15); do
	if out=$(tool mkbucket 2>&1); then ok=1; break; fi
	sleep 2
done
[ -n "$ok" ] || fail bucket "버킷 만들기 실패: $out · 저장소 로그: $("${KC[@]}" logs deploy/s3 --tail=20 2>&1 | tail -c 400)"

pod=$("${KC[@]}" get pods -l app=s3 -o jsonpath='{.items[0].metadata.name}')
image_id=$("${KC[@]}" get pod "$pod" -o jsonpath='{.status.containerStatuses[0].imageID}')
pv=$("${KC[@]}" get pvc s3-data -o jsonpath='{.spec.volumeName}')
sc=$("${KC[@]}" get pvc s3-data -o jsonpath='{.spec.storageClassName}')
kv s3_pod_0 "$pod"
kv s3_pv "$pv"
note storage "versitygw v1.11.0 pod=$pod · pvc s3-data → $pv ($sc) · $out"
note storage-image "$image_id"
note node "$(kubectl --context "kind-$CLUSTER" get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}') · image p2-artifacts:ci $(docker image inspect p2-artifacts:ci --format '{{.Id}}' | cut -c1-19)"
kv cluster_ready "$(now)"
