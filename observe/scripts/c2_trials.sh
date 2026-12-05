#!/usr/bin/env bash
# [Claude Code 구현 · 12-06] C2: 자동 복구 반복 측정 + 경보 발화 · 전달 · 해결 관찰(같은 실행 안).
#
# 1단계(기본 설정): Argo CD v3.6.4의 self-heal backoff는 기본값이 「2초에서 시작 · 3배씩 · 최대 300초」다
#   (controller/appcontroller.go selfHealRemainingBackoff · 같은 Git 리비전에서 자동 복구가 거듭될수록 다음 복구가 늦어짐).
#   복제 수 1 → 0을 P1_N번, 복구 뒤 P1_GAP초 간격으로 거듭해 복구가 실제로 늦어지는지 본다.
#   늦어진 회차는 가용 복제 0이 10초를 넘으므로 경보(for 10s)가 firing → 웹훅 → 복구 → resolved 순서로 와야 한다.
# 2단계(반복 측정): backoff 배수만 1로 바꿔(2초 고정) 컨트롤러를 다시 띄운 뒤, P2_N번 반복해 감지 · 동기화 · 파드 준비 시간만 잰다.
#   간격 P2_GAP초 > 2초라 backoff 대기는 0이어야 한다. 이 단계의 짧은 장애(10초 미만)는 경보가 오지 않아야 한다.
#
# 시각은 모두 러너 시계(date +%s.%N). kind 노드는 같은 커널 시계를 쓰므로 웹훅 수신 시각과 비교할 수 있다.
source "$(dirname "$0")/../../scripts/lib.sh"
need kubectl curl python3
P1_N=${P1_N:-5}; P1_GAP=${P1_GAP:-3}; P1_TIMEOUT=${P1_TIMEOUT:-150}
P2_N=${P2_N:-20}; P2_GAP=${P2_GAP:-5}; P2_TIMEOUT=${P2_TIMEOUT:-60}
base="$REC/c2_$(ts)"
TR="$base.trials.csv"; WD="$base.watch_deploy.log"; WA="$base.watch_app.log"
JUDGE="$LAB/rolloutjudge/rolloutjudge.exe"

bg=()
cleanup() {
	for p in "${bg[@]}"; do kill "$p" 2>/dev/null || true; done
	pkill -f "rollout-lab .*--watch" 2>/dev/null || true
}
watch_loop() { # $1 = 파일 · 나머지 = kubectl 인자(끊기면 다시 붙음 · 줄마다 받은 시각을 앞에 붙임)
	local f=$1; shift
	while :; do
		"${KC[@]}" "$@" --watch 2>/dev/null | while IFS= read -r l; do printf '%s,%s\n' "$(date +%s.%N)" "$l"; done >>"$f" || true   # kubectl이 끊겨도 이 감시 루프는 살아 있게
		sleep 0.2
	done
}
dep() { "${KC[@]}" -n "$NS_APP" get deploy web -o jsonpath='{.spec.replicas},{.status.readyReplicas},{.status.availableReplicas}' 2>/dev/null || true; }
app() { "${KC[@]}" -n argocd get application web -o jsonpath='{.status.sync.status},{.status.health.status},{.status.operationState.phase}' 2>/dev/null || true; }
wait_stable() { # $1 = 제한 초 — 복제 1 · 준비 1 · 가용 1 이고 Argo CD가 Synced · Healthy · 마지막 작업 Succeeded
	local end=$(( $(date +%s) + $1 )) d="" a=""
	while [ "$(date +%s)" -lt "$end" ]; do
		d=$(dep); a=$(app)
		[ "$d" = "1,1,1" ] && [ "$a" = "Synced,Healthy,Succeeded" ] && return 0
		sleep 0.3
	done
	echo "$(now) 안정 상태에 못 감: deploy=$d app=$a"
	return 1
}
trial() { # $1 = 단계  $2 = 번호  $3 = 제한 초
	local t_req t_done t_seen="" ok=0 down=0 d end
	t_req=$(date +%s.%N)
	"${KC[@]}" -n "$NS_APP" scale deploy/web --replicas=0 >/dev/null
	t_done=$(date +%s.%N)
	end=$(( $(date +%s) + $3 ))
	while [ "$(date +%s)" -lt "$end" ]; do
		d=$(dep)
		[ "$d" != "1,1,1" ] && down=1
		if [ "$down" = 1 ] && [ "$d" = "1,1,1" ]; then t_seen=$(date +%s.%N); ok=1; break; fi
		sleep 0.2
	done
	echo "$1,$2,$t_req,$t_done,$t_seen,$ok" >>"$TR"
	echo "$(now) $1-$2 복구=$([ "$ok" = 1 ] && echo 예 || echo "아니오(제한 $3초)") · 확인 폴링 기준 $(awk -v a="${t_seen:-0}" -v b="$t_done" 'BEGIN{ if (a>0) printf "%.1f초", a-b; else print "-" }')"
}

