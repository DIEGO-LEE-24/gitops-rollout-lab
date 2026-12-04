#!/usr/bin/env bash
# [Claude 준비 · 미실행] B 단계 전 점검: 도구 · 버전 · Docker 엔진 · 빈 메모리. 결과를 기록/에 남긴다.
source "$(dirname "$0")/lib.sh"
out="$REC/b0_preflight_$(ts).txt"
{
	echo "시각 $(now)"
	for t in go terraform kind kubectl docker git; do
		printf '%-10s ' "$t"
		if command -v "$t" >/dev/null 2>&1; then
			case $t in
				go) go version ;;
				terraform) terraform version | head -1 ;;
				kind) kind version ;;
				kubectl) kubectl version --client 2>/dev/null | head -1 ;;
				docker) docker --version ;;
				git) git --version ;;
			esac
		else
			echo "없음"
		fi
	done
	printf 'docker 엔진 '
	if timeout 15 docker info --format '{{.ServerVersion}}' 2>/dev/null; then :; else echo "꺼짐(Docker Desktop을 켜야 함)"; fi
	echo "빈 메모리 $(free_mb)MB (B1 시작 기준 1000MB · 700MB 아래면 종료 · 12-05 조정)"
} | tee "$out"
echo "기록: $out"
