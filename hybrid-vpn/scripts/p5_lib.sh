# P5 스크립트 공용 값 · 함수(bash · CI 러너 기준). 각 p5_*.sh가 source 한다.
# 결과는 GitHub 주석(::notice · ::error)과 기록/p5_ci_<실행 번호>/results.env(키=값)에 같이 남긴다.
# 개인키는 $KEYS(러너 임시 디렉터리)에만 있고 기록 폴더에는 들어가지 않는다.
set -euo pipefail
exec 3>&1 # 원래 표준출력 — $(...) 안에서 부른 함수의 주석도 여기로 내보낸다
P5="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB="$(cd "$P5/.." && pwd)"
OUT="$LAB/기록/p5_ci_${GITHUB_RUN_ID:-local}"
mkdir -p "$OUT"
RES="$OUT/results.env"
KEYS="${RUNNER_TEMP:-/tmp}/p5keys"
IMG=p5-net:ci
CLUSTER=p5-cloud
NODE="${CLUSTER}-control-plane"
NS=p5
KC=(kubectl --context "kind-$CLUSTER" -n "$NS")

# 주소 계획(README 「구성」과 같음)
ONPREM_NET=10.10.0.0/24
ONPREM_GW=10.10.0.2
SVC_IP=10.10.0.10
SVC_PORT=8080
ADMIN_PORT=9090
CLIENT_IP=10.10.0.20
WAN_NET=203.0.113.0/24
WAN_ONPREM=203.0.113.10
WAN_CLOUD=203.0.113.20
KIND_NET=172.30.0.0/24
KIND_RANGE=172.30.0.0/25
CLOUD_GW=172.30.0.200
POD_NET=10.244.0.0/16
WG_NET=10.99.0.0/24
WG_ONPREM=10.99.0.1
WG_CLOUD=10.99.0.2
WG_PORT=51820
WG_MTU=1420
NODEPORT=30080
GW_ONPREM=p5-gw-onprem
GW_CLOUD=p5-gw-cloud
SVC=p5-onprem-svc
CLIENT=p5-onprem-client

now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
ms() { date -u +%s%3N; }

# 주석 값 정리: % → %25, 줄바꿈 → 공백
_esc() { printf '%s' "$1" | tr '\r\n' '  ' | sed 's/%/%25/g'; }

# note 이름 값 — 주석 한 줄 + results.env 한 줄
note() {
	echo "::notice title=P5 $1::$(_esc "$2")" >&3
	printf '%s=%s\n' "$1" "$(printf '%s' "$2" | tr '\r\n' '  ')" >>"$RES"
}

# kv 이름 값 — results.env에만
kv() { printf '%s=%s\n' "$1" "$(printf '%s' "$2" | tr '\r\n' '  ')" >>"$RES"; }

# fail 이름 값 — 오류 주석을 남기고 멈춘다
fail() {
	echo "::error title=P5 $1::$(_esc "$2")" >&3
	printf 'FAIL %s=%s\n' "$1" "$(printf '%s' "$2" | tr '\r\n' '  ')" >>"$RES"
	exit 1
}

# get 이름 — results.env에서 마지막 값
get() { { grep -E "^$1=" "$RES" || true; } | tail -1 | cut -d= -f2-; }

# 오류가 난 줄 · 명령을 남긴다(기록 가지만 보고 고칠 수 있게)
_on_err() {
	local rc=$? line=$1 cmd=$2
	echo "::error title=P5 $(basename "$0") line $line::rc=$rc $(_esc "$cmd")" >&3
	printf 'ERR %s:%s rc=%s cmd=%s\n' "$(basename "$0")" "$line" "$rc" "$cmd" >>"$RES"
}
trap '_on_err $LINENO "$BASH_COMMAND"' ERR

# dx 컨테이너 명령… — docker exec
dx() { docker exec "$@"; }

# pod_curl URL [제한초] — toolbox 파드에서 curl. 본문을 출력하고 curl 종료코드를 돌려준다
pod_curl() { "${KC[@]}" exec toolbox -- curl -sS -m "${2:-3}" "$1"; }

# client_curl URL [제한초] — 온프레미스 클라이언트 컨테이너에서 curl
client_curl() { dx "$CLIENT" curl -sS -m "${2:-3}" "$1"; }

# try 명령… — set -e에 걸리지 않게 실행. 종료코드는 $RC, 출력(표준출력+오류)은 $RC_OUT
try() {
	RC=0
	RC_OUT=$("$@" 2>&1) || RC=$?
}

# wait_until 초 명령… — 명령이 성공할 때까지 0.5초 간격으로 다시 시도
wait_until() {
	local limit=$1 i
	shift
	for ((i = 0; i < limit * 2; i++)); do
		if "$@" >/dev/null 2>&1; then return 0; fi
		sleep 0.5
	done
	return 1
}

# handshake_age 게이트웨이 — 마지막 핸드셰이크 뒤 지난 초(없으면 빈 값)
handshake_age() {
	local t
	t=$(dx "$1" wg show wg0 latest-handshakes 2>/dev/null | awk '{print $2}' | sort -n | tail -1)
	if [ -n "$t" ] && [ "$t" != 0 ]; then echo $(($(date +%s) - t)); fi
}

# tunnel_ok — 양쪽 요청이 모두 성공하는지
tunnel_ok() {
	pod_curl "http://$SVC_IP:$SVC_PORT/healthz" 2 >/dev/null &&
		client_curl "http://$NODE_IP:$NODEPORT/healthz" 2 >/dev/null
}

# nft_counter 게이트웨이 주석 — 그 주석이 붙은 규칙의 packets 값
nft_counter() {
	dx "$1" nft list chain inet p5 forward 2>/dev/null |
		awk -v c="\"$2\"" '!done && $0 ~ c { for (i = 1; i <= NF; i++) if ($i == "packets") { print $(i + 1); done = 1; break } }'
	# awk가 중간에 끝나면 앞 명령이 SIGPIPE(141)로 끝나 pipefail에 걸리므로 입력을 끝까지 읽는다
}

# wan_ports_no_ipv6 — 러너 쪽 WAN 브리지 포트(veth)의 IPv6를 끈다(링크 로컬 RS가 WAN 캡처에 섞이지 않게)
wan_ports_no_ipv6() {
	local p n out=""
	for p in /sys/class/net/br-p5wan/brif/*; do
		[ -e "$p" ] || continue
		n=$(basename "$p")
		sudo sysctl -qw "net.ipv6.conf.$n.disable_ipv6=1" || true
		out="$out $n=$(cat "/proc/sys/net/ipv6/conf/$n/disable_ipv6" 2>/dev/null || echo '?')"
	done
	echo "${out# }"
}

# gw_if 게이트웨이 주소 — 그 주소가 붙은 인터페이스 이름
gw_if() {
	dx "$1" ip -o -4 addr show | awk -v ip="$2" '{split($4, a, "/"); if (a[1] == ip) print $2}'
}

# node_ip — kind 노드의 p5-cloud 망 주소
node_ip() { docker inspect -f '{{(index .NetworkSettings.Networks "p5-cloud").IPAddress}}' "$NODE"; }

# 앞 단계에서 정한 kind 노드 주소(p5_0_up.sh가 results.env에 남김)
NODE_IP="$(get node_ip)"
