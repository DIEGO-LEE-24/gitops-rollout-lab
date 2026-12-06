#!/usr/bin/env bash
# P5-2: 암호화 증거. 온프레미스 게이트웨이의 WAN 쪽과 LAN 쪽에서 동시에 패킷을 잡고,
#       표지 문자열을 실은 요청을 양방향으로 보낸다.
#       기대: WAN = IPv4는 전부 UDP 51820 · 표지 0회 / LAN = 표지 보임.
source "$(dirname "$0")/p5_lib.sh"
kv s2_start "$(now)"
MARKER="P5MARK-$(openssl rand -hex 6)"
kv s2_marker "$MARKER"
WAN_IF=$(gw_if "$GW_ONPREM" "$WAN_ONPREM")
LAN_IF=$(gw_if "$GW_ONPREM" "$ONPREM_GW")
[ -n "$WAN_IF" ] && [ -n "$LAN_IF" ] || fail s2-if "인터페이스를 못 찾음 WAN=$WAN_IF LAN=$LAN_IF"
kv s2_ifaces "WAN=$WAN_IF LAN=$LAN_IF"

dx "$GW_ONPREM" rm -f /tmp/wan.pcap /tmp/lan.pcap
dx -d "$GW_ONPREM" tcpdump -i "$WAN_IF" -nn -U -Z root -w /tmp/wan.pcap
dx -d "$GW_ONPREM" tcpdump -i "$LAN_IF" -nn -U -Z root -w /tmp/lan.pcap tcp port "$SVC_PORT" or tcp port "$NODEPORT"
sleep 2
kv s2_capture_from "$(now)"
try pod_curl "http://$SVC_IP:$SVC_PORT/echo?m=$MARKER" 3
c2o_rc=$RC
c2o_out=$RC_OUT
try client_curl "http://$NODE_IP:$NODEPORT/echo?m=$MARKER" 3
o2c_rc=$RC
o2c_out=$RC_OUT
sleep 2
kv s2_capture_to "$(now)"
dx "$GW_ONPREM" pkill -INT tcpdump || true
sleep 1
docker cp "$GW_ONPREM:/tmp/wan.pcap" "$OUT/s2_wan.pcap"
docker cp "$GW_ONPREM:/tmp/lan.pcap" "$OUT/s2_lan.pcap"
[ "$c2o_rc" = 0 ] || fail s2-c2o "표지 요청 실패 rc=$c2o_rc $c2o_out"
[ "$o2c_rc" = 0 ] || fail s2-o2c "표지 요청 실패 rc=$o2c_rc $o2c_out"

# 읽기는 같은 이미지의 tcpdump로(러너에 tcpdump 설치 안 함)
pc() { dx "$GW_ONPREM" sh -c "tcpdump -nn -r $1 $2 2>/dev/null | wc -l" | tr -d ' '; }
wan_total=$(pc /tmp/wan.pcap "")
wan_wg=$(pc /tmp/wan.pcap "'udp port $WG_PORT'")
wan_ip=$(pc /tmp/wan.pcap "ip")
wan_other_ip=$(pc /tmp/wan.pcap "'ip and not udp port $WG_PORT'")
wan_arp=$(pc /tmp/wan.pcap "arp")
wan_ip6=$(pc /tmp/wan.pcap "ip6")
lan_total=$(pc /tmp/lan.pcap "")
count_marker() { { grep -a -o "$MARKER" "$1" || true; } | wc -l | tr -d ' '; }
wan_marker=$(count_marker "$OUT/s2_wan.pcap")
lan_marker=$(count_marker "$OUT/s2_lan.pcap")
dx "$GW_ONPREM" sh -c 'tcpdump -nn -e -r /tmp/wan.pcap 2>/dev/null' >"$OUT/s2_wan.txt" || true
dx "$GW_ONPREM" sh -c 'tcpdump -nn -A -r /tmp/lan.pcap 2>/dev/null' >"$OUT/s2_lan.txt" || true
mss=$(dx "$GW_ONPREM" sh -c "tcpdump -nn -r /tmp/lan.pcap 'tcp[tcpflags] & tcp-syn != 0' 2>/dev/null" |
	{ grep -o 'mss [0-9]*' || true; } | sort | uniq -c | awk '{printf "%s%s×%s", (NR>1?", ":""), $3, $1}')
wan_sizes=$(awk '/UDP, length/ {print $NF}' "$OUT/s2_wan.txt" | sort -n | uniq -c | sort -rn | awk 'NR <= 5 {printf "%s%s×%s", (NR>1?", ":""), $2, $1}')

for k in wan_total wan_wg wan_ip wan_other_ip wan_arp wan_ip6 lan_total wan_marker lan_marker; do kv "s2_$k" "${!k}"; done
kv s2_lan_syn_mss "$mss"
kv s2_wan_udp_len_top "$wan_sizes"

[ "$wan_total" -gt 0 ] || fail s2-wan-empty "WAN에서 잡힌 패킷 0개"
[ "$wan_other_ip" = 0 ] || fail s2-wan-plain "WAN에 UDP $WG_PORT 아닌 IPv4 $wan_other_ip개 · $(head -c 500 "$OUT/s2_wan.txt")"
[ "$wan_marker" = 0 ] || fail s2-wan-marker "WAN 캡처에 표지가 $wan_marker회 보임"
[ "$lan_marker" -gt 0 ] || fail s2-lan-marker "LAN 캡처에 표지가 없음(캡처 위치 확인)"
note s2_wan "WAN($WAN_IF) 패킷 $wan_total개 = UDP $WG_PORT $wan_wg개 + 그 밖의 IPv4 $wan_other_ip개 + ARP $wan_arp개 + IPv6 $wan_ip6개 · 표지 $wan_marker회 · UDP 길이 상위 [$wan_sizes]"
note s2_lan "LAN($LAN_IF · tcp $SVC_PORT/$NODEPORT) 패킷 $lan_total개 · 표지 $lan_marker회 · 터널을 지난 SYN의 MSS [$mss]"
kv s2_end "$(now)"
