#!/usr/bin/env bash
# P4 요약 · 진단: 클러스터 · OpenSearch · 저장소 상태를 기록 폴더에 남기고 results.env를 작업 요약 칸에 붙인다.
# 실패했으면(인자 failed) 원인을 기록 가지만 보고 찾을 수 있게 describe · 로그 · 할당 설명까지 남기고 오류 주석도 낸다.
source "$(dirname "$0")/p4_lib.sh"
set +e
D="$OUT/diag"
mkdir -p "$D"
{ df -h /; echo; free -m; echo; docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | head -20; } >"$D/runner.txt" 2>&1
kubectl --context "kind-$CLUSTER" get nodes -o wide >"$D/nodes.txt" 2>&1
"${KC[@]}" get all,pvc,pdb,cm -o wide >"$D/cluster_state.txt" 2>&1
"${KC[@]}" get events --sort-by=.lastTimestamp >"$D/events.txt" 2>&1
"${KC[@]}" describe pdb opensearch >"$D/pdb.describe.txt" 2>&1
"${KC[@]}" logs deploy/s3 --tail=200 >"$D/s3_tail.log" 2>&1
OS_TIMEOUT=10
{
	for p in '/_cluster/health?pretty' '/_cat/nodes?v' '/_cat/cluster_manager?v' "/_cat/indices?v" "/_cat/shards?v" '/_cat/allocation?v' \
		'/_cat/recovery?v&active_only=false&h=index,shard,time,type,stage,source_node,target_node,files_percent,bytes_percent' \
		'/_cluster/settings?pretty' '/_cat/plugins?v' "/_snapshot/_all?pretty" "/_snapshot/$REPO/_all?pretty"; do
		echo "## GET $p"
		osreq GET "$p"
		echo
	done
	echo "## _cluster/allocation/explain(미할당 샤드가 있을 때만 의미 있음)"
	osreq GET '/_cluster/allocation/explain?pretty'
} >"$D/opensearch.txt" 2>&1
s3cli s3 ls "s3://$BUCKET/" --recursive --summarize >"$D/bucket_ls.txt" 2>&1
tail -3 "$D/bucket_ls.txt" >"$D/bucket_summary.txt" 2>&1

for p in $("${KC[@]}" get pods -o name 2>/dev/null); do
	n=${p#pod/}
	"${KC[@]}" logs "$n" --tail=300 >"$D/log_$n.txt" 2>&1
done
if [ "${1:-}" = failed ]; then
	"${KC[@]}" describe pods >"$D/pods.describe.txt" 2>&1
	for p in $("${KC[@]}" get pods -o name 2>/dev/null); do
		n=${p#pod/}
		"${KC[@]}" logs "$n" --previous --tail=200 >"$D/log_${n}_previous.txt" 2>&1 || rm -f "$D/log_${n}_previous.txt"
	done
	echo "::error title=P4 debug pods::$(_esc "$("${KC[@]}" get pods --no-headers -o wide 2>&1 | awk '{print $1,$2,$3,$4,$7}' | tail -12)")"
	echo "::error title=P4 debug events::$(_esc "$(tail -8 "$D/events.txt" | cut -c1-200)")"
	echo "::error title=P4 debug health::$(_esc "$(osreq GET '/_cluster/health' 2>&1 | head -c 400)")"
	for n in opensearch-0 opensearch-1 opensearch-2; do
		[ -f "$D/log_$n.txt" ] && echo "::error title=P4 debug log $n::$(_esc "$(grep -E 'ERROR|WARN|Exception' "$D/log_$n.txt" | tail -4 | cut -c1-300)")"
	done
fi
{
	echo "### P4 검색 클러스터 운영 ($(now) · 커밋 ${GITHUB_SHA::7} · 결과 ${1:-ok})"
	echo '```'
	cat "$RES" 2>/dev/null || echo "results.env 없음"
	echo '```'
} >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"
exit 0
