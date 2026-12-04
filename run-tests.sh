#!/usr/bin/env bash
# [Claude 준비] Go 시험 실행(Git Bash). 사용자 몫을 쓰기 전에는 빨강이 정상이다. 몫별 집계는 tools/grade.py.
set -uo pipefail
cd "$(dirname "$0")/rolloutjudge"
if ! command -v go >/dev/null 2>&1; then
	echo "Go 미설치 — 내려받기_필요목록.md 참고(설치는 사용자 허락 뒤)" >&2
	exit 127
fi
go vet ./... && go test -count=1 ./... "$@"
