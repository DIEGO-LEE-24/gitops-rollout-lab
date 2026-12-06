#!/usr/bin/env bash
# P6 요약: results.env(측정값)와 착수 표를 마크다운으로 → $REC/summary.md + 작업 요약 칸. 없는 값은 「기록 없음」(지어내지 않음).
source "$(dirname "$0")/p6_lib.sh"
set +e
trap - ERR
v() { local x; x=$(grep -E "^$1=" "$RES" 2>/dev/null | tail -1 | cut -d= -f2-); echo "${x:-기록 없음}"; }
{
	echo "### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — $(utc) · 커밋 ${GITHUB_SHA:-로컬} · 실행 ${GITHUB_RUN_ID:-로컬}-${GITHUB_RUN_ATTEMPT:-}"
	echo "- 클러스터: kind control-plane 1 + worker 2 · 생성 $(v CLUSTER_CREATE_S)초 · GPU 노드 $(v GPU_NODE)(nvidia.com/gpu capacity/allocatable $(v GPU_NODE_GPU) · 가짜 확장 자원 · device plugin 없음)"
	echo "- 초기 구성(cpu-baseline): terraform apply $(v BOOT_TF_APPLY_S)초($(v BOOT_TF_SUMMARY)) · push→동기화 $(v BOOT_PUSH_TO_SYNCED_S)초 · 합계 $(v BOOT_TOTAL_S)초"
	echo
	echo "#### 측정 1 새 실험 착수"
	if [ -s "$REC/launch_rows.tsv" ]; then
		awk -F'\t' '{ line="|"; for (i=1;i<=NF;i++) line=line " " $i " |"; print line;
			if (NR==1) { sep="|"; for (i=1;i<=NF;i++) sep=sep "---|"; print sep } }' "$REC/launch_rows.tsv"
	else
		echo "- 기록 없음"
	fi
	echo
	echo "#### 측정 2 에이전트 $(v S_N)개 한 번에"
	echo "- terraform apply $(v S_TF_APPLY_S)초($(v S_TF_SUMMARY)) · push $(v S_PUSH_S)초"
	echo "- push → Application 모두 생성 $(v S_PUSH_TO_ALL_APPS_S)초 · 모두 동기화 $(v S_PUSH_TO_ALL_SYNCED_S)초 · 모두 Healthy $(v S_PUSH_TO_ALL_HEALTHY_S)초 · 둘 다 $(v S_PUSH_TO_ALL_DONE_S)초 · 합계(terraform 시작부터) $(v S_TOTAL_S)초"
	echo "- Ready $(v S_READY) · Healthy 아님 $(v S_NOT_HEALTHY) · 동기화 재시도 합계 $(v S_RETRIES) · 컨테이너 재시작 $(v S_RESTARTS) · Running 아닌 파드 $(v S_NOT_RUNNING) · 노드 분포 $(v S_NODES)"
	echo
	echo "#### 측정 3 가드레일"
	echo "- GPU 5개 요청(할당량 4): $(v G_OVERQUOTA_EVENT) · 파드 $(v G_OVERQUOTA_PODS)개 · 할당량 사용/한도 $(v G_OVERQUOTA_QUOTA_USED) · Argo $(v G_OVERQUOTA_ARGO)"
	echo "- toleration 없는 GPU Job: $(v G_NOTOL_EVENT) · 파드 $(v G_NOTOL_PHASE) · nodeName $(v G_NOTOL_NODE) · Argo $(v G_NOTOL_ARGO)"
	echo "- 배치: GPU 요청 없는 exp-* 파드 $(v P_CPU_PODS)개 중 GPU 노드 $(v P_CPU_ON_GPU)개 · GPU 요청 파드 GPU 노드 $(v P_GPU_ON_GPU)개 · 다른 노드 $(v P_GPU_ELSEWHERE)개 · 미배치 $(v P_GPU_UNSCHEDULED)개"
	echo "- GPU 노드의 전체 파드: $(v P_GPU_NODE_PODS)"
	echo "- 폴더 삭제(gpu-finetune): push→Job 삭제 $(v R_PUSH_TO_JOB_GONE_S)초 · Application 삭제 $(v R_PUSH_TO_APP_GONE_S)초 → terraform apply $(v R_TF_APPLY_S)초($(v R_TF_SUMMARY)) → $(v R_NAMESPACE_AFTER) · Application 수 $(v R_APPS)"
	echo
	echo "#### 측정 4 할당량 드리프트"
	echo "- requests.nvidia.com/gpu $(v D_QUOTA) · plan 종료코드 $(v D_PLAN_CODES) · $(v D_DIFF) · 드리프트 시각 $(v D_TIME)"
	echo
	echo "#### 측정 5 Kueue GPU 경합(Kueue $(v K_VERSION) · 가짜 GPU 4)"
	if [ -s "$REC/kueue_contention.tsv" ]; then
		awk -F'	' '{ line="|"; for (i=1;i<=NF;i++) line=line " " $i " |"; print line;
			if (NR==1) { sep="|"; for (i=1;i<=NF;i++) sep=sep "---|"; print sep } }' "$REC/kueue_contention.tsv"
	fi
	echo "- 경합: 허용 회차(관찰 · 같은 회차는 +) $(v K1_ORDER) · 전체 소요 $(v K1_MAKESPAN_SRV_S)초(서버) · push→마지막 완료 $(v K1_MAKESPAN_OBS_S)초(관찰) · GPU 사용 최대 Kueue $(v K1_PEAK_CQ)($(v K1_PEAK_CQ_DETAIL)) · 노드 $(v K1_PEAK_NODE)"
	echo "- Kueue가 붙인 배치 조건: $(v K1_INJECTED)"
	echo "- 빌리기: $(v K2_BORROW_USAGE) · $(v K2_BORROW_ADMIT_OBS)"
	echo "- 되찾기: 선점 $(v K2_RECLAIM_VICTIM) · Preempted $(v K2_RECLAIM_PREEMPTED) · $(v K2_RECLAIM_SRV) · $(v K2_RECLAIM_OBS) · 뒤 $(v K2_RECLAIM_USAGE)"
	echo "- 우선순위: 선점 $(v K3_VICTIM) · Preempted $(v K3_PREEMPTED) · $(v K3_SRV) · $(v K3_OBS) · 뒤 $(v K3_USAGE) · urgent 완료 $(v K3_URGENT_FINISHED_OBS) · 다시 들어온 것 $(v K3_READMITTED) · 그 2초 뒤 $(v K3_FINAL_USAGE)"
	echo
	echo "#### 측정 6 수동 절차(kubectl 8개) 대비 GitOps · 각 $(v M6_RUNS)회 번갈아"
	if [ -s "$REC/manual_vs_gitops.tsv" ]; then
		awk -F'\t' '{ line="|"; for (i=1;i<=NF;i++) line=line " " $i " |"; print line;
			if (NR==1) { sep="|"; for (i=1;i<=NF;i++) sep=sep "---|"; print sep } }' "$REC/manual_vs_gitops.tsv"
	fi
	echo "- 중앙값(범위): 시작→Job 완료(관찰) 수동 $(v M6_MAN_TOTAL) · GitOps $(v M6_GIT_TOTAL) · 시작→컨테이너 시작(서버) 수동 $(v M6_MAN_START) · GitOps $(v M6_GIT_START) · 시작→Job 생성(서버) 수동 $(v M6_MAN_CREATED) · GitOps $(v M6_GIT_CREATED)"
} >"$REC/summary.md"
cat "$REC/summary.md" >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"
exit 0
