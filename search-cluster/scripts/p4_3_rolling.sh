#!/usr/bin/env bash
# P4-3: 순차 재시작(rolling restart) 절차. 노드마다:
#   할당 primaries → _flush → 파드 축출(eviction API · PDB 따름) → 새 파드 Ready · 클러스터 합류 → 할당 all → green.
# 순서: cluster manager가 아닌 노드부터(이름순), 선출된 cluster manager는 마지막(선출을 한 번만 겪게).
# 첫 노드를 내린 직후 다른 파드 축출을 dry-run으로 한 번 더 요청해 PDB가 막는지도 본다.
# 절차 내내 검색 루프 · 상태 감시를 돌려 노드별 · 전체 오류를 센다.
source "$(dirname "$0")/p4_lib.sh"
wait_green 120 || fail green "시작 상태가 green이 아님"
before=$(doc_count)
cm=$(cluster_manager)
order="$(osreq GET '/_cat/nodes?h=name' | tr -d ' ' | grep -vx "$cm" | sort | tr '\n' ' ')$cm"
note rolling-order "$order(선출된 cluster manager $cm 마지막) · 문서 수 $before"

alloc() { osreq PUT /_cluster/settings "{\"persistent\":{\"cluster.routing.allocation.enable\":\"$1\"}}" >/dev/null; }

watchers_start p4_3
sleep 5
T0=$(epoch)
T0_iso=$(now_ms)
i=0
for node in $order; do
	i=$((i + 1))
	t0=$(epoch)
	alloc primaries || fail alloc "$node: 할당 primaries 설정 실패"
	osreq POST /_flush >/dev/null || fail flush "$node: _flush 실패"
	old_uid=$(pod_uid "$node")
	retries=0
	until out=$(evict "$node"); do
		retries=$((retries + 1))
		[ "$retries" -lt 60 ] || fail evict "$node 축출이 60회 거부됨: $out"
		sleep 1
	done
	t_evict=$(epoch)
	if [ "$i" = 1 ]; then
		other=$(tr ' ' '\n' <<<"$order" | grep -vx "$node" | head -1)
		if pdb_out=$(evict "$other" dry); then pdb_res="허용됨(dry-run이라 지우지 않음) · $pdb_out"; else pdb_res="거부 · $pdb_out"; fi
		note pdb-check "$node 축출 직후 $other 축출(dry-run) → $pdb_res"
		kv pdb_second_eviction "$(grep -q 'disruption budget' <<<"$pdb_out" && echo blocked || echo allowed)"
	fi
	wait_new_pod "$node" "$old_uid" 300 || { state "p4_3_fail_$node"; fail pod "$node 새 파드가 300초 안에 Ready가 되지 않음"; }
	t_ready=$(epoch)
	wait_joined "$node" 120 || { state "p4_3_fail_$node"; fail join "$node 이 다시 합류하지 않음"; }
	t_join=$(epoch)
	alloc all || fail alloc "$node: 할당 all 설정 실패"
	t_enable=$(epoch)
	wait_green 300 || { state "p4_3_fail_$node"; fail green "$node 재시작 뒤 green이 되지 않음"; }
	t_green=$(epoch)
	qs=$("${TOOL[@]}" qsum --csv "$OUT/p4_3.queries.csv" --from "$t0" --to "$t_green")
	note "rolling-$node" "합계 $(since "$t0" "$t_green")초(축출 요청까지 $(since "$t0" "$t_evict") · 새 파드 Ready +$(since "$t_evict" "$t_ready") · 합류 +$(since "$t_ready" "$t_join") · all → green +$(since "$t_enable" "$t_green")) · 축출 재시도 $retries · 이 구간 검색 $(jq -r '"\(.requests)건 · 성공 \(.ok) · 일부 실패 \(.partial) · 실패 \(.failed)"' <<<"$qs") · cluster manager 지금 $(cluster_manager)"
	kv "rolling_${node}_s" "$(since "$t0" "$t_green")"
	state "p4_3_after_$node"
done
T1=$(epoch)
sleep 5
watchers_stop

after=$(doc_count)
hs=$("${TOOL[@]}" hsum --csv "$OUT/p4_3.health.csv" --t0 "$T0")
qs=$("${TOOL[@]}" qsum --csv "$OUT/p4_3.queries.csv" --from "$T0" --to "$T1")
qs_all=$("${TOOL[@]}" qsum --csv "$OUT/p4_3.queries.csv")
echo "$hs" >"$OUT/p4_3_health_summary.json"
echo "$qs" >"$OUT/p4_3_query_summary.json"
echo "$qs_all" >"$OUT/p4_3_query_summary_all.json"
note rolling-total "$T0_iso ~ $(now_ms) · 절차 $(since "$T0" "$T1")초 · 검색 $(jq -r '"\(.requests)건 · 성공 \(.ok) · 일부 샤드 실패 \(.partial) · 실패 \(.failed) · 최장 연속 비정상 \(.longest_bad_streak)건(\(.longest_bad_streak_s)초) · 성공 지연 p50 \(.ok_p50_ms)ms p95 \(.ok_p95_ms)ms · 오류 \(.errors|tostring)"' <<<"$qs") · 문서 수 $before → $after"
note rolling-health "$(jq -r .transitions_text <<<"$hs") · 감시 $(jq -r .polls <<<"$hs")회 중 응답 오류 $(jq -r .errors <<<"$hs")회 · 최소 노드 수 $(jq -r .min_nodes <<<"$hs")"
note rolling-setting "cluster.routing.allocation.enable = $(osjq '/_cluster/settings' '.persistent.cluster.routing.allocation.enable // "기본값"') · cluster manager $cm → $(cluster_manager)"
kv rolling_total_s "$(since "$T0" "$T1")"
[ "$before" = "$after" ] || fail docs "문서 수가 바뀜: $before → $after"
