#!/usr/bin/env bash
# P6-5 측정 2: 「에이전트」 실험 N개(기본 30)를 한 커밋 · 한 번의 push로 착수 → 모두 Healthy · Ready까지 시간과 실패.
# 에이전트마다 네임스페이스 · 할당량(GPU 0) · 권한(Terraform 모듈 1개 = 자원 6개)과 Deployment 1개(Argo CD Application 1개).
# 이어서 측정 3의 배치 확인: GPU를 요청하지 않은 파드가 GPU 노드에 하나도 없는지(에이전트 N개 포함) 본다.
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
N=${AGENT_COUNT:-30}
main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · 측정 2(에이전트 $N개 한 번에 착수)"
	bash "$P6/scripts/p6_gen_agents.sh" "$N" "$WORK/experiments"
	local sha tfsum t0 t1 t2 j c_exist c_sync c_healthy seen new
	local t_all_exist="" t_all_sync="" t_all_healthy="" n=0 end
	sha=$(git_commit "에이전트 $N개 추가")
	t0=$(t)
	tfsum=$(tf_apply scale)
	t1=$(t)
	git_push
	t2=$(t)
	appset_refresh
	echo "$(hms "$t0") 시작 · terraform apply $(dt "$t0" "$t1")초($tfsum) · push $(dt "$t1" "$t2")초 → ${sha:0:7}"
	seen=" "
	end=$(($(date +%s) + 420))
	while [ "$(date +%s)" -lt "$end" ]; do
		j=$("${KC[@]}" -n argocd get applications -l lab/type=agent -o json 2>/dev/null || echo '{"items":[]}')
		read -r c_exist c_sync c_healthy < <(jq -r --arg sha "$sha" '
			[.items[]] as $a
			| [($a | length),
			   ($a | map(select(.status.sync.status == "Synced" and .status.operationState.phase == "Succeeded" and .status.operationState.syncResult.revision == $sha)) | length),
			   ($a | map(select(.status.health.status == "Healthy")) | length)] | @tsv' <<<"$j")
		# 새로 보인 Application에 refresh=hard(웹훅이 하는 일 대신)
		new=$(jq -r '.items[].metadata.name' <<<"$j" | while read -r a; do case "$seen" in *" $a "*) ;; *) printf '%s ' "$a" ;; esac; done)
		if [ -n "$new" ]; then
			# shellcheck disable=SC2086
			app_refresh $new
			seen="$seen$new"
		fi
		[ -z "$t_all_exist" ] && [ "$c_exist" -ge "$N" ] && t_all_exist=$(t) && echo "$(hms "$t_all_exist") Application $N개 모두 생성(push +$(dt "$t2" "$t_all_exist")초)"
		[ -z "$t_all_sync" ] && [ "$c_sync" -ge "$N" ] && t_all_sync=$(t) && echo "$(hms "$t_all_sync") $N개 모두 동기화(push +$(dt "$t2" "$t_all_sync")초)"
		if [ -z "$t_all_healthy" ] && [ "$c_healthy" -ge "$N" ]; then
			t_all_healthy=$(t)
			echo "$(hms "$t_all_healthy") $N개 모두 Healthy(push +$(dt "$t2" "$t_all_healthy")초)"
		fi
		# 동기화 작업 완료(Succeeded)와 Healthy는 순서가 바뀔 수 있다(Deployment가 먼저 Available) — 둘 다 볼 때까지 본다
		[ -n "$t_all_healthy" ] && [ -n "$t_all_sync" ] && break
		n=$((n + 1))
		if [ $((n % 5)) -eq 0 ]; then
			echo "$(utc) 생성 $c_exist · 동기화 $c_sync · Healthy $c_healthy / $N"
			[ "$c_exist" -lt "$N" ] && appset_refresh
		fi
		sleep 1
	done

	# 결과 · 실패
	j=$("${KC[@]}" -n argocd get applications -l lab/type=agent -o json)
	echo "$j" >"$REC/scale_apps.json"
	jq -r '.items[] | [.metadata.name, .status.sync.status, .status.health.status, (.status.operationState.phase // "-"), (.status.operationState.retryCount // 0), (.metadata.creationTimestamp), (.status.operationState.finishedAt // "-")] | @tsv' <<<"$j" >"$REC/scale_apps.tsv"
	local bad retries dj ready pods_json restarts pending dist first_create last_sync last_avail
	bad=$(jq -r '[.items[] | select(.status.health.status != "Healthy") | "\(.metadata.name)=\(.status.sync.status)/\(.status.health.status)"] | join(" ")' <<<"$j")
	retries=$(jq -r '[.items[] | (.status.operationState.retryCount // 0)] | add // 0' <<<"$j")
	first_create=$(jq -r '[.items[].metadata.creationTimestamp] | min' <<<"$j")
	last_sync=$(jq -r '[.items[].status.operationState.finishedAt // empty] | max' <<<"$j")
	dj=$("${KC[@]}" get deploy -A -l lab/type=agent -o json)
	ready=$(jq -r '[.items[] | (.status.readyReplicas // 0)] | add // 0' <<<"$dj")
	last_avail=$(jq -r '[.items[].status.conditions[]? | select(.type == "Available" and .status == "True") | .lastTransitionTime] | max' <<<"$dj")
	pods_json=$("${KC[@]}" get pods -A -l lab/type=agent -o json)
	restarts=$(jq -r '[.items[].status.containerStatuses[]?.restartCount] | add // 0' <<<"$pods_json")
	pending=$(jq -r '[.items[] | select(.status.phase != "Running")] | length' <<<"$pods_json")
	dist=$(jq -r '[.items[] | (.spec.nodeName // "-")] | group_by(.) | map("\(.[0])×\(length)") | join(",")' <<<"$pods_json")
	echo "서버 시각: 첫 Application 생성 $first_create · 마지막 동기화 완료 $last_sync · 마지막 Deployment Available $last_avail"
	echo "Ready 파드 $ready/$N · 재시작 합계 $restarts · Running 아닌 파드 $pending · 동기화 재시도 합계 $retries · 노드 분포 $dist"
	[ -n "$bad" ] && echo "Healthy 아닌 Application: $bad"
	{
		echo "# $(utc) 러너 자원(에이전트 $N개 기동 뒤)"
		free -m
		docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}'
	} >"$REC/scale_runner_resources.txt" 2>&1 || true

	res S_N "$N"
	res S_SHA "${sha:0:7}"
	res S_START_UTC "$(hms "$t0")"
	res S_TF_APPLY_S "$(dt "$t0" "$t1")"
	res S_TF_SUMMARY "$tfsum"
	res S_PUSH_S "$(dt "$t1" "$t2")"
	res S_PUSH_TO_ALL_APPS_S "$([ -n "$t_all_exist" ] && dt "$t2" "$t_all_exist" || echo 미달)"
	res S_PUSH_TO_ALL_SYNCED_S "$([ -n "$t_all_sync" ] && dt "$t2" "$t_all_sync" || echo 미달)"
	res S_PUSH_TO_ALL_HEALTHY_S "$([ -n "$t_all_healthy" ] && dt "$t2" "$t_all_healthy" || echo 미달)"
	local t_done=""   # 동기화 · Healthy가 모두 끝난 시각(둘 중 늦은 쪽)
	if [ -n "$t_all_healthy" ] && [ -n "$t_all_sync" ]; then
		t_done=$(awk -v a="$t_all_sync" -v b="$t_all_healthy" 'BEGIN { print (a > b) ? a : b }')
	fi
	res S_TOTAL_S "$([ -n "$t_done" ] && dt "$t0" "$t_done" || echo 미달)"
	res S_PUSH_TO_ALL_DONE_S "$([ -n "$t_done" ] && dt "$t2" "$t_done" || echo 미달)"
	res S_READY "$ready/$N"
	res S_NOT_HEALTHY "${bad:-없음}"
	res S_RETRIES "$retries"
	res S_RESTARTS "$restarts"
	res S_NOT_RUNNING "$pending"
	res S_NODES "$dist"
	res S_SRV_FIRST_APP_CREATED "$first_create"
	res S_SRV_LAST_SYNC_FINISHED "$last_sync"
	res S_SRV_LAST_AVAILABLE "$last_avail"
	note "규모 $N개" "terraform apply $(dt "$t0" "$t1")초($tfsum) · push→Application ${N}개 생성 $([ -n "$t_all_exist" ] && dt "$t2" "$t_all_exist" || echo 미달)초 · →모두 동기화 $([ -n "$t_all_sync" ] && dt "$t2" "$t_all_sync" || echo 미달)초 · →모두 Healthy $([ -n "$t_all_healthy" ] && dt "$t2" "$t_all_healthy" || echo 미달)초 · 합계(동기화 · Healthy 모두) $([ -n "$t_done" ] && dt "$t0" "$t_done" || echo 미달)초 · Ready $ready/$N · 재시작 $restarts · 동기화 재시도 $retries · 실패 ${bad:-없음}"
	local sadded
	sadded=$(sed -nE 's/.*Resources: ([0-9]+) added.*/\1/p' <<<"$tfsum")
	res S_TF_ADDED "${sadded:-?}"
	note "수작업 대비 규모" "Terraform이 만든 자원 ${sadded:-?}개 + Argo CD Application ${N}개(각 Deployment 1개) → 손으로 하면 kubectl 생성 명령 $((${sadded:-0} + N))개 · 자동화 경로는 git push 1번 + terraform apply 1번"

	# 측정 3(배치): GPU를 요청하지 않은 파드는 GPU 노드에 없어야 한다
	pods_table >"$REC/placement.tsv"
	local cpu_on_gpu gpu_on_gpu gpu_else gpu_none on_gpu_all
	cpu_on_gpu=$(awk -F'\t' -v g="$GPU_NODE" '$4 == 0 && $3 == g' "$REC/placement.tsv" | wc -l)
	gpu_on_gpu=$(awk -F'\t' -v g="$GPU_NODE" '$4 > 0 && $3 == g' "$REC/placement.tsv" | wc -l)
	gpu_else=$(awk -F'\t' -v g="$GPU_NODE" '$4 > 0 && $3 != g && $3 != "-"' "$REC/placement.tsv" | wc -l)
	gpu_none=$(awk -F'\t' '$4 > 0 && $3 == "-"' "$REC/placement.tsv" | wc -l)
	local cpu_total
	cpu_total=$(awk -F'\t' '$4 == 0' "$REC/placement.tsv" | wc -l)
	on_gpu_all=$("${KC[@]}" get pods -A --field-selector "spec.nodeName=$GPU_NODE" -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {end}')
	echo "배치(exp-* 파드): GPU 요청 없음 $cpu_total개 중 GPU 노드 $cpu_on_gpu개 · GPU 요청 파드 GPU 노드 $gpu_on_gpu개 · 다른 노드 $gpu_else개 · 미배치 $gpu_none개"
	echo "GPU 노드의 모든 파드: $on_gpu_all"
	res P_CPU_PODS "$cpu_total"
	res P_CPU_ON_GPU "$cpu_on_gpu"
	res P_GPU_ON_GPU "$gpu_on_gpu"
	res P_GPU_ELSEWHERE "$gpu_else"
	res P_GPU_UNSCHEDULED "$gpu_none"
	res P_GPU_NODE_PODS "$on_gpu_all"
	note "가드레일 배치" "GPU를 요청하지 않은 exp-* 파드 ${cpu_total}개 중 GPU 노드에 놓인 것 ${cpu_on_gpu}개 · GPU 요청 파드는 GPU 노드 ${gpu_on_gpu}개 · 다른 노드 ${gpu_else}개 · 미배치 ${gpu_none}개 · GPU 노드의 전체 파드 $on_gpu_all"

	if [ -z "$t_done" ] || [ "$cpu_on_gpu" != 0 ] || [ "$gpu_else" != 0 ]; then
		fail_note "규모 · 배치" "기대와 다름: Healthy $c_healthy/$N · GPU 노드의 CPU 파드 $cpu_on_gpu · 다른 노드의 GPU 파드 $gpu_else · Healthy 아님 ${bad:-없음}"
		exit 1
	fi
}
main 2>&1 | tee "$REC/p6_scale.log"
