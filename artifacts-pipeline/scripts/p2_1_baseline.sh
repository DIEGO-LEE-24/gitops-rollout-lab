#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2-1 기준선: 생산자 A(학습 → 올림 → 저장소 사본 확인 → 포인터) → 소비자 1(새 파드).
source "$(dirname "$0")/p2_lib.sh"
RUN_A=$(new_run_id a)
kv RUN_A "$RUN_A"
code=$(run_producer p2-produce-a "$RUN_A" 1)
if [ "$code" != 0 ]; then log_tail_error p2-produce-a; fail produce-a "생산자 A 종료코드 $code"; fi
r=$(result_json p2-produce-a)
[ -n "$r" ] || { log_tail_error p2-produce-a; fail produce-a "RESULT 줄 없음"; }
acc=$(jq -r .accuracy <<<"$r")
model=$(jq -r .model_sha256 <<<"$r")
kv A_MODEL "$model"
note A-run "$RUN_A · 생산자 exit=0 · 홀드아웃 정확도 $acc · $(grep -E '^(CHECK-LOCAL|VERIFY) ' "$OUT/p2-produce-a.log" | tr '\n' ' ')"
note A-model-sha256 "$model"
note A-data-version "dataset_sha256=$(jq -r .dataset_sha256 <<<"$r") train_sha256=$(jq -r .train_sha256 <<<"$r")"
note A-manifest-sha256 "$(jq -r .manifest_sha256 <<<"$r")"

ptr=$(tool cat models/current.json)
[ "$(jq -r .run_id <<<"$ptr")" = "$RUN_A" ] || fail pointer-A "포인터가 A가 아님: $ptr"

code=$(run_consumer p2-consume-1)
c=$(result_json p2-consume-1)
if [ "$code" != 0 ] || [ -z "$c" ]; then log_tail_error p2-consume-1; fail consume-1 "소비자 1 종료코드 $code"; fi
[ "$(jq -r .run_id <<<"$c")" = "$RUN_A" ] || fail consume-1 "소비자 1이 A가 아닌 실행을 받음: $c"
[ "$(jq -r .model_sha256 <<<"$c")" = "$model" ] || fail consume-1 "소비자 1 모델 체크섬이 A와 다름: $c"
preds=$(jq -c .predictions <<<"$c")
kv C1_PREDS "$preds"
kv C1_PRED_SHA "$(jq -r .pred_sha256 <<<"$c")"
note consume-1 "exit=0 · 받은 실행 $RUN_A · model_sha256 ${model:0:12}(A와 같음) · 예측 $preds · pred_sha256 $(jq -r .pred_sha256 <<<"$c")"
