#!/usr/bin/env bash
# P5-4: 장애와 복구. 클라우드 파드(probe)가 1초마다 온프레미스 서비스를 부르는 동안
#   4a WAN 장애: 온프레미스 게이트웨이 WAN 인터페이스에서 UDP 51820을 양방향 버림 20초 → 규칙 삭제
#   4b 게이트웨이 장애: 클라우드 게이트웨이 컨테이너 docker stop 15초 → docker start(entry가 터널을 다시 만듦)
# 같은 시간에 러너가 0.5초마다 onprem-dependent 파드의 Ready 조건을 읽어 전환 시각을 남긴다.
source "$(dirname "$0")/p5_lib.sh"
kv s4_start "$(now)"
WAN_IF=$(gw_if "$GW_ONPREM" "$WAN_ONPREM")

"${KC[@]}" apply -f "$P5/k8s/probe.yaml" >/dev/null
"${KC[@]}" wait --for=condition=Ready pod/probe --timeout=60s >/dev/null

# probe_ok_since ms — 그 시각 이후 시작한 확인 가운데 성공이 있는지
probe_ok_since() { "${KC[@]}" logs probe --tail=6 2>/dev/null | awk -v t="$1" '$1 >= t && $4 == "OK" {f = 1} END {exit !f}'; }
# probe_streak n — 마지막 n개가 모두 성공인지
probe_streak() { [ "$("${KC[@]}" logs probe --tail="$1" 2>/dev/null | awk '$4 == "OK"' | wc -l)" -ge "$1" ]; }
ready_now() { "${KC[@]}" get pods -l app=onprem-dependent -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status}'; }
is_ready() { [ "$(ready_now 2>/dev/null)" = True ]; }
# sleep_until ms
sleep_until() {
	local d=$(($1 - $(ms)))
	if [ "$d" -gt 0 ]; then sleep "$(printf '%d.%03d' $((d / 1000)) $((d % 1000)))"; fi
}

wait_until 30 probe_streak 5 || fail s4-probe "확인 파드가 5회 연속 성공하지 않음: $("${KC[@]}" logs probe --tail=5 2>&1 | tr '\n' ' ')"
is_ready || wait_until 30 is_ready || fail s4-ready0 "onprem-dependent가 처음부터 Ready가 아님"

# 준비 상태 관찰 루프(러너 · 0.5초 간격)
WATCH="$OUT/s4_readiness_watch.log"
(
	while :; do
		t=$(ms)
		s=$("${KC[@]}" get pods -l app=onprem-dependent -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status} {.items[0].status.conditions[?(@.type=="Ready")].lastTransitionTime}' 2>/dev/null || echo "? -")
		echo "$t $s"
		sleep 0.5
	done
) >"$WATCH" &
WPID=$!
trap 'kill $WPID 2>/dev/null || true' EXIT
sleep 3

# ---- 4a WAN 장애(UDP 51820 버림) ----
a_break=$(ms)
docker exec -i "$GW_ONPREM" nft -f - <<EOF
table ip p5wan {
	chain in {
		type filter hook input priority -10; policy accept;
		iifname "$WAN_IF" udp dport $WG_PORT counter drop comment "wan-outage-in"
	}
	chain out {
		type filter hook output priority -10; policy accept;
		oifname "$WAN_IF" udp dport $WG_PORT counter drop comment "wan-outage-out"
	}
}
EOF
sleep_until $((a_break + 10000))
dx "$GW_ONPREM" p5gw show >"$OUT/s4a_mid_gw_onprem.txt" 2>&1 || true
sleep_until $((a_break + 20000))
dx "$GW_ONPREM" nft list table ip p5wan >"$OUT/s4a_drop_rules.txt" 2>&1 || true
a_restore=$(ms)
dx "$GW_ONPREM" nft delete table ip p5wan
wait_until 60 probe_ok_since "$a_restore" || fail s4a-recover "되살린 뒤 60초 안에 확인 성공 없음: $("${KC[@]}" logs probe --tail=5 2>&1 | tr '\n' ' ')"
wait_until 60 is_ready || fail s4a-ready "되살린 뒤 60초 안에 onprem-dependent Ready 아님"
sleep 5

