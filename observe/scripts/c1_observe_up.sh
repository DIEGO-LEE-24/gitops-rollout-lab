#!/usr/bin/env bash
# [Claude Code 구현 · 12-06] C1: B1~B3가 만든 클러스터에 관측 도구를 올리고, 경보 전달 경로가 실제로 열렸는지 확인한다.
# kube-state-metrics(공식 매니페스트 · digest 고정) → Prometheus(1초 수집 · 규칙 1개) → Alertmanager → 클러스터 안 웹훅 수신기.
source "$(dirname "$0")/../../scripts/lib.sh"
need kubectl curl
OBS="$LAB/observe"
out="$REC/c1_observe_$(ts).log"
pf_pids=()
cleanup() { for p in "${pf_pids[@]}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT
pf() { # $1 = svc  $2 = 로컬:원격 포트
	"${KC[@]}" -n monitoring port-forward "svc/$1" "$2" >/dev/null 2>&1 &
	pf_pids+=($!)
}
retry() { # $1 = 횟수 · 나머지 = 명령(함수) — 2초 간격 재시도
	local n=$1; shift
	for _ in $(seq 1 "$n"); do "$@" && return 0; sleep 2; done
	return 1
}
# 확인 함수들: 출력을 변수에 받은 뒤 비교(grep -q를 파이프 끝에 두면 앞 명령이 SIGPIPE로 실패 처리될 수 있음)
PQ="http://127.0.0.1:19090/api/v1/query?query="
has() { # $1 = URL  $2 = 찾을 글자
	local r
	r=$(curl -fsS "$1" 2>/dev/null) || return 1
	[[ "$r" == *"$2"* ]]
}
ksm_up() { has "${PQ}up%7Bjob%3D%22kube-state-metrics%22%7D" '"1"]'; }
web_metric() { has "${PQ}kube_deployment_status_replicas_available%7Bnamespace%3D%22lab-app%22%2Cdeployment%3D%22web%22%7D" '"value"'; }
am_found() { has "http://127.0.0.1:19090/api/v1/alertmanagers" '9093'; }
pathcheck_seen() { local l; l=$("${KC[@]}" -n monitoring logs deploy/webhook 2>/dev/null) || return 1; [[ "$l" == *PathCheck* ]]; }
{
	trap cleanup EXIT   # 이 블록은 파이프 안(하위 셸)에서 돌아 포트 포워딩 정리도 여기서 건다
	echo "시각 $(now) · C1 관측 도구 설치"
	"${KC[@]}" apply -k "$OBS/ksm"
	"${KC[@]}" apply -f "$OBS/monitoring/namespace.yaml"
	"${KC[@]}" apply -f "$OBS/monitoring/webhook.yaml" -f "$OBS/monitoring/alertmanager.yaml" -f "$OBS/monitoring/prometheus.yaml"
	"${KC[@]}" -n kube-system rollout status deploy/kube-state-metrics --timeout=240s
	for d in webhook alertmanager prometheus; do "${KC[@]}" -n monitoring rollout status "deploy/$d" --timeout=240s; done
	"${KC[@]}" get pods -A -o wide
	echo "-- 실제로 돌고 있는 이미지(digest)"
	"${KC[@]}" get pods -n monitoring -o jsonpath='{range .items[*]}{.metadata.name}{"  "}{.status.containerStatuses[0].imageID}{"\n"}{end}'
	"${KC[@]}" get pods -n kube-system -l app.kubernetes.io/name=kube-state-metrics -o jsonpath='{range .items[*]}{.metadata.name}{"  "}{.status.containerStatuses[0].imageID}{"\n"}{end}'

	pf prometheus 19090:9090
	pf alertmanager 19093:9093
	sleep 3
	echo "-- 확인 1: Prometheus가 kube-state-metrics를 읽는가(up == 1)"
	retry 30 ksm_up || { echo "kube-state-metrics 수집 실패"; exit 1; }
	curl -fsS "http://127.0.0.1:19090/api/v1/query?query=up%7Bjob%3D%22kube-state-metrics%22%7D"; echo
	echo "-- 확인 2: web의 가용 복제 지표가 보이는가"
	retry 30 web_metric || { echo "web 지표 없음"; exit 1; }
	curl -fsS "http://127.0.0.1:19090/api/v1/query?query=kube_deployment_status_replicas_available%7Bnamespace%3D%22lab-app%22%2Cdeployment%3D%22web%22%7D"; echo
	echo "-- 확인 3: 규칙이 올라왔는가"
	rules=$(curl -fsS "http://127.0.0.1:19090/api/v1/rules"); [[ "$rules" == *'"name":"WebUnavailable"'* ]] || { echo "규칙 WebUnavailable 없음"; exit 1; }; echo "WebUnavailable 규칙 확인"
	echo "-- 확인 4: Prometheus가 Alertmanager를 찾았는가"
	retry 30 am_found || { echo "Prometheus가 Alertmanager를 못 찾음"; exit 1; }
	curl -fsS http://127.0.0.1:19090/api/v1/alertmanagers; echo
	echo "-- 확인 5: 전달 경로 점검 — Alertmanager에 시험 경보(PathCheck)를 직접 넣어 웹훅까지 가는지(규칙과 무관)"
	s=$(date -u +%Y-%m-%dT%H:%M:%S.000Z); e=$(date -u -d '+4 seconds' +%Y-%m-%dT%H:%M:%S.000Z)
	curl -fsS -XPOST -H 'Content-Type: application/json' http://127.0.0.1:19093/api/v2/alerts \
		-d "[{\"labels\":{\"alertname\":\"PathCheck\",\"severity\":\"none\"},\"startsAt\":\"$s\",\"endsAt\":\"$e\"}]"
	echo "  넣은 시각 $s · 끝 $e"
	retry 15 pathcheck_seen || { echo "웹훅에 PathCheck가 오지 않음 — 전달 경로 실패"; exit 1; }
	sleep 8
	echo "-- 웹훅 수신기가 받은 것(지금까지)"
	"${KC[@]}" -n monitoring logs deploy/webhook | cut -c1-300
	wl=$("${KC[@]}" -n monitoring logs deploy/webhook)
	if [[ "$wl" != *'"status": "resolved"'* ]]; then
		echo "주의: PathCheck resolved가 아직 안 옴(계속 진행)"
	fi
	echo "C1 끝 $(now)"
} 2>&1 | tee "$out"
echo "기록: $out"
