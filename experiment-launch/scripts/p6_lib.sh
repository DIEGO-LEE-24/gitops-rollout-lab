# P6(Terraform · GitOps로 실험 착수 자동화) 공용 함수. 각 p6_*.sh가 source 한다.
# GitHub Actions 일회용 러너 전용(로컬에서 kind를 띄우지 않는다). B · P1 스크립트와 따로 둔다(클러스터 이름도 다름).
set -euo pipefail
set -E
trap 'echo "실패: ${BASH_SOURCE[0]##*/}:${LINENO}: ${BASH_COMMAND}" >&2' ERR

P6="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # experiment-launch/
LAB="$(cd "$P6/.." && pwd)"                               # 저장소 루트
REC="$LAB/기록/p6"                                         # CI 기록(ci-records/p6-… 가지로 올라감)
mkdir -p "$REC"
RES="$REC/results.env"                                     # 측정값(KEY=값 한 줄씩)

CLUSTER=p6-launch
CTX="kind-$CLUSTER"
KC=(kubectl --context "$CTX")
CPU_NODE="$CLUSTER-worker"
GPU_NODE="$CLUSTER-worker2"
ARGOCD_VERSION=v3.6.4
ARGOCD_CORE_URL="https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/core-install.yaml"
IMG=busybox:1.37.0
REPO=experiments.git
GIT_PF_PORT=19420
WORK="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/p6-experiments-git"  # 클러스터 안 experiments.git의 작업 사본(단계 사이에 유지)
TF="$P6/terraform"
APPSET=experiments

utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
ts() { date -u +%Y%m%d_%H%M%S; }
t() { date +%s.%N | cut -c1-14; }                 # 초.밀리초(관찰 시각)
dt() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
hms() { date -u -d "@$1" +%H:%M:%S.%3NZ; }         # 관찰 시각 → UTC 시:분:초.밀리초
iso_s() { date -u -d "$1" +%s; }                   # 서버 시각(ISO, 1초 단위) → epoch
iso_dt() { echo $(($(iso_s "$2") - $(iso_s "$1"))); }

# 측정값 한 줄(같은 키가 여러 번이면 마지막 값이 유효).
res() { printf '%s=%s\n' "$1" "$2" >>"$RES"; }

# GitHub Actions 주석 값 이스케이프(% · CR · LF).
_esc() { local s=${1//'%'/'%25'}; s=${s//$'\r'/'%0D'}; s=${s//$'\n'/'%0A'}; printf '%s' "$s"; }
# note 제목 내용 — CI에선 ::notice, 로컬에선 그냥 출력. 제목에 : , 를 넣지 않는다.
note() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice title=P6 $1::$(_esc "$2")"; else echo "[P6 $1] $2"; fi
}
fail_note() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error title=P6 $1::$(_esc "$2")"; else echo "[P6 오류 $1] $2" >&2; fi
}

need() {
	local t
	for t in "$@"; do command -v "$t" >/dev/null 2>&1 || { echo "없음: $t" >&2; exit 127; }; done
}

# ---- 클러스터 안 git 서버(experiments.git) ----
gitpf_start() {
	"${KC[@]}" -n gitsrv port-forward svc/gitsrv "$GIT_PF_PORT":9418 >/dev/null 2>&1 &
	GITPF_PID=$!
	local i
	for i in $(seq 1 40); do
		if git ls-remote "git://127.0.0.1:$GIT_PF_PORT/$REPO" >/dev/null 2>&1; then return 0; fi
		sleep 0.5
	done
	echo "git 서버 포트 포워딩 실패" >&2
	return 1
}
gitpf_stop() { if [ -n "${GITPF_PID:-}" ]; then kill "$GITPF_PID" 2>/dev/null || true; wait "$GITPF_PID" 2>/dev/null || true; fi; GITPF_PID=""; }

