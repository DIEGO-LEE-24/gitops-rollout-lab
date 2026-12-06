# P4 스크립트 공용 함수(bash · CI 러너 기준). 각 p4_*.sh가 source 한다.
# 결과는 GitHub 주석(::notice · ::error)과 기록/p4_ci_<실행 번호>/results.env(키=값)에 같이 남긴다.
# OpenSearch는 러너에서 NodePort(127.0.0.1:30920)로 부른다 — 파드가 바뀌어도 연결 경로가 그대로다.
set -euo pipefail
exec 3>&1 # 원래 표준출력 — $(...) 안에서 부른 함수의 주석도 여기로 내보낸다
P4="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB="$(cd "$P4/.." && pwd)"
OUT="$LAB/기록/p4_ci_${GITHUB_RUN_ID:-local}"
mkdir -p "$OUT"
RES="$OUT/results.env"
CLUSTER=p4-search
NS=p4-search
KC=(kubectl --context "kind-$CLUSTER" -n "$NS")
OS=http://127.0.0.1:30920
S3_URL=http://127.0.0.1:30707
INDEX=p4-events
BUCKET=p4-snapshots
REPO=p4-s3
IMAGE=p4-opensearch:3.10.1-s3
TOOL=(python3 "$P4/tools/p4tool.py")
WORK="${RUNNER_TEMP:-/tmp}/p4"
mkdir -p "$WORK"

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
now_ms() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
epoch() { date +%s.%3N; }
# since 시작epoch [끝epoch] — 경과 초(소수 1자리)
since() { awk -v a="$1" -v b="${2:-$(date +%s.%3N)}" 'BEGIN{printf "%.1f", b-a}'; }
kst() { TZ=Asia/Seoul date -d "$1" '+%Y-%m-%d %H:%M:%S KST'; }

# 주석 값 정리: % → %25, 줄바꿈 → 공백
_esc() { printf '%s' "$1" | tr '\r\n' '  ' | sed 's/%/%25/g'; }

# note 이름 값 — 주석 한 줄 + results.env 한 줄
note() {
	echo "::notice title=P4 $1::$(_esc "$2")" >&3
	printf '%s=%s\n' "$1" "$2" >>"$RES"
}

# kv 이름 값 — results.env에만(주석 없음)
kv() { printf '%s=%s\n' "$1" "$2" >>"$RES"; }

# fail 이름 값 — 오류 주석을 남기고 멈춘다
fail() {
	echo "::error title=P4 $1::$(_esc "$2")" >&3
	printf 'FAIL %s=%s\n' "$1" "$2" >>"$RES"
	exit 1
}

# get 이름 — results.env에서 마지막 값
get() { grep -E "^$1=" "$RES" | tail -1 | cut -d= -f2-; }

# osreq 메서드 경로 [JSON 본문] — 응답 본문을 출력. 연결 실패 · HTTP 400 이상이면 1(본문은 그대로 출력)
osreq() {
	local m=$1 p=$2 body=${3:-} code tmp
	tmp=$(mktemp)
	if [ -n "$body" ]; then
		code=$(curl -sS -m "${OS_TIMEOUT:-60}" -o "$tmp" -w '%{http_code}' -X "$m" -H 'Content-Type: application/json' --data-binary "$body" "$OS$p" 2>"$tmp.err") || code=000
	else
		code=$(curl -sS -m "${OS_TIMEOUT:-60}" -o "$tmp" -w '%{http_code}' -X "$m" "$OS$p" 2>"$tmp.err") || code=000
	fi
	cat "$tmp"
	[ "$code" = 000 ] && cat "$tmp.err" >&2
	rm -f "$tmp" "$tmp.err"
	[ "$code" != 000 ] && [ "$code" -lt 400 ]
}

# osjq 경로 jq식 — GET 결과에서 값 하나(실패하면 빈 값)
osjq() { osreq GET "$1" 2>/dev/null | jq -r "$2" 2>/dev/null || true; }

# wait_green 초 [이름] — green이 될 때까지(서버 쪽 대기). 실패하면 상태를 기록하고 1
wait_green() {
	local t=$1 out
	if out=$(OS_TIMEOUT=$((t + 15)) osreq GET "/_cluster/health?wait_for_status=green&wait_for_no_initializing_shards=true&timeout=${t}s"); then
		return 0
	fi
	echo "wait_green ${t}s 실패: $out" >&2
	return 1
}

