#!/usr/bin/env bash
# [Claude 준비 · 미실행] B4: 의도한 장애 — 복제 수를 kubectl로 1 → 0으로 바꾼 뒤 Argo CD가 Git 값(1)으로 되돌리는지 관찰.
# 1초마다 Deployment 숫자와 Argo CD 동기화 · 건강 상태를 CSV로 남기고, 끝에 rolloutjudge로 최종 판정한다.
source "$(dirname "$0")/lib.sh"
need kubectl
TIMEOUT=${TIMEOUT:-180}
stamp=$(ts)
base="$REC/b4_selfheal_$stamp"
csv="$base.csv"
JUDGE="$LAB/rolloutjudge/rolloutjudge.exe"
if [ ! -x "$JUDGE" ]; then
	need go
	(cd "$LAB/rolloutjudge" && go build -o rolloutjudge.exe .)
fi

t0=$(date +%s.%N)
snap() { # $1 = 단계 이름
	local d a
	d=$("${KC[@]}" -n "$NS_APP" get deploy web -o jsonpath='{.metadata.generation},{.status.observedGeneration},{.spec.replicas},{.status.replicas},{.status.readyReplicas}' 2>/dev/null || echo ",,,,")
	a=$("${KC[@]}" -n argocd get application web -o jsonpath='{.status.sync.status},{.status.health.status}' 2>/dev/null || echo ",")
	printf '%s,%s,%s,%s,%s\n' "$(now)" "$(awk -v a="$(date +%s.%N)" -v b="$t0" 'BEGIN{printf "%.1f", a-b}')" "$1" "$d" "$a" >>"$csv"
	echo "$d" | awk -F, '{print ($3==""?0:$3) " " ($5==""?0:$5)}'
}
judge() { # $1 = 이름
	"${KC[@]}" -n "$NS_APP" get deploy web -o json >"$base.$1.json"
	set +e
	"$JUDGE" -f "$base.$1.json" >"$base.$1.judge.txt" 2>&1
	echo $? >>"$base.$1.judge.txt"
	set -e
}

echo "time,elapsed_s,phase,generation,observedGeneration,spec_replicas,status_replicas,ready_replicas,argo_sync,argo_health" >"$csv"
snap before >/dev/null
judge before
echo "$(now) 변경: kubectl scale --replicas=0 (의도한 장애)" | tee "$base.summary.txt"
"${KC[@]}" -n "$NS_APP" scale deploy/web --replicas=0 | tee -a "$base.summary.txt"
snap after_change >/dev/null

restored=""
end=$(( $(date +%s) + TIMEOUT ))
while [ "$(date +%s)" -lt "$end" ]; do
	read -r spec ready < <(snap watch)
	if [ "$spec" = "1" ] && [ "$ready" = "1" ]; then
		restored=$(now)
		break
	fi
	sleep 1
done
snap final >/dev/null
judge after
{
	echo "복구(spec 1 · ready 1) 시각: ${restored:-제한 시간 ${TIMEOUT}초 안에 복구 안 됨}"
	echo "최종 판정(rolloutjudge): $(head -1 "$base.after.judge.txt") · 종료코드 $(tail -1 "$base.after.judge.txt")"
	echo "CSV: $csv"
} | tee -a "$base.summary.txt"