git_commit() { # 메시지 — 작업 사본의 모든 변경(추가 · 삭제)을 커밋하고 SHA를 찍는다
	git -C "$WORK" add -A
	git -C "$WORK" -c user.name=p6-lab -c user.email=p6-lab@localhost commit -q -m "$1"
	git -C "$WORK" rev-parse HEAD
}
git_push() { # 작업 사본 main → 클러스터 안 experiments.git(force 아님)
	gitpf_start
	git -C "$WORK" push -q "git://127.0.0.1:$GIT_PF_PORT/$REPO" main
	gitpf_stop
}

# ---- Terraform(작업 사본의 experiments/를 읽는다) ----
# tf_apply 이름 → 요약 줄(Apply complete! …)을 찍는다. 전문은 $REC/tf_<이름>.log
tf_apply() {
	(cd "$TF" && terraform apply -input=false -auto-approve -no-color -var "experiments_dir=$WORK/experiments") >"$REC/tf_$1.log" 2>&1 || {
		tail -n 40 "$REC/tf_$1.log" >&2
		return 1
	}
	grep -E '^Apply complete!' "$REC/tf_$1.log" | tail -1
}
# tf_plan 이름 → plan -detailed-exitcode 종료코드를 찍는다(0 차이 없음 · 2 차이 있음 · 1 오류). 전문은 $REC/tf_<이름>.plan.txt
tf_plan() {
	local rc
	set +e
	(cd "$TF" && terraform plan -input=false -no-color -detailed-exitcode -var "experiments_dir=$WORK/experiments") >"$REC/tf_$1.plan.txt" 2>&1
	rc=$?
	set -e
	echo "$rc"
}

# ---- Argo CD ----
appset_refresh() { # Git webhook 대신: ApplicationSet에 즉시 다시 읽으라고 알린다(컨트롤러가 처리 뒤 주석을 지움)
	"${KC[@]}" -n argocd annotate applicationset "$APPSET" argocd.argoproj.io/application-set-refresh=true --overwrite >/dev/null
}
app_refresh() { # 이름… — Application에 refresh=hard(캐시 없이 다시 비교)
	"${KC[@]}" -n argocd annotate application "$@" argocd.argoproj.io/refresh=hard --overwrite >/dev/null 2>&1 || true
}
app_field() { "${KC[@]}" -n argocd get application "$1" -o jsonpath="$2" 2>/dev/null || true; }

# wait_app_synced 앱 SHA 제한초 — Application이 생기고(ApplicationSet) 그 커밋으로 동기화를 끝낼 때까지.
# 관찰 시각: T_APP_SEEN(처음 보임) · T_APP_SYNCED(Synced · 동기화 작업 Succeeded · 두 revision 모두 SHA).
wait_app_synced() {
	local app=$1 sha=$2 end=$(($(date +%s) + $3)) n=0 s=""
	T_APP_SEEN=""
	T_APP_SYNCED=""
	while [ "$(date +%s)" -lt "$end" ]; do
		s=$(app_field "$app" '{.metadata.name}|{.status.sync.status}|{.status.sync.revision}|{.status.operationState.phase}|{.status.operationState.syncResult.revision}')
		if [ -n "$s" ] && [ -z "$T_APP_SEEN" ]; then
			T_APP_SEEN=$(t)
			app_refresh "$app"
		fi
		if [ "$s" = "$app|Synced|$sha|Succeeded|$sha" ]; then
			T_APP_SYNCED=$(t)
			return 0
		fi
		n=$((n + 1))
		if [ $((n % 10)) -eq 0 ]; then
			echo "$(utc) 대기 $app: ${s:-없음}"
			if [ -z "$T_APP_SEEN" ]; then appset_refresh; else app_refresh "$app"; fi
		fi
		sleep 0.5
	done
	echo "$app가 ${3}초 안에 ${sha:0:7}로 동기화하지 않음(마지막: ${s:-없음})" >&2
	app_dump "$app" >&2
	return 1
}

app_dump() { # 앱 상태 요약(실패 진단용)
	"${KC[@]}" -n argocd get application "$1" -o jsonpath='sync={.status.sync.status} rev={.status.sync.revision} health={.status.health.status} op={.status.operationState.phase} msg={.status.operationState.message}{"\n"}cond={.status.conditions}{"\n"}res={.status.resources}{"\n"}' 2>&1 || true
	"${KC[@]}" -n argocd get applicationset "$APPSET" -o jsonpath='appset cond={.status.conditions}{"\n"}' 2>&1 || true
}