# state 이름 — 클러스터 상태 사진을 $OUT/이름.*.txt로
state() {
	local n=$1
	{
		echo "## $(now_ms) _cluster/health"
		osreq GET '/_cluster/health?pretty' || true
		echo "## _cat/nodes"
		osreq GET '/_cat/nodes?v&h=name,ip,node.role,heap.max,heap.percent,ram.percent,cpu,version' || true
		echo "## _cat/cluster_manager"
		osreq GET '/_cat/cluster_manager?v' || true
		echo "## _cat/shards/$INDEX"
		osreq GET "/_cat/shards/$INDEX?v&h=index,shard,prirep,state,docs,store,node,unassigned.reason" || true
		echo "## _cat/allocation"
		osreq GET '/_cat/allocation?v' || true
		echo "## pods"
		"${KC[@]}" get pods -l app=opensearch -o wide 2>&1 || true
	} >"$OUT/$n.state.txt" 2>&1
}

# cluster_manager — 현재 선출된 cluster manager 노드 이름
cluster_manager() { osreq GET '/_cat/cluster_manager?h=node' 2>/dev/null | tr -d '[:space:]'; }

# doc_count — 색인 문서 수(실패하면 빈 값)
doc_count() { osjq "/$INDEX/_count" .count; }

# pod_uid 파드 — 파드 UID(없으면 빈 값)
pod_uid() { "${KC[@]}" get pod "$1" -o jsonpath='{.metadata.uid}' 2>/dev/null || true; }

# wait_new_pod 파드 옛UID 초 — 같은 이름 · 새 UID 파드가 Ready가 될 때까지
wait_new_pod() {
	local pod=$1 old=$2 limit=$3 i uid ready
	for ((i = 0; i < limit * 2; i++)); do
		uid=$(pod_uid "$pod")
		if [ -n "$uid" ] && [ "$uid" != "$old" ]; then
			ready=$("${KC[@]}" get pod "$pod" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
			[ "$ready" = True ] && return 0
		fi
		sleep 0.5
	done
	return 1
}

# wait_joined 노드이름 초 — _cat/nodes에 이름이 보이고 노드 수가 3일 때까지
wait_joined() {
	local name=$1 limit=$2 i names
	for ((i = 0; i < limit * 2; i++)); do
		names=$(OS_TIMEOUT=3 osreq GET '/_cat/nodes?h=name' 2>/dev/null | tr -d ' ' | sort | tr '\n' ' ' || true)
		if grep -qw -- "$name" <<<"$names" && [ "$(wc -w <<<"$names")" -eq 3 ]; then return 0; fi
		sleep 0.5
	done
	return 1
}

# watchers_start 접두사 — 상태 감시(0.5초) + 검색 루프(5회/초)를 뒤에서 돌린다
watchers_start() {
	local pfx=$1
	STOP="$WORK/$pfx.stop"
	rm -f "$STOP"
	"${TOOL[@]}" hwatch --url "$OS" --interval 0.5 --out "$OUT/$pfx.health.csv" --stop-file "$STOP" &
	HPID=$!
	"${TOOL[@]}" qloop --url "$OS" --index "$INDEX" --rate 5 --timeout 3 --out "$OUT/$pfx.queries.csv" --stop-file "$STOP" &
	QPID=$!
	trap 'touch "$STOP"; wait $HPID $QPID 2>/dev/null || true' EXIT
}

watchers_stop() {
	touch "$STOP"
	wait "$HPID" "$QPID" 2>/dev/null || true
	trap - EXIT
}

# evict 파드 [dry] — 축출 API(PDB를 따름). 성공 0 · 거부면 1과 서버 메시지
evict() {
	local pod=$1 dry=${2:-} opts=""
	[ -n "$dry" ] && opts=',"deleteOptions":{"dryRun":["All"]}'
	printf '{"apiVersion":"policy/v1","kind":"Eviction","metadata":{"name":"%s","namespace":"%s"}%s}' "$pod" "$NS" "$opts" |
		kubectl --context "kind-$CLUSTER" create --raw "/api/v1/namespaces/$NS/pods/$pod/eviction" -f - 2>&1
}

# s3cli 인자… — 러너의 AWS CLI로 저장소(NodePort)에. 자격 증명은 Secret에서 읽고 출력하지 않는다
s3cli() {
	local sk
	sk=$("${KC[@]}" get secret s3-cred -o jsonpath='{.data.secret}' | base64 -d)
	printf '[default]\ns3 =\n  addressing_style = path\n' >"$WORK/aws.cfg"
	AWS_ACCESS_KEY_ID=p4lab AWS_SECRET_ACCESS_KEY="$sk" AWS_DEFAULT_REGION=us-east-1 AWS_CONFIG_FILE="$WORK/aws.cfg" \
		AWS_EC2_METADATA_DISABLED=true AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required \
		aws --endpoint-url "$S3_URL" "$@"
}
