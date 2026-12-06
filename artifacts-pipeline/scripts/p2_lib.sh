# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 스크립트 공용 함수(bash · CI 러너 기준). 각 p2_*.sh가 source 한다.
# 결과는 GitHub 주석(::notice · ::error)과 기록/p2_ci_<실행 번호>/results.env(키=값)에 같이 남긴다.
set -euo pipefail
exec 3>&1 # 원래 표준출력 — $(...) 안에서 부른 함수의 주석도 여기로 내보낸다
P2="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB="$(cd "$P2/.." && pwd)"
OUT="$LAB/기록/p2_ci_${GITHUB_RUN_ID:-local}"
mkdir -p "$OUT"
RES="$OUT/results.env"
CLUSTER=p2-artifacts
NS=p2-artifacts
KC=(kubectl --context "kind-$CLUSTER" -n "$NS")
GIT_SHA="${GITHUB_SHA:-$(git -C "$LAB" rev-parse HEAD 2>/dev/null || echo unknown)}"

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# 주석 값 정리: % → %25, 줄바꿈 → 공백
_esc() { printf '%s' "$1" | tr '\r\n' '  ' | sed 's/%/%25/g'; }

# note 이름 값 — 주석 한 줄 + results.env 한 줄
note() {
	echo "::notice title=P2 $1::$(_esc "$2")" >&3
	printf '%s=%s\n' "$1" "$2" >>"$RES"
}

# kv 이름 값 — results.env에만(주석 없음)
kv() { printf '%s=%s\n' "$1" "$2" >>"$RES"; }

# fail 이름 값 — 오류 주석을 남기고 멈춘다
fail() {
	echo "::error title=P2 $1::$(_esc "$2")" >&3
	printf 'FAIL %s=%s\n' "$1" "$2" >>"$RES"
	exit 1
}

# get 이름 — results.env에서 마지막 값
get() { grep -E "^$1=" "$RES" | tail -1 | cut -d= -f2-; }

# job_yaml 역할(produce|consume) 이름 RUN_ID SEED UPLOAD_SLEEP
job_yaml() {
	sed -e "s|__ROLE__|$1|g" -e "s|__NAME__|$2|g" -e "s|__RUN_ID__|${3:-}|g" \
		-e "s|__SEED__|${4:-1}|g" -e "s|__UPLOAD_SLEEP__|${5:-0}|g" -e "s|__GIT_SHA__|$GIT_SHA|g" \
		"$P2/k8s/job.tmpl.yaml"
}

# job_pod 이름 — Job이 만든 파드 이름(없으면 빈 값)
job_pod() { "${KC[@]}" get pods -l "job-name=$1" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true; }

# log_tail_error 이름 [바이트] — 로그 끝을 오류 주석으로(CI 로그를 직접 못 읽는 경우 대비)
log_tail_error() {
	echo "::error title=P2 $1 log::$(_esc "$(tail -c "${2:-700}" "$OUT/$1.log" 2>/dev/null)")" >&3
}

# wait_job 이름 [초] — 파드가 끝날 때까지 기다려 로그를 $OUT/이름.log에 저장하고 컨테이너 종료코드를 출력
wait_job() {
	local name=$1 limit=${2:-240} i pod="" phase=""
	for ((i = 0; i < limit; i++)); do
		pod=$(job_pod "$name")
		if [ -n "$pod" ]; then
			phase=$("${KC[@]}" get pod "$pod" -o jsonpath='{.status.phase}' 2>/dev/null || true)
			case "$phase" in Succeeded | Failed) break ;; esac
		fi
		sleep 1
	done
	if [ -n "$pod" ]; then "${KC[@]}" logs "$pod" >"$OUT/$name.log" 2>&1 || true; fi
	case "$phase" in
	Succeeded | Failed)
		"${KC[@]}" get pod "$pod" -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}'
		;;
	*)
		"${KC[@]}" describe job "$name" >"$OUT/$name.describe.txt" 2>&1 || true
		echo "::error title=P2 $name::${limit}초 안에 끝나지 않음(phase=${phase:-없음}) $(_esc "$(tail -c 400 "$OUT/$name.describe.txt")")" >&3
		return 1
		;;
	esac
}

# result_json 이름 — 로그의 마지막 RESULT 줄(JSON). 없으면 빈 값
result_json() { { grep '^RESULT ' "$OUT/$1.log" || true; } | tail -1 | cut -c8-; }

# run_producer 이름 RUN_ID SEED — 생산자 Job을 끝까지 돌리고 종료코드를 출력
run_producer() {
	job_yaml produce "$1" "$2" "$3" 0 | "${KC[@]}" apply -f - >/dev/null
	wait_job "$1" 240
}

# run_consumer 이름 — 소비자 Job(새 파드 · 빈 /work)을 돌리고 종료코드를 출력
run_consumer() {
	job_yaml consume "$1" | "${KC[@]}" apply -f - >/dev/null
	wait_job "$1" 180
}

# tool 인자… — toolbox 파드에서 s3tool.py
tool() { "${KC[@]}" exec toolbox -- python /app/s3tool.py "$@"; }

# new_run_id 접미사 — run-<UTC 시각>-<접미사>
new_run_id() { echo "run-$(date -u +%Y%m%dT%H%M%SZ)-$1"; }
