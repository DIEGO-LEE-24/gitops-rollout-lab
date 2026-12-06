#!/usr/bin/env bash
# 에이전트 실험 폴더 N개를 만든다: templates/agent → <대상>/agent-01 … agent-NN(내용은 그대로 복사).
# 쓰는 법: p6_gen_agents.sh 개수 대상폴더(experiments/)
set -euo pipefail
P6="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
n=${1:?개수}
dest=${2:?대상 폴더}
[ "$n" -ge 1 ] && [ "$n" -le 99 ] || { echo "개수는 1~99" >&2; exit 2; }
for i in $(seq -w 1 "$n"); do
	[ "$n" -lt 10 ] && i="0$i"
	rm -rf "$dest/agent-$i"
	cp -r "$P6/templates/agent" "$dest/agent-$i"
done
ls -d "$dest"/agent-* | wc -l