# ---- Job ----
job_state() { "${KC[@]}" -n "$1" get job "$2" -o jsonpath='{.status.succeeded}|{.status.failed}|{.status.active}' 2>/dev/null || true; }

# wait_job_complete 네임스페이스 Job 완료수 제한초 → T_JOB_DONE(관찰). 실패하면 상태를 찍고 1.
# 기다리는 동안 GPU 할당량 사용량 최대값(GPU_USED_MAX)과 GPU 노드 자원 상태 한 장($REC/<ns>.gpu_node.txt)을 남긴다.
wait_job_complete() {
	local ns=$1 job=$2 want=$3 end=$(($(date +%s) + $4)) s used snap="" sc fl
	T_JOB_DONE=""
	GPU_USED_MAX=0
	while [ "$(date +%s)" -lt "$end" ]; do
		s=$(job_state "$ns" "$job")
		used=$("${KC[@]}" -n "$ns" get resourcequota experiment-quota -o jsonpath='{.status.used.requests\.nvidia\.com/gpu}' 2>/dev/null || true)
		if [ -n "$used" ] && [ "$used" -gt "$GPU_USED_MAX" ] 2>/dev/null; then
			GPU_USED_MAX=$used
			if [ -z "$snap" ]; then
				snap=1
				{
					echo "# $(utc) $ns Job 실행 중 · 할당량 사용 requests.nvidia.com/gpu=$used"
					"${KC[@]}" -n "$ns" get resourcequota experiment-quota -o jsonpath='{.status}{"\n"}'
					"${KC[@]}" describe node "$GPU_NODE" | sed -n '/^Capacity:/,/^Events:/p'
				} >"$REC/$ns.gpu_node.txt" 2>&1 || true
			fi
		fi
		IFS='|' read -r sc fl _ <<<"$s"
		if [ "${sc:-0}" = "$want" ]; then
			T_JOB_DONE=$(t)
			return 0
		fi
		if [ "${fl:-0}" != 0 ]; then
			echo "Job $ns/$job 실패(succeeded|failed|active = $s)" >&2
			job_dump "$ns" >&2
			return 1
		fi
		sleep 0.5
	done
	echo "Job $ns/$job가 ${4}초 안에 끝나지 않음(마지막 succeeded|failed|active = $s)" >&2
	job_dump "$ns" >&2
	return 1
}

job_dump() {
	"${KC[@]}" -n "$1" get job,pods -o wide 2>&1 || true
	"${KC[@]}" -n "$1" get events --sort-by=.lastTimestamp 2>&1 | tail -n 20 || true
}

# 이벤트 메시지(종류 이유) 첫 줄을 기다린다: wait_event 네임스페이스 이유 제한초 → 메시지
wait_event() {
	local ns=$1 reason=$2 end=$(($(date +%s) + $3)) m=""
	while [ "$(date +%s)" -lt "$end" ]; do
		m=$("${KC[@]}" -n "$ns" get events --field-selector "reason=$reason" -o jsonpath='{range .items[*]}{.involvedObject.kind}/{.involvedObject.name}: {.message}{"\n"}{end}' 2>/dev/null | head -1 || true)
		if [ -n "$m" ]; then
			echo "$m"
			return 0
		fi
		sleep 1
	done
	return 1
}

# 파드 배치 표(네임스페이스 exp-*): 네임스페이스 · 파드 · 노드 · GPU 요청 · 단계
pods_table() {
	"${KC[@]}" get pods -A -o json | jq -r '
		.items[] | select(.metadata.namespace | startswith("exp-"))
		| [.metadata.namespace, .metadata.name, (.spec.nodeName // "-"),
		   ([.spec.containers[].resources.limits["nvidia.com/gpu"] // "0" | tonumber] | add | tostring),
		   .status.phase] | @tsv'
}
