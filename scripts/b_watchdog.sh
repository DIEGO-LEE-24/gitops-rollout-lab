#!/usr/bin/env bash
# [Claude 준비 · 12-05] B 실행 중 빈 메모리 감시(총괄 조건: 700MB 아래면 즉시 종료).
# 3초마다 /proc/meminfo(MemFree)로 재어 CSV에 남기고 최저값을 적는다. 기준 아래면 클러스터 삭제 + Docker Desktop 종료.
# 끝내기: 기록/.b_watchdog_stop 파일을 만들면 다음 측정 때 멈춘다.
for _d in /c/DevRestore/_tools/go/bin /c/DevRestore/_tools/bin; do [ -d "$_d" ] && PATH="$_d:$PATH"; done
LAB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REC="$LAB/기록"
FLOOR=${FLOOR:-700}
STOP="$REC/.b_watchdog_stop"
out="$REC/b_mem_$(date +%Y%m%d_%H%M%S).csv"
rm -f "$STOP"
echo "time,free_mb" >"$out"
min=999999
while [ ! -f "$STOP" ]; do
	f=$(awk '/^MemFree:/{printf "%d", $2/1024}' /proc/meminfo)
	echo "$(date +%H:%M:%S),$f" >>"$out"
	[ "$f" -lt "$min" ] && min=$f
	if [ "$f" -lt "$FLOOR" ]; then
		echo "$(date +%H:%M:%S) 빈 메모리 ${f}MB < ${FLOOR}MB — 즉시 종료(클러스터 삭제 · Docker 종료)" | tee -a "$out"
		timeout 120 kind delete cluster --name rollout-lab >>"$out" 2>&1
		powershell.exe -NoProfile -Command "Get-Process 'Docker Desktop','com.docker.backend','com.docker.build' -ErrorAction SilentlyContinue | Stop-Process -Force; wsl.exe --terminate docker-desktop" >>"$out" 2>&1
		break
	fi
	sleep 3
done
echo "최저 빈 메모리 ${min}MB · 끝 $(date +%H:%M:%S)" | tee -a "$out"
rm -f "$STOP"
