#!/bin/sh
# P5 게이트웨이(온프레미스 · 클라우드 공용): WireGuard wg0 · 경로 · 방화벽(nftables).
# 사용: p5gw entry | up | down | show
#   entry  컨테이너 시작 때: 기본 경로(fail-closed) → 방화벽 → 터널 → 대기(TERM 받으면 터널 내리고 끝)
#   up     wg0을 새로 만들고 상대 사이트 대역 경로를 wg0으로
#   down   wg0 삭제(경로도 같이 사라지고 metric 1000 unreachable 경로만 남음 → 밑단으로 새지 않음)
#   show   주소 · 경로 · wg 상태(개인키는 표시 안 됨) · nft 규칙(카운터 포함)
# 환경 변수(docker create -e): ROLE WG_ADDR WG_PORT WG_MTU KEEPALIVE PEER_ENDPOINT PEER_ALLOWED
#   REMOTE_NETS(공백 구분) EXTRA_ROUTES(; 구분 · 선택) FW(onprem|cloud)
#   온프레미스 방화벽만: ONPREM_NET SVC_IP SVC_PORT CLOUD_NETS(쉼표 구분)
# 키: /keys/private.key(읽기 전용 마운트 · 러너에서 실행 때 만듦) · /keys/peer.pub
set -eu

WG_KEY="${WG_KEY:-/keys/private.key}"
KEEPALIVE="${KEEPALIVE:-5}"

log() { echo "p5gw[$ROLE] $(date -u +%H:%M:%S) $*"; }

base() {
	[ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ] || {
		log "ip_forward=0"
		exit 1
	}
	for n in $REMOTE_NETS; do ip route replace unreachable "$n" metric 1000; done
	if [ -n "${EXTRA_ROUTES:-}" ]; then
		old_ifs=$IFS
		IFS=';'
		for r in $EXTRA_ROUTES; do
			IFS=$old_ifs
			# shellcheck disable=SC2086 # 경로 문자열은 단어로 나눠 넘긴다
			ip route replace $r
			IFS=';'
		done
		IFS=$old_ifs
	fi
	log "base routes ok"
}

fw_onprem() {
	nft -f - <<EOF
table inet p5
delete table inet p5
table inet p5 {
	set cloud_nets {
		type ipv4_addr
		flags interval
		elements = { $CLOUD_NETS }
	}
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related counter accept comment "established"
		iifname "wg0" ip saddr @cloud_nets ip daddr $SVC_IP tcp dport $SVC_PORT ct state new counter accept comment "cloud-to-svc-allow"
		iifname "wg0" counter reject with icmpx admin-prohibited comment "cloud-other-deny"
		oifname "wg0" ip saddr $ONPREM_NET counter accept comment "onprem-to-cloud-allow"
		counter comment "default-drop"
	}
}
EOF
}

fw_cloud() {
	nft -f - <<EOF
table inet p5
delete table inet p5
table inet p5 {
	chain forward {
		type filter hook forward priority filter; policy accept;
		iifname "wg0" counter comment "from-onprem"
		oifname "wg0" counter comment "to-onprem"
	}
}
EOF
}

fw() {
	case "${FW:-}" in
	onprem) fw_onprem ;;
	cloud) fw_cloud ;;
	*) log "FW 값 없음 — 방화벽 건너뜀" ;;
	esac
	# 터널 MTU(1420)에 맞춰 SYN의 MSS를 줄인다(경로 MTU 기준). 실패해도 PMTUD로 동작은 하므로 기록만 남김.
	if [ -n "${FW:-}" ]; then
		if nft 'insert rule inet p5 forward tcp flags & (syn | rst) == syn tcp option maxseg size set rt mtu comment "mss-clamp"'; then
			log "mss clamp ok"
		else
			log "mss clamp 실패(커널 모듈 확인)"
		fi
	fi
	log "firewall ok (${FW:-none})"
}

up() {
	ip link del wg0 2>/dev/null || true
	ip link add wg0 type wireguard
	wg set wg0 listen-port "$WG_PORT" private-key "$WG_KEY" \
		peer "$(cat /keys/peer.pub)" endpoint "$PEER_ENDPOINT" \
		allowed-ips "$PEER_ALLOWED" persistent-keepalive "$KEEPALIVE"
	ip addr add "$WG_ADDR" dev wg0
	ip link set wg0 mtu "$WG_MTU" up
	for n in $REMOTE_NETS; do ip route replace "$n" dev wg0; done
	log "wg0 up ($WG_ADDR mtu $WG_MTU peer $PEER_ENDPOINT)"
}

down() {
	ip link del wg0 2>/dev/null || true
	log "wg0 down"
}

show() {
	echo "## ip -br addr"
	ip -br addr
	echo "## ip route"
	ip route
	echo "## wg show"
	wg show 2>&1 || true
	echo "## nft list ruleset"
	nft list ruleset 2>&1 || true
	echo "## sysctl"
	echo "ip_forward=$(cat /proc/sys/net/ipv4/ip_forward) rp_filter(all)=$(cat /proc/sys/net/ipv4/conf/all/rp_filter)"
}

entry() {
	base
	fw
	up
	log "ready"
	trap 'down; exit 0' TERM INT
	while :; do
		sleep 3600 &
		wait $! || true
	done
}

case "${1:-}" in
entry | up | down | show | fw | base) "$1" ;;
*)
	echo "사용: p5gw entry|up|down|show" >&2
	exit 2
	;;
esac
