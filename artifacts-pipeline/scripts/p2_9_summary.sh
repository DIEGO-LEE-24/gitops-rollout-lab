#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 요약: results.env를 작업 요약 칸에 붙이고, 클러스터 상태 · 저장소 로그를 기록 폴더에 남긴다.
# 실패했으면(인자 failed) 파드 상태와 최근 이벤트를 오류 주석으로도 낸다(로그를 못 읽는 경우 대비).
source "$(dirname "$0")/p2_lib.sh"
set +e
"${KC[@]}" get all,pvc -o wide >"$OUT/cluster_state.txt" 2>&1
"${KC[@]}" get events --sort-by=.lastTimestamp >"$OUT/events.txt" 2>&1
"${KC[@]}" logs deploy/s3 --tail=200 >"$OUT/s3_tail.log" 2>&1
tool ls "" >"$OUT/bucket_objects.txt" 2>&1
if [ "${1:-}" = failed ]; then
	echo "::error title=P2 debug pods::$(_esc "$("${KC[@]}" get pods --no-headers 2>&1 | awk '{print $1,$2,$3,$4}' | tail -12)")"
	echo "::error title=P2 debug events::$(_esc "$(tail -8 "$OUT/events.txt" | cut -c1-160)")"
fi
{
	echo "### P2 모델 아티팩트 저장 · 승격 · 재사용 ($(now) · 커밋 ${GIT_SHA::7})"
	echo '```'
	cat "$RES" 2>/dev/null || echo "results.env 없음"
	echo '```'
	echo "저장소 객체 목록"
	echo '```'
	cat "$OUT/bucket_objects.txt"
	echo '```'
} >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"
exit 0
