#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1 요약: 결과 표(p1_promote_rows.tsv)와 Terraform 종료코드를 마크다운으로 찍는다.
# CI에서는 작업 요약 칸($GITHUB_STEP_SUMMARY)으로 보낸다. 없는 값은 「기록 없음」으로 둔다(지어내지 않음).
source "$(dirname "$0")/p1_lib.sh"
dest=${GITHUB_STEP_SUMMARY:-/dev/stdout}
{
	echo "### P1 실제 판 승격(GitOps) 요약 ($(utc) · 커밋 ${GITHUB_SHA:-로컬})"
	if [ -s "$REC/p1_terraform_exitcodes.tsv" ]; then
		echo "- Terraform $(cut -f2- "$REC/p1_terraform_exitcodes.tsv" | tr '\t' ' ')"
	else
		echo "- Terraform 종료코드 기록 없음"
	fi
	if [ -s "$P1_ROWS" ]; then
		echo
		awk -F'\t' '{ line="|"; for (i=1;i<=NF;i++) line=line " " $i " |"; print line;
			if (NR==1) { sep="|"; for (i=1;i<=NF;i++) sep=sep "---|"; print sep } }' "$P1_ROWS"
	else
		echo "- 결과 표 기록 없음"
	fi
} >>"$dest"
