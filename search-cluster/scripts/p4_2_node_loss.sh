#!/usr/bin/env bash
# P4-2: 검색을 받는 중 노드 하나를 잃는다.
# 검색 루프(5회/초) + 상태 감시(0.5초)를 돌리며, 주 샤드를 가진 노드(선출된 cluster manager가 아닌 것) 파드를 지운다.
# 기록: 상태 전이와 시각(green → yellow → green), green 복귀 초, 검색 성공 · 실패, 문서 수 전후.
source "$(dirname "$0")/p4_lib.sh"
wait_green 60 || fail green "시작 상태가 green이 아님"
before=$(doc_count)
cm=$(cluster_manager)
# 주 샤드를 가진 노드 가운데 cluster manager가 아닌 첫 노드(이름순)
victim=$(osreq GET "/_cat/shards/$INDEX?h=prirep,node" | awk -v cm="$cm" '$1=="p" && $2!=cm {print $2}' | sort -u | head -1)
[ -n "$victim" ] || fail victim "대상 노드를 고르지 못함(cm=$cm)"
prim=$(osreq GET "/_cat/shards/$INDEX?h=shard,prirep,node" | awk -v v="$victim" '$3==v {print $1 $2}' | sort | tr '\n' ' ')
worker=$("${KC[@]}" get pod "$victim" -o jsonpath='{.spec.nodeName}')
old_uid=$(pod_uid "$victim")
state p4_2_before

watchers_start p4_2
sleep 10 # 기준 구간
t0=$(epoch)
t0_iso=$(now_ms)
"${KC[@]}" delete pod "$victim" --wait=false
note node-loss-start "$t0_iso 파드 $victim 삭제(노드 $worker · 이 노드의 샤드 $prim· cluster manager $cm · 문서 수 $before)"

wait_new_pod "$victim" "$old_uid" 240 || { state p4_2_fail; fail pod "240초 안에 $victim 새 파드가 Ready가 되지 않음"; }
t_ready=$(epoch)
wait_joined "$victim" 120 || { state p4_2_fail; fail join "$victim 이 클러스터에 다시 들어오지 않음"; }
t_join=$(epoch)
wait_green 300 || { state p4_2_fail; fail green "노드 복귀 뒤 300초 안에 green이 되지 않음"; }
t_green=$(epoch)
sleep 10 # 복귀 뒤 구간
watchers_stop

after=$(doc_count)
new_worker=$("${KC[@]}" get pod "$victim" -o jsonpath='{.spec.nodeName}')
hs=$("${TOOL[@]}" hsum --csv "$OUT/p4_2.health.csv" --t0 "$t0")
qs=$("${TOOL[@]}" qsum --csv "$OUT/p4_2.queries.csv")
echo "$hs" >"$OUT/p4_2_health_summary.json"
echo "$qs" >"$OUT/p4_2_query_summary.json"
state p4_2_after

note node-loss-health "$(jq -r .transitions_text <<<"$hs")"
note node-loss-recovery "삭제 → 첫 비green $(jq -r .first_non_green_s <<<"$hs")초 · 감시가 본 green 복귀 $(jq -r .green_again_s <<<"$hs")초($(jq -r .green_again <<<"$hs")) · 새 파드 Ready $(since "$t0" "$t_ready")초 · 노드 합류 $(since "$t0" "$t_join")초 · wait_for_status=green 응답 $(since "$t0" "$t_green")초 · 최소 노드 수 $(jq -r .min_nodes <<<"$hs") · 감시 $(jq -r .polls <<<"$hs")회 중 응답 오류 $(jq -r .errors <<<"$hs")회"
note node-loss-queries "$(jq -r '"요청 \(.requests)건(\(.span_s)초 · \(.rate_per_s)회/초) · 성공 \(.ok) · 일부 샤드 실패 \(.partial) · 실패 \(.failed) · 최장 연속 비정상 \(.longest_bad_streak)건(\(.longest_bad_streak_s)초) · 성공 지연 p50 \(.ok_p50_ms)ms p95 \(.ok_p95_ms)ms 최대 \(.ok_max_ms)ms · 오류 \(.errors|tostring)"' <<<"$qs")"
note node-loss-docs "문서 수 전 $before → 후 $after · 파드 노드 $worker → $new_worker(PVC 그대로)"
kv node_loss_victim "$victim"
kv node_loss_green_s "$(jq -r .green_again_s <<<"$hs")"
[ "$before" = "$after" ] || fail docs "문서 수가 바뀜: $before → $after"
[ "$(jq -r .green_again_s <<<"$hs")" != null ] || fail health "감시 기록에서 비green → green 전이를 찾지 못함"
