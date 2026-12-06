#!/usr/bin/env bash
# P5-5: 추가 확인.
#   5a 클라우드 게이트웨이 키 교체(1초 확인이 도는 중): 온프레미스에 새 공개키 피어 추가(허용 대역이 새 피어로 옮겨감)
#      → 클라우드 게이트웨이 개인키 교체 → 온프레미스에서 옛 피어 삭제. 끊김 구간을 1초 확인으로 잰다.
#   5b 1 MiB 양방향 전송(터널 MTU 1420 · SHA-256 대조) + MTU 경계 ping(DF) + wg 전송 바이트 증가.
source "$(dirname "$0")/p5_lib.sh"
kv s5_start "$(now)"
probe_ok_since() { "${KC[@]}" logs probe --tail=6 2>/dev/null | awk -v t="$1" '$1 >= t && $4 == "OK" {f = 1} END {exit !f}'; }

# ---- 5a 키 교체 ----
old_pub=$(cat "$KEYS/cloud/public.key")
(
	umask 077
	docker run --rm "$IMG" wg genkey >"$KEYS/cloud/private2.key"
)
new_pub=$(docker run --rm -i "$IMG" wg pubkey <"$KEYS/cloud/private2.key")
kv s5a_old_pub "$old_pub"
kv s5a_new_pub "$new_pub"
sleep 3
r_start=$(ms)
dx "$GW_ONPREM" wg set wg0 peer "$new_pub" endpoint "$WAN_CLOUD:$WG_PORT" \
	allowed-ips "$KIND_NET,$POD_NET,$WG_CLOUD/32" persistent-keepalive 5
dx "$GW_CLOUD" wg set wg0 private-key /keys/private2.key
dx "$GW_ONPREM" wg set wg0 peer "$old_pub" remove
r_end=$(ms)
wait_until 30 probe_ok_since "$r_end" || fail s5a-recover "키 교체 뒤 30초 안에 확인 성공 없음"
sleep 4
r_until=$(ms)
peers=$(dx "$GW_ONPREM" wg show wg0 peers | paste -sd' ' -)
cloud_pub=$(dx "$GW_CLOUD" wg show wg0 public-key)
hs=$(dx "$GW_ONPREM" wg show wg0 latest-handshakes | awk -v k="$new_pub" '$1 == k {print $2}')
kv s5a_onprem_peers "$peers"
kv s5a_cloud_pub_now "$cloud_pub"
[ "$peers" = "$new_pub" ] || fail s5a-peers "온프레미스 피어 목록이 새 키 하나가 아님: $peers"
[ "$cloud_pub" = "$new_pub" ] || fail s5a-cloudkey "클라우드 게이트웨이 공개키가 새 키가 아님"
[ -n "$hs" ] && [ "$hs" != 0 ] || fail s5a-handshake "새 피어와 핸드셰이크 없음"
kv s5a_new_peer_handshake_age_s "$(($(date +%s) - hs))"
"${KC[@]}" logs probe >"$OUT/probe.log"
python3 "$P5/scripts/p5_analyze.py" outage --probe "$OUT/probe.log" --break "$r_start" --restore "$r_end" --until "$r_until" --prefix s5a_ >>"$RES"
kv s5a_ops_ms "$((r_end - r_start))"
note s5a_key_rotation "명령 3개 $(get s5a_ops_ms)ms · 실패 확인 $(get s5a_fails)회($(get s5a_fail_kinds)) · 첫 실패 $(get s5a_detect_s)초 · 실패 지속 $(get s5a_outage_s)초 · 교체 끝난 뒤 첫 성공 $(get s5a_recover_s)초 · 온프레미스 피어 = 새 키 하나(${new_pub:0:8}…, 옛 ${old_pub:0:8}… 삭제) · 새 피어 핸드셰이크 $(get s5a_new_peer_handshake_age_s)초 전"

