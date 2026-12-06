#!/usr/bin/env bash
# Go 시험 실행(Git Bash). 판정 · 읽기 구현 전에는 빨강이 정상이다. 묶음별 집계는 tools/grade.py.
set -uo pipefail
cd "$(dirname "$0")/rolloutjudge"
for _d in /c/DevRestore/_tools/go/bin /c/DevRestore/_tools/bin; do [ -d "$_d" ] && PATH="$_d:$PATH"; done
export PATH GOTOOLCHAIN=local
if ! command -v go >/dev/null 2>&1; then
	echo "Go 미설치 — 내려받기_필요목록.md 참고" >&2
	exit 127
fi
go vet ./... && go test -count=1 ./... "$@"
