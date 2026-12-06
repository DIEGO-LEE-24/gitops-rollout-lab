#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2-a 업로드 중단: 생산자 B를 파일 사이 15초 대기로 돌리고,
# 두 번째 파일을 올린 직후 파드를 지운다 → 포인터는 A 그대로 → 소비자 2는 A를 받는지 본다.
source "$(dirname "$0")/p2_lib.sh"
RUN_A=$(get RUN_A)
A_MODEL=$(get A_MODEL)
C1_PREDS=$(get C1_PREDS)
RUN_B=$(new_run_id b)
kv RUN_B "$RUN_B"
job_yaml produce p2-produce-b "$RUN_B" 2 15 | "${KC[@]}" apply -f - >/dev/null

pod=""
for i in $(seq 1 150); do
	pod=$(job_pod p2-produce-b)
	if [ -n "$pod" ]; then
		l=$("${KC[@]}" logs "$pod" 2>/dev/null || true)
		if grep -q '^UPLOADED 2/' <<<"$l"; then break; fi
	fi
	sleep 1
done
"${KC[@]}" logs "$pod" >"$OUT/p2-produce-b.before-kill.log" 2>&1 || true
grep -q '^UPLOADED 2/' "$OUT/p2-produce-b.before-kill.log" || { cp "$OUT/p2-produce-b.before-kill.log" "$OUT/p2-produce-b.log"; log_tail_error p2-produce-b; fail interrupt "150초 안에 UPLOADED 2/ 줄이 나오지 않음"; }
uploaded=$(grep -c '^UPLOADED ' "$OUT/p2-produce-b.before-kill.log")
t_kill=$(now)
"${KC[@]}" delete pod "$pod" --grace-period=1 --wait=true --timeout=60s
# Job은 재시도 없음(backoffLimit 0) — 실패로 끝났는지 확인한 뒤 Job도 지워 다른 파드가 이어 올리지 못하게 한다
jstat=""
for i in $(seq 1 30); do
	jstat=$("${KC[@]}" get job p2-produce-b -o jsonpath='{range .status.conditions[?(@.status=="True")]}{.type}/{.reason} {end}' 2>/dev/null || true)
	case "$jstat" in *Failed*) break ;; esac
	sleep 1
done
pods_after=$("${KC[@]}" get pods -l job-name=p2-produce-b --no-headers 2>/dev/null | wc -l)
"${KC[@]}" delete job p2-produce-b --cascade=foreground --wait=true --timeout=60s >/dev/null
kv B_killed_at "$t_kill"

ls1=$(tool ls "runs/$RUN_B/")
count1=$(sed -n 's/^COUNT //p' <<<"$ls1")
names1=$(grep -v '^COUNT' <<<"$ls1" | awk '{print $2}' | sed "s|runs/$RUN_B/||" | paste -sd, -)
ptr=$(tool cat models/current.json)
ptr_run=$(jq -r .run_id <<<"$ptr")
if grep -q 'manifest.sha256' <<<"$ls1"; then fail B-objects "중단한 실행에 매니페스트가 있음: $names1"; fi
note B-interrupted "$RUN_B · 파드 삭제 $t_kill(UPLOADED $uploaded/5 직후) · Job 상태 ${jstat:-없음} · 삭제 뒤 Job 파드 $pods_after개"
[ "$ptr_run" = "$RUN_A" ] || fail pointer-after-B "포인터가 A가 아님: $ptr"

code=$(run_consumer p2-consume-2)
c=$(result_json p2-consume-2)
if [ "$code" != 0 ] || [ -z "$c" ]; then log_tail_error p2-consume-2; fail consume-2 "소비자 2 종료코드 $code"; fi
c_run=$(jq -r .run_id <<<"$c")
c_model=$(jq -r .model_sha256 <<<"$c")
c_preds=$(jq -c .predictions <<<"$c")
[ "$c_run" = "$RUN_A" ] || fail consume-2 "소비자 2가 A가 아닌 실행을 받음: $c"
[ "$c_model" = "$A_MODEL" ] || fail consume-2 "소비자 2 모델 체크섬이 A와 다름"
[ "$c_preds" = "$C1_PREDS" ] || fail consume-2 "소비자 2 예측이 소비자 1과 다름: $c_preds"

ls2=$(tool ls "runs/$RUN_B/")
count2=$(sed -n 's/^COUNT //p' <<<"$ls2")
note B-objects "저장소 runs/$RUN_B/ 객체 $count1개($names1) · manifest.sha256 없음 · 소비자 2 뒤 다시 셈 $count2개"
note pointer-after-B "models/current.json run_id=$ptr_run (직전 정상 실행 A=$RUN_A · B 승격 안 됨)"
note consume-2 "exit=0 · 받은 실행 $c_run · model_sha256 ${c_model:0:12}(A와 같음) · 예측이 소비자 1과 같음"
kv B_count "$count1"
kv B_count_after "$count2"
