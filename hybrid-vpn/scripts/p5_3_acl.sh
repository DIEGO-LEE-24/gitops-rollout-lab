#!/usr/bin/env bash
# P5-3: 온프레미스 게이트웨이 방화벽(nftables forward). 터널로 들어온 요청은
#       「출발지가 클라우드 대역(노드 172.30.0.0/24 · 파드 10.244.0.0/16) + 목적지 서비스 8080」만 허용, 나머지는 거부.
#   A1 클라우드 파드 → 서비스 8080             허용 기대
#   A2 클라우드 파드 → 서비스 관리 포트 9090    거부 기대
#   A3 온프레미스 클라이언트 → 관리 포트 9090   성공 기대(같은 LAN · 포트는 열려 있고 막는 것은 게이트웨이라는 대조군)
#   A4 클라우드 게이트웨이 자신(출발지 10.99.0.2 · 클라우드 대역 밖) → 서비스 8080   거부 기대
source "$(dirname "$0")/p5_lib.sh"
kv s3_start "$(now)"
dx "$GW_ONPREM" nft list chain inet p5 forward >"$OUT/s3_nft_before.txt"
allow0=$(nft_counter "$GW_ONPREM" cloud-to-svc-allow)
deny0=$(nft_counter "$GW_ONPREM" cloud-other-deny)

code() { "$@" curl -sS -m 3 -o /dev/null -w ' http=%{http_code}' "${URL}"; }
flat() { printf '%s' "$1" | tr '\r\n' '  ' | sed 's/  */ /g; s/^ //; s/ $//'; }
URL="http://$SVC_IP:$SVC_PORT/echo?m=acl"
try code "${KC[@]}" exec toolbox --
a1_rc=$RC a1_out=$(flat "$RC_OUT")
URL="http://$SVC_IP:$ADMIN_PORT/"
try code "${KC[@]}" exec toolbox --
a2_rc=$RC a2_out=$(flat "$RC_OUT")
try code dx "$CLIENT"
a3_rc=$RC a3_out=$(flat "$RC_OUT")
URL="http://$SVC_IP:$SVC_PORT/healthz"
a4_src=$(dx "$GW_CLOUD" ip route get "$SVC_IP" | grep -o 'src [0-9.]*' || true)
try code dx "$GW_CLOUD"
a4_rc=$RC a4_out=$(flat "$RC_OUT")

dx "$GW_ONPREM" nft list chain inet p5 forward >"$OUT/s3_nft_after.txt"
allow1=$(nft_counter "$GW_ONPREM" cloud-to-svc-allow)
deny1=$(nft_counter "$GW_ONPREM" cloud-other-deny)
for k in a1_rc a1_out a2_rc a2_out a3_rc a3_out a4_src a4_rc a4_out allow0 allow1 deny0 deny1; do kv "s3_$k" "${!k}"; done

[ "$a1_rc" = 0 ] && [[ "$a1_out" == *http=200* ]] || fail s3-a1 "허용돼야 할 요청 실패 rc=$a1_rc $a1_out"
[ "$a2_rc" != 0 ] || fail s3-a2 "관리 포트가 클라우드에서 열림 $a2_out"
[ "$a3_rc" = 0 ] && [[ "$a3_out" == *http=200* ]] || fail s3-a3 "대조군(LAN → 9090) 실패 rc=$a3_rc $a3_out"
[ "$a4_rc" != 0 ] || fail s3-a4 "클라우드 대역 밖 출발지가 허용됨 $a4_out"
note s3_allowed "A1 클라우드 파드 → $SVC_IP:$SVC_PORT rc=$a1_rc $a1_out · A3(대조군) 온프레미스 LAN → :$ADMIN_PORT rc=$a3_rc $a3_out"
note s3_denied "A2 클라우드 파드 → :$ADMIN_PORT rc=$a2_rc 「$a2_out」 · A4 gw-cloud($a4_src) → :$SVC_PORT rc=$a4_rc 「$a4_out」"
note s3_counters "허용 규칙 $allow0 → $allow1(+$((allow1 - allow0)) · 준비 상태 점검 2초 간격 포함) · 거부 규칙 $deny0 → $deny1(+$((deny1 - deny0)))"
kv s3_end "$(now)"