# ---- 5b 1 MiB 전송 · MTU ----
xfer() { dx "$GW_ONPREM" wg show wg0 transfer | awk '{print $2, $3}'; }
read -r rx0 tx0 < <(xfer)
SIZE=1048576
# 온프레미스 → 클라우드 파드(서비스가 보내고 파드가 받음)
try "${KC[@]}" exec toolbox -- sh -c "curl -sS -m 30 -D /tmp/h -o /tmp/blob -w '%{http_code} %{size_download} %{time_total}\n' 'http://$SVC_IP:$SVC_PORT/blob?size=$SIZE' && grep -i '^x-sha256' /tmp/h | tr -d '\r' | awk '{print \$2}' && sha256sum /tmp/blob | cut -d' ' -f1"
[ "$RC" = 0 ] || fail s5b-o2c "1 MiB 받기 실패 rc=$RC $RC_OUT"
read -r d_code d_size d_time <<<"$(sed -n 1p <<<"$RC_OUT")"
d_hdr=$(sed -n 2p <<<"$RC_OUT")
d_sum=$(sed -n 3p <<<"$RC_OUT")
read -r rx1 tx1 < <(xfer)
# 클라우드 → 온프레미스 클라이언트(NodePort)
try dx "$CLIENT" sh -c "curl -sS -m 30 -D /tmp/h -o /tmp/blob -w '%{http_code} %{size_download} %{time_total}\n' 'http://$NODE_IP:$NODEPORT/blob?size=$SIZE' && grep -i '^x-sha256' /tmp/h | tr -d '\r' | awk '{print \$2}' && sha256sum /tmp/blob | cut -d' ' -f1"
[ "$RC" = 0 ] || fail s5b-c2o "1 MiB 받기 실패 rc=$RC $RC_OUT"
read -r u_code u_size u_time <<<"$(sed -n 1p <<<"$RC_OUT")"
u_hdr=$(sed -n 2p <<<"$RC_OUT")
u_sum=$(sed -n 3p <<<"$RC_OUT")
read -r rx2 tx2 < <(xfer)
for k in d_code d_size d_time d_hdr d_sum u_code u_size u_time u_hdr u_sum rx0 tx0 rx1 tx1 rx2 tx2; do kv "s5b_$k" "${!k}"; done
[ "$d_code" = 200 ] && [ "$d_size" = "$SIZE" ] && [ -n "$d_sum" ] && [ "$d_sum" = "$d_hdr" ] || fail s5b-o2c-sum "온프레미스→클라우드 1 MiB 불일치 $d_code $d_size $d_hdr $d_sum"
[ "$u_code" = 200 ] && [ "$u_size" = "$SIZE" ] && [ -n "$u_sum" ] && [ "$u_sum" = "$u_hdr" ] || fail s5b-c2o-sum "클라우드→온프레미스 1 MiB 불일치 $u_code $u_size $u_hdr $u_sum"

mtu=$(dx "$GW_CLOUD" cat /sys/class/net/wg0/mtu)
try dx "$GW_CLOUD" ping -c 2 -W 1 -M do -s 1392 "$WG_ONPREM"
printf 'rc=%s\n%s\n' "$RC" "$RC_OUT" >"$OUT/s5b_ping_df_1392.txt"
p_ok_rc=$RC
p_ok=$(printf '%s' "$RC_OUT" | grep -E 'packets transmitted' | head -1 || true)
try dx "$GW_CLOUD" ping -c 1 -W 1 -M do -s 1393 "$WG_ONPREM"
printf 'rc=%s\n%s\n' "$RC" "$RC_OUT" >"$OUT/s5b_ping_df_1393.txt"
p_big_rc=$RC
p_big=$({ printf '%s\n' "$RC_OUT" | grep -iE 'too long|mtu' || printf '%s\n' "$RC_OUT" | grep -E 'transmitted'; } | head -1 || true)
for k in mtu p_ok_rc p_ok p_big_rc p_big; do kv "s5b_$k" "${!k}"; done
[ "$mtu" = "$WG_MTU" ] || fail s5b-mtu "wg0 MTU $mtu"
[ "$p_ok_rc" = 0 ] || fail s5b-ping "1392바이트(DF) ping 실패: $p_ok"
[ "$p_big_rc" != 0 ] || fail s5b-ping-big "1393바이트(DF) ping이 통과함"

note s5b_transfer "온프레미스→클라우드 파드 $d_size바이트 $d_time초 sha256 ${d_sum:0:12}… 일치 · 클라우드→온프레미스 $u_size바이트 $u_time초 sha256 ${u_sum:0:12}… 일치 · gw-onprem wg 송신 +$((tx1 - tx0))바이트 · 수신 +$((rx2 - rx1))바이트"
note s5b_mtu "wg0 MTU $mtu · DF ping 1392바이트(IP 1420) rc=$p_ok_rc 「$p_ok」 · 1393바이트 rc=$p_big_rc 「$p_big」"
kv s5_end "$(now)"
