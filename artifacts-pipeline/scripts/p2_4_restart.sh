#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2-c 저장소 파드 재시작: S3 서버 파드를 지우고(PVC는 그대로) 새 파드가 준비되면
# 소비자 5가 소비자 4와 같은 실행 · 모델 체크섬 · 예측을 내는지 본다.
source "$(dirname "$0")/p2_lib.sh"
RUN_C=$(get RUN_C)
C_MODEL=$(get C_MODEL)
C4_PREDS=$(get C4_PREDS)
C4_PRED_SHA=$(get C4_PRED_SHA)
old_pod=$("${KC[@]}" get pods -l app=s3 -o jsonpath='{.items[0].metadata.name}')
pv_before=$("${KC[@]}" get pvc s3-data -o jsonpath='{.spec.volumeName}')
t_del=$(now)
"${KC[@]}" delete pod "$old_pod" --wait=true --timeout=90s
new_pod=""
for i in $(seq 1 120); do
	new_pod=$("${KC[@]}" get pods -l app=s3 -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null | awk -v o="$old_pod" '$1 != o && $2 == "True" {print $1; exit}')
	[ -n "$new_pod" ] && break
	sleep 1
done
[ -n "$new_pod" ] || fail s3-restart "120초 안에 새 저장소 파드가 준비되지 않음"
t_ready=$(now)
pv_after=$("${KC[@]}" get pvc s3-data -o jsonpath='{.spec.volumeName}')
restarts=$("${KC[@]}" get pod "$new_pod" -o jsonpath='{.status.containerStatuses[0].restartCount}')
note s3-restart "파드 $old_pod 삭제 $t_del → 새 파드 $new_pod 준비 $t_ready · PV $pv_before → $pv_after · 새 파드 재시작 횟수 $restarts"
[ "$pv_before" = "$pv_after" ] || fail s3-restart "PV가 바뀜"

code=$(run_consumer p2-consume-5)
c=$(result_json p2-consume-5)
if [ "$code" != 0 ] || [ -z "$c" ]; then log_tail_error p2-consume-5; fail consume-5 "소비자 5 종료코드 $code"; fi
c_run=$(jq -r .run_id <<<"$c")
c_model=$(jq -r .model_sha256 <<<"$c")
c_preds=$(jq -c .predictions <<<"$c")
c_psha=$(jq -r .pred_sha256 <<<"$c")
same_run=no; same_model=no; same_preds=no
[ "$c_run" = "$RUN_C" ] && same_run=yes
[ "$c_model" = "$C_MODEL" ] && same_model=yes
[ "$c_preds" = "$C4_PREDS" ] && [ "$c_psha" = "$C4_PRED_SHA" ] && same_preds=yes
note consume-5-after-restart "exit=0 · 받은 실행 $c_run(같음 $same_run) · model_sha256 $c_model(소비자 4와 같음 $same_model) · 예측 pred_sha256 $c_psha(소비자 4와 같음 $same_preds)"
[ "$same_run$same_model$same_preds" = yesyesyes ] || fail consume-5 "재시작 뒤 결과가 다름: $c"
