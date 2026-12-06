#!/usr/bin/env bash
# P6-8 측정 6: 같은 GPU 실험(scenarios/gpu-finetune)을 두 경로로 번갈아 N회씩 착수해 비교한다.
#   수동: 자원 제출 kubectl 7개(네임스페이스 · 할당량 · LimitRange · 서비스 계정 · Role · RoleBinding · Job)
#   완료 확인은 두 경로 모두 같은 자동 조회(wait_job_complete)라 표 · 요약은 자원 제출 단계(7 ↔ 3)만 적는다
#   (run 47700223208 의 기록은 고치기 전 출력이라 수동에 완료 확인 1을 더한 「작업자 명령 8」로 남아 있다)
#   GitOps: 실험 폴더 커밋 뒤 terraform apply → push → ApplicationSet(웹훅 대신 refresh 주석) → Argo CD가 Job 적용
# 공통 조건: 같은 클러스터 · 같은 이미지(GPU 노드에 이미 있음) · 매니페스트/폴더는 시작 전에 준비 · 완료는 같은 0.5초 조회(wait_job_complete)
# 시작(t0) = 첫 명령 직전(수동) · terraform apply 직전(GitOps, 측정 1과 같은 기준). 서버 시각은 1초 단위라 ±1초 오차.
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
N=${MANUAL_RUNS:-5}
ROWS="$REC/manual_vs_gitops.tsv"
MAN="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/p6-manual"
mkdir -p "$MAN"
rel() { awk -v a="$1" -v b="$(iso_s "$2")" 'BEGIN { printf "%.0f", b - a }'; }   # t0 → 서버 시각(초, 1초 단위)

prep_manual() { # 시간 밖 준비: 사람이 미리 써 둘 YAML(Terraform 모듈과 같은 값)
	cat >"$MAN/limitrange.yaml" <<'Y'
apiVersion: v1
kind: LimitRange
metadata: { name: experiment-defaults }
spec:
  limits:
    - type: Container
      default: { cpu: 100m, memory: 32Mi }
      defaultRequest: { cpu: 10m, memory: 16Mi }
      max: { cpu: "1", memory: 512Mi }
Y
	cat >"$MAN/sa.yaml" <<'Y'
apiVersion: v1
kind: ServiceAccount
metadata: { name: runner }
automountServiceAccountToken: false
Y
}

wait_gpu_idle() { # 앞 단계에서 GPU를 요청한 파드가 GPU 노드에서 끝날 때까지(최대 180초) · 워크플로에서는 Kueue 단계(P6-7) 앞에서 돈다
	local end=$(($(date +%s) + 180)) n
	while [ "$(date +%s)" -lt "$end" ]; do
		n=$("${KC[@]}" get pods -A --field-selector "spec.nodeName=$GPU_NODE" -o json |
			jq '[.items[] | select(.status.phase=="Running" or .status.phase=="Pending") | select([.spec.containers[].resources.limits["nvidia.com/gpu"] // empty] | length > 0)] | length')
		[ "$n" = 0 ] && return 0
		sleep 2
	done
	echo "GPU 노드가 비지 않음" >&2
	return 1
}

row() { # 경로 회차 ns 명령수 t0
	local jj pj created start
	jj=$("${KC[@]}" -n "$3" get job train -o json)
	pj=$("${KC[@]}" -n "$3" get pods -l batch.kubernetes.io/job-name=train -o json)
	created=$(jq -r '.metadata.creationTimestamp' <<<"$jj")
	start=$(jq -r '[.items[].status.containerStatuses[].state.terminated.startedAt] | min' <<<"$pj")
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$(rel "$5" "$created")" "$(rel "$5" "$start")" "$(dt "$5" "$T_JOB_DONE")" | tee -a "$ROWS"
}

