#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2-b 손상: 승격된 실행(A)의 모델 객체 가운데 16바이트를 저장소에서 덮어쓴다
# → 소비자 3은 artifactcheck 3(MISMATCH)으로 거부하고 추론하지 않아야 한다 → 생산자 C 재실행 · 승격 → 소비자 4 정상.
source "$(dirname "$0")/p2_lib.sh"
RUN_A=$(get RUN_A)
cor=$(tool corrupt "runs/$RUN_A/model.joblib")
note corrupt "runs/$RUN_A/model.joblib · 크기 $(jq -r .size_before <<<"$cor")→$(jq -r .size_after <<<"$cor") 바이트 · 위치 $(jq -r .offset <<<"$cor")부터 16바이트 · sha256 $(jq -r .sha256_before <<<"$cor") → $(jq -r .sha256_after <<<"$cor")"

code=$(run_consumer p2-consume-3)
mism=$({ grep '^MISMATCH ' "$OUT/p2-consume-3.log" || true; } | tr '\n' ' ')
refuse=$({ grep '^REFUSE ' "$OUT/p2-consume-3.log" || true; } | head -1)
nres=$(grep -c '^RESULT ' "$OUT/p2-consume-3.log" || true)
note consume-3-corrupted "컨테이너 exit=$code · ${mism:-MISMATCH 줄 없음} · RESULT 줄 ${nres}개 · $refuse"
if [ "$code" != 3 ] || [ "$nres" != 0 ]; then log_tail_error p2-consume-3; fail consume-3 "기대: exit 3 · RESULT 0 — 실제 exit $code · RESULT $nres"; fi

RUN_C=$(new_run_id c)
kv RUN_C "$RUN_C"
code=$(run_producer p2-produce-c "$RUN_C" 3)
if [ "$code" != 0 ]; then log_tail_error p2-produce-c; fail produce-c "생산자 C 종료코드 $code"; fi
r=$(result_json p2-produce-c)
C_MODEL=$(jq -r .model_sha256 <<<"$r")
kv C_MODEL "$C_MODEL"
note C-run "$RUN_C · 생산자 exit=0 · 정확도 $(jq -r .accuracy <<<"$r") · 이전 포인터 $(jq -r .previous_run_id <<<"$r") · $(grep -E '^VERIFY ' "$OUT/p2-produce-c.log")"
note C-model-sha256 "$C_MODEL · train_sha256 $(jq -r .train_sha256 <<<"$r") · manifest_sha256 $(jq -r .manifest_sha256 <<<"$r")"

code=$(run_consumer p2-consume-4)
c=$(result_json p2-consume-4)
if [ "$code" != 0 ] || [ -z "$c" ]; then log_tail_error p2-consume-4; fail consume-4 "소비자 4 종료코드 $code"; fi
[ "$(jq -r .run_id <<<"$c")" = "$RUN_C" ] || fail consume-4 "소비자 4가 C가 아닌 실행을 받음: $c"
[ "$(jq -r .model_sha256 <<<"$c")" = "$C_MODEL" ] || fail consume-4 "소비자 4 모델 체크섬이 C와 다름"
kv C4_PREDS "$(jq -c .predictions <<<"$c")"
kv C4_PRED_SHA "$(jq -r .pred_sha256 <<<"$c")"
note consume-4 "exit=0 · 받은 실행 $RUN_C · model_sha256 ${C_MODEL:0:12}(C와 같음) · 예측 $(jq -c .predictions <<<"$c") · pred_sha256 $(jq -r .pred_sha256 <<<"$c")"
