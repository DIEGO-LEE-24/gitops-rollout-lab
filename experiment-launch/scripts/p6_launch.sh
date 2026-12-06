#!/usr/bin/env bash
# P6-3 측정 1: 새 실험 하나 착수 시간 — 실험 폴더 커밋 → terraform apply(네임스페이스 · 할당량 · 권한) → push
# → ApplicationSet이 Application 생성 → 동기화 → Job 완료. GPU 실험(gpu-finetune) 1개, CPU 병렬 실험(cpu-sweep) 1개를 차례로.
# 시각은 두 가지로 남긴다: 관찰 시각(이 스크립트가 0.5초 간격으로 본 첫 시각) · 서버 시각(Kubernetes 객체 타임스탬프 · 1초 단위).
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
ROWS="$REC/launch_rows.tsv"

launch() { # 이름 Job 완료수 GPU노드여야함(yes/no)
	local name=$1 job=$2 want=$3 on_gpu=$4 ns="exp-$1" app="exp-$1"
	local sha t0 t1 t2 tfsum added nres pj jj aj sched start fin nodes created
	cp -r "$P6/scenarios/$name" "$WORK/experiments/"
	sha=$(git_commit "실험 추가: $name")
	t0=$(t)
	tfsum=$(tf_apply "launch_$name")
	t1=$(t)
	git_push
	t2=$(t)
	appset_refresh
	echo "$(hms "$t0") 시작 · terraform apply $(dt "$t0" "$t1")초($tfsum) · push $(dt "$t1" "$t2")초 → ${sha:0:7}"
	if ! wait_app_synced "$app" "$sha" 180; then
		fail_note "착수 $name" "Application 동기화 실패: $(app_dump "$app" | head -c 3000)"
		exit 1
	fi
	echo "$(hms "$T_APP_SEEN") Application 보임(push +$(dt "$t2" "$T_APP_SEEN")초) · $(hms "$T_APP_SYNCED") 동기화(push +$(dt "$t2" "$T_APP_SYNCED")초)"
	if ! wait_job_complete "$ns" "$job" "$want" 180; then
		fail_note "착수 $name" "Job이 끝나지 않음: $("${KC[@]}" -n "$ns" get events --sort-by=.lastTimestamp 2>&1 | tail -n 8)"
		exit 1
	fi
	echo "$(hms "$T_JOB_DONE") Job 완료 관찰(시작 +$(dt "$t0" "$T_JOB_DONE")초)"

	# 서버 시각(1초 단위)
	jj=$("${KC[@]}" -n "$ns" get job "$job" -o json)
	pj=$("${KC[@]}" -n "$ns" get pods -l "batch.kubernetes.io/job-name=$job" -o json)
	aj=$("${KC[@]}" -n argocd get application "$app" -o json)
	echo "$jj" >"$REC/launch_$name.job.json"
	echo "$pj" >"$REC/launch_$name.pods.json"
	echo "$aj" >"$REC/launch_$name.app.json"
	created=$(jq -r '.metadata.creationTimestamp' <<<"$jj")
	fin=$(jq -r '.status.completionTime' <<<"$jj")
	sched=$(jq -r '[.items[].status.conditions[] | select(.type=="PodScheduled") | .lastTransitionTime] | min' <<<"$pj")
	start=$(jq -r '[.items[].status.containerStatuses[].state.terminated.startedAt] | min' <<<"$pj")
	local cfin
	cfin=$(jq -r '[.items[].status.containerStatuses[].state.terminated.finishedAt] | max' <<<"$pj")
	nodes=$(jq -r '[.items[].spec.nodeName] | group_by(.) | map("\(.[0])×\(length)") | join(",")' <<<"$pj")
	nres=$(jq -r '.status.resources | length' <<<"$aj")
	added=$(sed -nE 's/.*Resources: ([0-9]+) added.*/\1/p' <<<"$tfsum")
	{
		echo "서버 시각: Application 생성 $(jq -r '.metadata.creationTimestamp' <<<"$aj") · 동기화 작업 $(jq -r '.status.operationState.startedAt' <<<"$aj") ~ $(jq -r '.status.operationState.finishedAt' <<<"$aj")"
		echo "  Job 생성 $created · 첫 PodScheduled $sched · 컨테이너 $start ~ $cfin · Job completionTime $fin · 노드 $nodes"
	}

	# 배치 확인: GPU 실험은 GPU 노드에만, CPU 실험은 GPU 노드가 아닌 곳에만
	if [ "$on_gpu" = yes ] && [ "$nodes" != "$GPU_NODE×$want" ]; then
		fail_note "착수 $name" "GPU Job이 GPU 노드가 아닌 곳에 놓임: $nodes"
		exit 1
	fi
	if [ "$on_gpu" = no ] && grep -q "$GPU_NODE" <<<"$nodes"; then
		fail_note "착수 $name" "CPU Job이 GPU 노드에 놓임: $nodes"
		exit 1
	fi

	local k="L_${name//-/_}"
	k=${k^^}
	res "${k}_SHA" "${sha:0:7}"
	res "${k}_START_UTC" "$(hms "$t0")"
	res "${k}_TF_APPLY_S" "$(dt "$t0" "$t1")"
	res "${k}_TF_SUMMARY" "$tfsum"
	res "${k}_PUSH_S" "$(dt "$t1" "$t2")"
	res "${k}_PUSH_TO_APP_S" "$(dt "$t2" "$T_APP_SEEN")"
	res "${k}_PUSH_TO_SYNCED_S" "$(dt "$t2" "$T_APP_SYNCED")"
	res "${k}_SYNCED_TO_DONE_S" "$(dt "$T_APP_SYNCED" "$T_JOB_DONE")"
	res "${k}_TOTAL_S" "$(dt "$t0" "$T_JOB_DONE")"
	res "${k}_SRV_SCHED_TO_COMPLETE_S" "$(iso_dt "$sched" "$fin")"
	res "${k}_SRV_CONTAINER_RUN_S" "$(iso_dt "$start" "$cfin")"
	res "${k}_SRV_JOBCREATE_TO_COMPLETE_S" "$(iso_dt "$created" "$fin")"
	res "${k}_NODES" "$nodes"
	res "${k}_GPU_USED_MAX" "$GPU_USED_MAX"
	res "${k}_TF_ADDED" "${added:-?}"
	res "${k}_ARGO_RESOURCES" "$nres"
	[ -s "$ROWS" ] || printf '실험\t커밋\tterraform apply(초)\tpush(초)\tpush→Application(초)\tpush→동기화(초)\t동기화→Job 완료(초)\t합계(초)\t서버: PodScheduled→completionTime(초)\t서버: 컨테이너 실행(초)\t노드\tGPU 할당량 사용 최대\tTerraform 자원\tArgo 자원\n' >"$ROWS"
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "${sha:0:7}" "$(dt "$t0" "$t1")" "$(dt "$t1" "$t2")" \
		"$(dt "$t2" "$T_APP_SEEN")" "$(dt "$t2" "$T_APP_SYNCED")" "$(dt "$T_APP_SYNCED" "$T_JOB_DONE")" "$(dt "$t0" "$T_JOB_DONE")" \
		"$(iso_dt "$sched" "$fin")" "$(iso_dt "$start" "$cfin")" "$nodes" "$GPU_USED_MAX" "${added:-?}" "$nres" >>"$ROWS"
	note "착수 $name" "합계 $(dt "$t0" "$T_JOB_DONE")초 = terraform apply $(dt "$t0" "$t1")초($tfsum) + push $(dt "$t1" "$t2")초 + push→동기화 $(dt "$t2" "$T_APP_SYNCED")초(Application 생성 +$(dt "$t2" "$T_APP_SEEN")초) + 동기화→Job 완료 $(dt "$T_APP_SYNCED" "$T_JOB_DONE")초 · 서버 PodScheduled→완료 $(iso_dt "$sched" "$fin")초(컨테이너 실행 $(iso_dt "$start" "$cfin")초) · 노드 $nodes · GPU 할당량 사용 최대 $GPU_USED_MAX"
	note "수작업 대비 $name" "이 실험에서 Terraform이 만든 자원 ${added:-?}개 + Argo CD가 만든 자원 ${nres}개 → 손으로 하면 kubectl 생성 명령 $((${added:-0} + nres))개 + 완료 확인 1개 · 자동화 경로는 git push 1번 + terraform apply 1번"
}

main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · 측정 1(새 실험 착수)"
	launch gpu-finetune train 1 yes
	launch cpu-sweep sweep 3 no
	column -t -s $'\t' "$ROWS" || cat "$ROWS"
}
main 2>&1 | tee "$REC/p6_launch.log"