# ---- 4b 클라우드 게이트웨이 정지 ----
b_break=$(ms)
docker stop -t 2 "$GW_CLOUD" >/dev/null
kv s4b_stop_returned_ms "$(($(ms) - b_break))"
sleep_until $((b_break + 15000))
b_restore=$(ms)
docker start "$GW_CLOUD" >/dev/null
wait_until 30 dx "$GW_CLOUD" wg show wg0 || fail s4b-gw "다시 시작한 게이트웨이에 wg0 없음: $(docker logs --tail 20 "$GW_CLOUD" 2>&1 | tr '\n' ' ')"
kv s4b_gw_wg0_ms "$(($(ms) - b_restore))"
kv s4b_wan_ports_disable_ipv6 "$(wan_ports_no_ipv6)"
wait_until 90 probe_ok_since "$b_restore" || fail s4b-recover "다시 시작한 뒤 90초 안에 확인 성공 없음: $("${KC[@]}" logs probe --tail=5 2>&1 | tr '\n' ' ')"
wait_until 60 is_ready || fail s4b-ready "다시 시작한 뒤 60초 안에 onprem-dependent Ready 아님"
sleep 5
end_ms=$(ms)
kill "$WPID" 2>/dev/null || true
dx "$GW_CLOUD" p5gw show >"$OUT/s4b_after_gw_cloud.txt" 2>&1 || true

# ---- 계산 ----
"${KC[@]}" logs probe >"$OUT/probe.log"
AN=(python3 "$P5/scripts/p5_analyze.py")
"${AN[@]}" outage --probe "$OUT/probe.log" --break "$a_break" --restore "$a_restore" --until "$b_break" --prefix s4a_ >>"$RES"
"${AN[@]}" ready --watch "$WATCH" --break "$a_break" --restore "$a_restore" --until "$b_break" --prefix s4a_ >>"$RES"
"${AN[@]}" outage --probe "$OUT/probe.log" --break "$b_break" --restore "$b_restore" --until "$end_ms" --prefix s4b_ >>"$RES"
"${AN[@]}" ready --watch "$WATCH" --break "$b_break" --restore "$b_restore" --until "$end_ms" --prefix s4b_ >>"$RES"

for s in a b; do
	p="s4${s}_"
	[ "$(get "${p}fails")" -gt 0 ] || fail "s4$s-nofail" "끊었는데 실패한 확인이 없음(장애 주입 확인)"
	[ "$(get "${p}ok_during")" = 0 ] || fail "s4$s-leak" "첫 실패 뒤 되살리기 전에 성공한 확인 $(get "${p}ok_during")개"
	[ "$(get "${p}notready_seen_s")" != none ] || fail "s4$s-notready" "끊긴 동안 NotReady로 바뀌지 않음"
done
note s4a_wan_drop "UDP $WG_PORT 버림 $(get s4a_hold_s)초 · 첫 실패까지 $(get s4a_detect_s)초 · 실패 지속 $(get s4a_outage_s)초 · 되살린 뒤 첫 성공 $(get s4a_recover_s)초 · 실패 확인 $(get s4a_fails)회($(get s4a_fail_kinds)) · 첫 실패 뒤 되살리기 전 성공 $(get s4a_ok_during)회 · 끊은 직후 아직 성공 $(get s4a_ok_before_first_fail)회"
note s4a_readiness "NotReady 관찰 +$(get s4a_notready_seen_s)초(lastTransitionTime $(get s4a_notready_ltt)) · 되살린 뒤 Ready 관찰 +$(get s4a_ready_seen_s)초(lastTransitionTime $(get s4a_ready_ltt))"
note s4b_gw_stop "docker stop $(get s4b_hold_s)초(stop 반환 $(get s4b_stop_returned_ms)ms) · 첫 실패까지 $(get s4b_detect_s)초 · 실패 지속 $(get s4b_outage_s)초 · 다시 시작 뒤 wg0 $(get s4b_gw_wg0_ms)ms · 첫 성공 $(get s4b_recover_s)초 · 실패 확인 $(get s4b_fails)회($(get s4b_fail_kinds)) · 첫 실패 뒤 다시 시작 전 성공 $(get s4b_ok_during)회 · 끊은 직후 아직 성공 $(get s4b_ok_before_first_fail)회"
note s4b_readiness "NotReady 관찰 +$(get s4b_notready_seen_s)초(lastTransitionTime $(get s4b_notready_ltt)) · 다시 시작 뒤 Ready 관찰 +$(get s4b_ready_seen_s)초(lastTransitionTime $(get s4b_ready_ltt))"
kv s4_end "$(now)"
