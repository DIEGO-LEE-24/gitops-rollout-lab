#!/usr/bin/env bash
# P5-1: 터널을 지나는 양방향 연결 + 경로 확인 + 터널을 내렸을 때 둘 다 실패하는지(부정 확인) + 다시 올림.
source "$(dirname "$0")/p5_lib.sh"
kv s1_start "$(now)"

# 1) 클라우드 파드 → 온프레미스 서비스
try pod_curl "http://$SVC_IP:$SVC_PORT/echo?m=cloud-to-onprem" 3
[ "$RC" = 0 ] && [[ "$RC_OUT" == onprem-svc* ]] || fail s1-c2o "rc=$RC $RC_OUT"
note s1_cloud_to_onprem "toolbox 파드 → $SVC_IP:$SVC_PORT rc=0 · 응답 「$RC_OUT」"

# 2) 온프레미스 클라이언트 → 클라우드 NodePort
try client_curl "http://$NODE_IP:$NODEPORT/echo?m=onprem-to-cloud" 3
[ "$RC" = 0 ] && [[ "$RC_OUT" == cloud-api* ]] || fail s1-o2c "rc=$RC $RC_OUT"
note s1_onprem_to_cloud "onprem-client $CLIENT_IP → $NODE_IP:$NODEPORT rc=0 · 응답 「$RC_OUT」"

# 3) 경로(tracepath · 결과만 남기고 판정에는 쓰지 않음)
try "${KC[@]}" exec toolbox -- tracepath -n -m 6 "$SVC_IP"
printf 'rc=%s\n%s\n' "$RC" "$RC_OUT" >"$OUT/s1_tracepath_cloud_to_onprem.txt"
try dx "$CLIENT" tracepath -n -m 6 "$NODE_IP"
printf 'rc=%s\n%s\n' "$RC" "$RC_OUT" >"$OUT/s1_tracepath_onprem_to_cloud.txt"
hops() { awk '$1 ~ /^[0-9]+:?$/ && $2 ~ /^[0-9.]+$/ {print $2}' "$1" | awk '!s[$0]++' | paste -sd' ' -; }
note s1_paths "클라우드→온프레미스 홉 [$(hops "$OUT/s1_tracepath_cloud_to_onprem.txt")] · 온프레미스→클라우드 홉 [$(hops "$OUT/s1_tracepath_onprem_to_cloud.txt")] · $(grep -ho 'pmtu [0-9]*' "$OUT/s1_tracepath_onprem_to_cloud.txt" | tail -1)"

# 4) 부정 확인: 양쪽 wg0 삭제 → 요청이 둘 다 실패해야 한다(밑단 기본 경로로 새면 안 됨)
kv s1_down_utc "$(now)"
dx "$GW_ONPREM" p5gw down
dx "$GW_CLOUD" p5gw down
route_onprem=$(dx "$GW_ONPREM" ip route get "$NODE_IP" 2>&1 | head -1 || true)
route_cloud=$(dx "$GW_CLOUD" ip route get "$SVC_IP" 2>&1 | head -1 || true)
try pod_curl "http://$SVC_IP:$SVC_PORT/echo?m=down" 3
c2o_rc=$RC
c2o_out=$(printf '%s' "$RC_OUT" | head -1)
try client_curl "http://$NODE_IP:$NODEPORT/echo?m=down" 3
o2c_rc=$RC
o2c_out=$(printf '%s' "$RC_OUT" | head -1)
kv s1_down_route_onprem "$route_onprem"
kv s1_down_route_cloud "$route_cloud"
if [ "$c2o_rc" = 0 ] || [ "$o2c_rc" = 0 ]; then
	fail s1-negative "터널을 내렸는데 성공함 · 클라우드→온프레미스 rc=$c2o_rc · 온프레미스→클라우드 rc=$o2c_rc · 경로 $route_onprem / $route_cloud"
fi
note s1_tunnel_down "양쪽 wg0 삭제 뒤 클라우드→온프레미스 rc=$c2o_rc 「$c2o_out」 · 온프레미스→클라우드 rc=$o2c_rc 「$o2c_out」 · 경로 조회 gw-onprem 「$route_onprem」 · gw-cloud 「$route_cloud」"

# 5) 다시 올림
kv s1_up_utc "$(now)"
t0=$(ms)
dx "$GW_ONPREM" p5gw up
dx "$GW_CLOUD" p5gw up
wait_until 30 tunnel_ok || fail s1-up "다시 올린 뒤 30초 안에 양방향 성공 안 함"
kv s1_up_ok_ms "$(($(ms) - t0))"
"${KC[@]}" wait --for=condition=Ready pod -l app=onprem-dependent --timeout=60s >/dev/null
note s1_tunnel_up "wg0 다시 만든 뒤 양방향 성공까지 $(get s1_up_ok_ms)ms(0.5초 간격 확인) · onprem-dependent 다시 Ready"
kv s1_end "$(now)"