{
	trap cleanup EXIT
	echo "시각 $(now) · C2 · 1단계 기본 backoff ${P1_N}회(복구 뒤 ${P1_GAP}초 간격) · 2단계 배수 1 ${P2_N}회(복구 뒤 ${P2_GAP}초 간격)"
	echo "phase,i,t_req,t_done,t_seen,ok" >"$TR"
	watch_loop "$WD" -n "$NS_APP" get deploy web -o jsonpath='{.metadata.generation},{.status.observedGeneration},{.spec.replicas},{.status.replicas},{.status.readyReplicas},{.status.availableReplicas}{"\n"}' &
	bg+=($!)
	watch_loop "$WA" -n argocd get application web -o jsonpath='{.status.sync.status},{.status.health.status},{.status.operationState.phase},{.status.operationState.operation.sync.autoHealAttemptsCount},{.status.operationState.startedAt},{.status.operationState.finishedAt}{"\n"}' &
	bg+=($!)
	sleep 2
	wait_stable 120

	echo "-- 1단계: 기본 설정(argocd-cmd-params-cm의 self-heal 값 = 비어 있으면 기본 2초 · 3배 · 300초)"
	echo "cmd-params data: $("${KC[@]}" -n argocd get configmap argocd-cmd-params-cm -o jsonpath='{.data}')"
	for i in $(seq 1 "$P1_N"); do
		wait_stable 400 || break
		sleep "$P1_GAP"
		trial p1 "$i" "$P1_TIMEOUT"
	done
	wait_stable 400 || true
	"${KC[@]}" -n argocd logs statefulset/argocd-application-controller --timestamps 2>/dev/null \
		| grep -E 'app=argocd/web|application=web|"web"' | grep -iE 'auto-sync|self.?heal|Skipping|Initiated' >"$base.controller_p1.log" || true
	echo "1단계 컨트롤러 로그(자동 동기화 관련) $(wc -l <"$base.controller_p1.log")줄"

	echo "-- 2단계: backoff 배수만 1로(2초 고정) · 나머지 기본값 · 컨트롤러 재시작"
	"${KC[@]}" -n argocd patch configmap argocd-cmd-params-cm --type merge -p '{"data":{"controller.self.heal.backoff.factor":"1"}}'
	"${KC[@]}" -n argocd rollout restart statefulset/argocd-application-controller
	"${KC[@]}" -n argocd rollout status statefulset/argocd-application-controller --timeout=240s
	echo "적용 확인(컨트롤러 환경변수): $("${KC[@]}" -n argocd exec statefulset/argocd-application-controller -- printenv ARGOCD_APPLICATION_CONTROLLER_SELF_HEAL_BACKOFF_FACTOR 2>/dev/null || echo '읽기 실패')"
	wait_stable 240
	for i in $(seq 1 "$P2_N"); do
		wait_stable 120 || break
		sleep "$P2_GAP"
		trial p2 "$i" "$P2_TIMEOUT"
	done
	wait_stable 120 || true
	echo "$(now) 반복 끝 · resolved 알림을 기다림 20초"
	sleep 20

	echo "-- 수집"
	"${KC[@]}" -n argocd logs statefulset/argocd-application-controller --timestamps 2>/dev/null \
		| grep -E 'app=argocd/web|application=web|"web"' | grep -iE 'auto-sync|self.?heal|Skipping|Initiated' >"$base.controller_p2.log" || true
	"${KC[@]}" -n monitoring logs deploy/webhook >"$base.webhook.jsonl"
	echo "웹훅 수신 $(wc -l <"$base.webhook.jsonl")건"
	"${KC[@]}" -n monitoring port-forward svc/prometheus 19090:9090 >/dev/null 2>&1 &
	bg+=($!)
	sleep 3
	curl -fsS -G http://127.0.0.1:19090/api/v1/query --data-urlencode 'query=ALERTS{alertname="WebUnavailable"}[40m]' >"$base.prom_alerts.json"
	curl -fsS -G http://127.0.0.1:19090/api/v1/query --data-urlencode 'query=kube_deployment_status_replicas_available{namespace="lab-app",deployment="web"}[40m]' >"$base.prom_available.json"
	echo "Prometheus 원자료 저장(ALERTS · 가용 복제)"

	if [ ! -x "$JUDGE" ]; then (cd "$LAB/rolloutjudge" && go build -o rolloutjudge.exe .); fi
	"${KC[@]}" -n "$NS_APP" get deploy web -o json >"$base.final.json"
	set +e; "$JUDGE" -f "$base.final.json" >"$base.final.judge.txt" 2>&1; echo $? >>"$base.final.judge.txt"; set -e
	echo "최종 판정(rolloutjudge): $(head -1 "$base.final.judge.txt") · 종료코드 $(tail -1 "$base.final.judge.txt")"

	python3 "$LAB/observe/scripts/c3_analyze.py" "$base"
	echo "C2 끝 $(now)"
} 2>&1 | tee "$base.log"
echo "기록: $base.*"