manual_run() {
	local i=$1 ns="exp-man-$1" t0
	t0=$(t)
	"${KC[@]}" create namespace "$ns" >/dev/null
	"${KC[@]}" -n "$ns" create quota experiment-quota --hard=pods=4,requests.cpu=1,requests.memory=512Mi,limits.cpu=1,limits.memory=512Mi,requests.nvidia.com/gpu=4 >/dev/null
	"${KC[@]}" -n "$ns" apply -f "$MAN/limitrange.yaml" >/dev/null
	"${KC[@]}" -n "$ns" apply -f "$MAN/sa.yaml" >/dev/null
	"${KC[@]}" -n "$ns" create role experiment-read --verb=get,list,watch --resource=pods,pods/log,jobs.batch >/dev/null
	"${KC[@]}" -n "$ns" create rolebinding experiment-read --role=experiment-read --serviceaccount="$ns:runner" >/dev/null
	"${KC[@]}" -n "$ns" apply -f "$P6/scenarios/gpu-finetune/manifests/job.yaml" >/dev/null
	wait_job_complete "$ns" train 1 180 || { fail_note "측정 6 수동 $i" "Job 미완료"; exit 1; }
	row 수동 "$i" "$ns" "7(kubectl)" "$t0"
}

gitops_run() {
	local i=$1 name="gpu-ft-$1" sha t0
	cp -r "$P6/scenarios/gpu-finetune" "$WORK/experiments/$name"
	sha=$(git_commit "측정 6: $name")
	t0=$(t)
	tf_apply "m6_$name" >/dev/null
	git_push
	appset_refresh
	wait_app_synced "exp-$name" "$sha" 180 || { fail_note "측정 6 GitOps $i" "동기화 실패"; exit 1; }
	wait_job_complete "exp-$name" train 1 180 || { fail_note "측정 6 GitOps $i" "Job 미완료"; exit 1; }
	row GitOps "$i" "exp-$name" "3(commit · terraform apply · push)" "$t0"
}

med() { # 경로 열번호 → 중앙값(최소~최대 · n회) · mawk에도 되게 sort로
	local v n
	v=$(awk -F'	' -v p="$1" -v c="$2" '$1==p { print $c }' "$ROWS" | sort -n)
	[ -n "$v" ] || { echo "?"; return 0; }
	n=$(wc -l <<<"$v")
	awk -v n="$n" '{ a[NR]=$1 } END { m=(n%2)?a[(n+1)/2]:(a[n/2]+a[n/2+1])/2; printf "%s(%s~%s · %d회)", m, a[1], a[n], n }' <<<"$v"
}

main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · 측정 6(수동 절차 대비 · 각 ${N}회 번갈아)"
	printf '경로\t회차\t네임스페이스\t자원 제출 단계\t시작→Job 생성(초 · 서버)\t시작→컨테이너 시작(초 · 서버)\t시작→Job 완료(초 · 관찰)\n' >"$ROWS"
	prep_manual
	wait_gpu_idle
	for i in $(seq 1 "$N"); do
		manual_run "$i"
		gitops_run "$i"
	done
	column -t -s $'\t' "$ROWS" || cat "$ROWS"
	res M6_RUNS "$N"
	res M6_MAN_TOTAL "$(med 수동 7)"
	res M6_GIT_TOTAL "$(med GitOps 7)"
	res M6_MAN_START "$(med 수동 6)"
	res M6_GIT_START "$(med GitOps 6)"
	res M6_MAN_CREATED "$(med 수동 5)"
	res M6_GIT_CREATED "$(med GitOps 5)"
	note "측정 6 수동 대비" "각 ${N}회 번갈아 · 시작→Job 완료(관찰) 중앙값 수동 $(med 수동 7)초 · GitOps $(med GitOps 7)초 · 시작→컨테이너 시작(서버) 수동 $(med 수동 6)초 · GitOps $(med GitOps 6)초 · 자원 제출 단계 수동 7 · GitOps 3(완료 확인은 양쪽 같은 자동 조회)"
}
main 2>&1 | tee "$REC/p6_manual.log"
