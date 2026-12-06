#!/usr/bin/env bash
# P6-7 Kueue로 GPU 경합 관리(같은 kind 클러스터 · 측정 1~4가 끝난 뒤).
# GPU는 가짜 확장 자원 nvidia.com/gpu 4개(GPU 노드 status에 써 넣은 값 · device plugin · 실제 GPU 없음).
# Job은 모두 같은 경로로 낸다: 실험 폴더 커밋 → terraform apply(네임스페이스 · 할당량 · LocalQueue) → push → ApplicationSet → Argo CD.
#  K1 경합: GPU 2개짜리 Job 6개(team-a 3 · team-b 3)를 한 번에 → Job별 대기(Workload 생성→Admitted) · 허용 순서 · 전체 소요 · GPU 사용 최대(4 중)
#  K2 빌리기 · 되찾기: team-b가 빈 동안 team-a가 Job 2개(GPU 4 = 명목 2 + 빌림 2) → team-b가 Job 1개를 내면 team-a 쪽 하나가 선점됨
#  K3 우선순위: 자리가 다 찬 상태에서 team-a에 urgent(1000) Job → team-a의 우선순위 0 워크로드가 선점됨
# 관찰 시각은 이 스크립트의 조회 루프(1회 약 0.5~1초)로 본 첫 시각, 서버 시각은 Workload 조건 · Job 상태의 타임스탬프(1초 단위).
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq curl sha256sum
KUEUE_VERSION=${KUEUE_VERSION:-v0.20.9}
KUEUE_SHA256=${KUEUE_MANIFEST_SHA256:-41d05d71972271fde7baf2d08d7e770925eb3dcf36eae2710eeb9c01b63a84b6}
KROWS="$REC/kueue_contention.tsv"

# Workload 요약(exp-kq-* 네임스페이스): 키(네임스페이스/Job) · Admitted · Finished · Evicted · ClusterQueue
KQ_JQ='def c($t): ([(.status.conditions // [])[] | select(.type == $t)][0] // {});
	.items[] | select(.metadata.namespace | startswith("exp-kq-"))
	| [(.metadata.namespace + "/" + ((.metadata.ownerReferences // [])[0].name // .metadata.name)),
	   (c("Admitted").status // "False"), (c("Finished").status // "False"), (c("Evicted").status // "False"),
	   (.status.admission.clusterQueue // .spec.queueName // "-")] | @tsv'
kq_snap() { "${KC[@]}" get workloads -A -o json 2>/dev/null | jq -r "$KQ_JQ" 2>/dev/null || true; }

# ClusterQueue별 GPU 사용(Kueue가 센 값): 「team-a=4(빌림 2) team-b=0(빌림 0) 합계=4」
cq_gpu() {
	"${KC[@]}" get clusterqueues -o json 2>/dev/null | jq -r '
		[.items[] | {n: .metadata.name,
			t: ([.status.flavorsUsage[]?.resources[]? | select(.name == "nvidia.com/gpu") | .total | tonumber] | add // 0),
			b: ([.status.flavorsUsage[]?.resources[]? | select(.name == "nvidia.com/gpu") | .borrowed | tonumber] | add // 0)}]
		| (map("\(.n)=\(.t)(빌림 \(.b))") | join(" ")) + " 합계=" + (map(.t) | add // 0 | tostring)' 2>/dev/null || true
}
# GPU 노드에서 Running인 파드들의 nvidia.com/gpu 합(노드 쪽에서 본 값)
node_gpu() {
	local v
	v=$("${KC[@]}" get pods -A --field-selector "spec.nodeName=$GPU_NODE,status.phase=Running" -o json 2>/dev/null |
		jq '[.items[].spec.containers[].resources.limits["nvidia.com/gpu"] // empty | tonumber] | add // 0' 2>/dev/null || true)
	echo "${v:-0}"
}

declare -A CUR ADM FIN UNADM ADMN
ORDER=()
PEAK_CQ=0
PEAK_NODE=0
PEAK_CQ_STR=""

# 한 번 관찰: 새 Admitted · Admitted 해제(선점) · Finished를 기록하고 GPU 사용 최대값을 갱신한다.
kq_poll() {
	local now k adm fin ev q s g n
	now=$(t)
	while IFS=$'\t' read -r k adm fin ev q; do
		[ -z "$k" ] && continue
		if [ "$adm" = True ] && [ "${CUR[$k]:-}" != True ]; then
			[ -z "${ADM[$k]:-}" ] && ADM[$k]=$now
			ADMN[$k]=$((${ADMN[$k]:-0} + 1))
			ORDER+=("$k")
			echo "$(hms "$now") Admitted $k ($q · ${ADMN[$k]}번째)"
		fi
		if [ "$adm" != True ] && [ "${CUR[$k]:-}" = True ] && [ "$fin" != True ]; then
			UNADM[$k]=$now
			echo "$(hms "$now") Admitted 해제 $k ($q · Evicted=$ev)"
		fi
		if [ "$fin" = True ] && [ -z "${FIN[$k]:-}" ]; then
			FIN[$k]=$now
			echo "$(hms "$now") Finished $k"
		fi
		CUR[$k]=$adm
	done < <(kq_snap)
	s=$(cq_gpu)
	g=$(sed -nE 's/.*합계=([0-9]+).*/\1/p' <<<"$s")
	if [ -n "$g" ] && [ "$g" -gt "$PEAK_CQ" ]; then PEAK_CQ=$g; PEAK_CQ_STR="$s"; fi
	n=$(node_gpu)
	if [ "$n" -gt "$PEAK_NODE" ] 2>/dev/null; then PEAK_NODE=$n; fi
}

# kq_add 이름표 커밋메시지 실험… — 실험 폴더 추가 → 커밋 → terraform apply → push → Application 동기화
kq_add() {
	local tag=$1 msg=$2 e
	shift 2
	for e in "$@"; do cp -r "$P6/scenarios/$e" "$WORK/experiments/"; done
	KQ_SHA=$(git_commit "$msg")
	KQ_T_TF0=$(t)
	KQ_TFSUM=$(tf_apply "kq_$tag")
	KQ_T_TF1=$(t)
	git_push
	KQ_T_PUSH=$(t)
	appset_refresh
	echo "$(hms "$KQ_T_TF0") $msg · terraform apply $(dt "$KQ_T_TF0" "$KQ_T_TF1")초($KQ_TFSUM) · push → ${KQ_SHA:0:7} $(hms "$KQ_T_PUSH")"
	for e in "$@"; do
		if ! wait_app_synced "exp-$e" "$KQ_SHA" 120; then
			fail_note "Kueue $tag" "exp-$e 동기화 실패: $(app_dump "exp-$e" | head -c 2500)"
			exit 1
		fi
	done
}

wl_json() { "${KC[@]}" -n "$1" get workloads -o json | jq --arg j "$2" '[.items[] | select((.metadata.ownerReferences // [])[0].name == $j)][0]'; }
cond_of() { jq -r --arg t "$2" '[(.status.conditions // [])[] | select(.type == $t)][0] // {} | "\(.status // "-")|\(.reason // "-")|\(.lastTransitionTime // "-")|\(.message // "-")"' <<<"$1"; }
gt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a > b) }'; }

kueue_install() {
	local f="${RUNNER_TEMP:-/tmp}/kueue-$KUEUE_VERSION-manifests.yaml" i ok=""
	curl -fsSLo "$f" "https://github.com/kubernetes-sigs/kueue/releases/download/$KUEUE_VERSION/manifests.yaml"
	echo "$KUEUE_SHA256  $f" | sha256sum -c -
	"${KC[@]}" apply --server-side -f "$f" >/dev/null
	"${KC[@]}" -n kueue-system rollout status deploy/kueue-controller-manager --timeout=300s
	"${KC[@]}" wait --for=condition=Available apiservice/v1beta2.visibility.kueue.x-k8s.io --timeout=180s || true
	for i in $(seq 1 60); do
		if "${KC[@]}" apply -f "$P6/kueue/queues.yaml" 2>"$REC/kueue_apply.err"; then ok=1; break; fi
		sleep 2
	done
	if [ -z "$ok" ]; then
		fail_note "Kueue 설치" "queues.yaml 적용 실패: $(tail -c 1500 "$REC/kueue_apply.err")"
		exit 1
	fi
	"${KC[@]}" wait --for=condition=Active clusterqueue/team-a clusterqueue/team-b --timeout=120s
	"${KC[@]}" get resourceflavors,clusterqueues,workloadpriorityclasses -o wide
	"${KC[@]}" -n kueue-system get pods -o wide
}

phase_contention() {
	local jobs=(exp-kq-team-a/a1 exp-kq-team-a/a2 exp-kq-team-a/a3 exp-kq-team-b/b1 exp-kq-team-b/b2 exp-kq-team-b/b3)
	local end nfin k ns job wj jj pj created adm fin start comp cq node first_c="" last_c="" order="" seen=" " last_obs=0 nsel tol
	PEAK_CQ=0; PEAK_NODE=0; PEAK_CQ_STR=""
	kq_add contention "Kueue 경합: GPU 2개짜리 Job 6개(team-a 3 · team-b 3)" kq-team-a kq-team-b
	end=$(($(date +%s) + 300))
	while [ "$(date +%s)" -lt "$end" ]; do
		kq_poll
		nfin=0
		for k in "${jobs[@]}"; do [ -n "${FIN[$k]:-}" ] && nfin=$((nfin + 1)); done
		[ "$nfin" -ge 6 ] && break
		sleep 0.3
	done
	if [ "$nfin" -lt 6 ]; then
		fail_note "Kueue 경합" "300초 안에 6개가 끝나지 않음(끝난 것 $nfin): $(kq_snap | tr '\n' ' ')"
		exit 1
	fi
	"${KC[@]}" get workloads -A -o json | jq '[.items[] | select(.metadata.namespace | startswith("exp-kq-team-"))]' >"$REC/kueue_contention.workloads.json"
	printf '허용 회차(관찰)\tJob\tClusterQueue\tWorkload 생성(서버)\tAdmitted(서버)\t대기(서버 · 초)\tpush→Admitted(관찰 · 초)\tJob 시작(서버)\tJob 완료(서버)\t실행(서버 · 초)\t노드\n' >"$KROWS"
	local i=0 prev_adm=""
	for k in "${ORDER[@]}"; do
		case "$seen" in *" $k "*) continue ;; esac
		case "$k" in exp-kq-team-*) ;; *) continue ;; esac
		seen="$seen$k "
		ns=${k%/*}
		job=${k#*/}
		wj=$(wl_json "$ns" "$job")
		jj=$("${KC[@]}" -n "$ns" get job "$job" -o json)
		created=$(jq -r '.metadata.creationTimestamp' <<<"$wj")
		adm=$(cond_of "$wj" Admitted | cut -d'|' -f3)
		cq=$(jq -r '.status.admission.clusterQueue // "-"' <<<"$wj")
		start=$(jq -r '.status.startTime' <<<"$jj")
		comp=$(jq -r '.status.completionTime' <<<"$jj")
		pj=$("${KC[@]}" -n "$ns" get pods -l "batch.kubernetes.io/job-name=$job" -o json)
		node=$(jq -r '[.items[] | select(.status.phase == "Succeeded") | .spec.nodeName] | join(",")' <<<"$pj")
		[ -z "$first_c" ] || [[ "$created" < "$first_c" ]] && first_c=$created
		[ -z "$last_c" ] || [[ "$comp" > "$last_c" ]] && last_c=$comp
		gt "${FIN[$k]}" "$last_obs" && last_obs=${FIN[$k]}
		# 같은 관찰 회차에 함께 보인 Job은 순서를 가르지 못하므로 회차로 묶는다(「a3+b2 → …」)
		if [ "${ADM[$k]}" != "$prev_adm" ]; then
			i=$((i + 1))
			prev_adm=${ADM[$k]}
			order="$order${order:+ → }$job"
		else
			order="$order+$job"
		fi
		printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$i" "$job" "$cq" "$created" "$adm" "$(iso_dt "$created" "$adm")" \
			"$(dt "$KQ_T_PUSH" "${ADM[$k]}")" "$start" "$comp" "$(iso_dt "$start" "$comp")" "$node" >>"$KROWS"
	done
	# Kueue가 붙인 nodeSelector · toleration(매니페스트에는 없음)을 한 파드에서 확인
	pj=$("${KC[@]}" -n exp-kq-team-a get pods -l batch.kubernetes.io/job-name=a1 -o json)
	nsel=$(jq -c '[.items[] | select(.status.phase == "Succeeded")][0].spec.nodeSelector' <<<"$pj")
	tol=$(jq -c '[.items[] | select(.status.phase == "Succeeded")][0].spec.tolerations | map(select(.key == "nvidia.com/gpu"))' <<<"$pj")
	column -t -s $'\t' "$KROWS" || cat "$KROWS"
	local waits nodes_bad
	waits=$(awk -F'\t' 'NR > 1 { printf "%s%s=%ss", (NR > 2 ? " · " : ""), $2, $6 }' "$KROWS")
	nodes_bad=$(awk -F'\t' -v g="$GPU_NODE" 'NR > 1 && $11 != g' "$KROWS" | wc -l)
	echo "전체 소요(서버: 첫 Job 생성 $first_c → 마지막 완료 $last_c) $(iso_dt "$first_c" "$last_c")초 · push→마지막 Finished(관찰) $(dt "$KQ_T_PUSH" "$last_obs")초"
	echo "GPU 사용 최대: Kueue ClusterQueue 합계 $PEAK_CQ/4 ($PEAK_CQ_STR) · GPU 노드 Running 파드 합계 $PEAK_NODE/4"
	echo "Kueue가 붙인 nodeSelector $nsel · toleration $tol"
	res K1_ORDER "$order"
	res K1_WAITS_SRV "$waits"
	res K1_MAKESPAN_SRV_S "$(iso_dt "$first_c" "$last_c")"
	res K1_MAKESPAN_OBS_S "$(dt "$KQ_T_PUSH" "$last_obs")"
	res K1_PEAK_CQ "$PEAK_CQ/4"
	res K1_PEAK_CQ_DETAIL "$PEAK_CQ_STR"
	res K1_PEAK_NODE "$PEAK_NODE/4"
	res K1_TF_SUMMARY "$KQ_TFSUM"
	res K1_INJECTED "nodeSelector $nsel · toleration $tol"
	res K1_NOT_ON_GPU_NODE "$nodes_bad"
	note "Kueue 경합" "GPU 2개짜리 Job 6개 한 번에 · 허용 회차 $order · 대기(서버 Workload 생성→Admitted) $waits · 전체 소요 $(iso_dt "$first_c" "$last_c")초(서버) · GPU 사용 최대 Kueue $PEAK_CQ/4 · 노드 $PEAK_NODE/4"
	if [ "$PEAK_CQ" -gt 4 ] || [ "$PEAK_NODE" -gt 4 ] || [ "$nodes_bad" != 0 ]; then
		fail_note "Kueue 경합" "기대와 다름: GPU 최대 Kueue $PEAK_CQ · 노드 $PEAK_NODE(4 이하 기대) · GPU 노드 밖 $nodes_bad"
		exit 1
	fi
}

phase_borrow_reclaim() {
	local end k victim="" usage1 usage2 wj vj pre ev radm rcreated t_push2
	kq_add borrow "Kueue 빌리기: team-b가 빈 동안 team-a 긴 Job 2개" kq-borrow
	end=$(($(date +%s) + 120))
	while [ "$(date +%s)" -lt "$end" ]; do
		kq_poll
		[ -n "${ADM[exp-kq-borrow/long-1]:-}" ] && [ -n "${ADM[exp-kq-borrow/long-2]:-}" ] && break
		sleep 0.3
	done
	if [ -z "${ADM[exp-kq-borrow/long-1]:-}" ] || [ -z "${ADM[exp-kq-borrow/long-2]:-}" ]; then
		fail_note "Kueue 빌리기" "team-a 긴 Job 2개가 120초 안에 둘 다 Admitted되지 않음: $(cq_gpu) · $(kq_snap | tr '\n' ' ')"
		exit 1
	fi
	sleep 1
	usage1=$(cq_gpu)
	echo "$(utc) 빌리기 상태: $usage1"
	res K2_BORROW_USAGE "$usage1"
	res K2_BORROW_ADMIT_OBS "long-1 push+$(dt "$KQ_T_PUSH" "${ADM[exp-kq-borrow/long-1]}")초 · long-2 push+$(dt "$KQ_T_PUSH" "${ADM[exp-kq-borrow/long-2]}")초"
	note "Kueue 빌리기" "team-b가 빈 동안 team-a 긴 Job 2개 모두 Admitted(long-1 push+$(dt "$KQ_T_PUSH" "${ADM[exp-kq-borrow/long-1]}")초 · long-2 push+$(dt "$KQ_T_PUSH" "${ADM[exp-kq-borrow/long-2]}")초) · $usage1"
	case "$usage1" in *"team-a=4(빌림 2)"*) ;; *) fail_note "Kueue 빌리기" "team-a=4(빌림 2)가 아님: $usage1"; exit 1 ;; esac

	kq_add reclaim "Kueue 되찾기: team-b Job 1개" kq-reclaim
	t_push2=$KQ_T_PUSH
	end=$(($(date +%s) + 180))
	while [ "$(date +%s)" -lt "$end" ]; do
		kq_poll
		for k in exp-kq-borrow/long-1 exp-kq-borrow/long-2; do
			if [ -z "$victim" ] && [ -n "${UNADM[$k]:-}" ] && gt "${UNADM[$k]}" "$t_push2"; then victim=$k; fi
		done
		[ -n "$victim" ] && [ -n "${ADM[exp-kq-reclaim/reclaim]:-}" ] && break
		sleep 0.3
	done
	if [ -z "$victim" ] || [ -z "${ADM[exp-kq-reclaim/reclaim]:-}" ]; then
		fail_note "Kueue 되찾기" "180초 안에 선점 · 허용이 관찰되지 않음(선점 ${victim:-없음}): $(cq_gpu) · $(kq_snap | tr '\n' ' ')"
		exit 1
	fi
	sleep 1
	usage2=$(cq_gpu)
	vj=$(wl_json exp-kq-borrow "${victim#*/}")
	wj=$(wl_json exp-kq-reclaim reclaim)
	echo "$vj" >"$REC/kueue_reclaim.victim.json"
	echo "$wj" >"$REC/kueue_reclaim.reclaim.json"
	pre=$(cond_of "$vj" Preempted)
	ev=$(cond_of "$vj" Evicted)
	rcreated=$(jq -r '.metadata.creationTimestamp' <<<"$wj")
	radm=$(cond_of "$wj" Admitted | cut -d'|' -f3)
	echo "$(utc) 되찾기: 선점된 Workload $(jq -r '.metadata.name' <<<"$vj")(${victim}) · Preempted $pre · Evicted $ev"
	echo "  reclaim Workload 생성 $rcreated → Admitted $radm(서버 $(iso_dt "$rcreated" "$radm")초) · 관찰: push → $victim 해제 +$(dt "$t_push2" "${UNADM[$victim]}")초 → reclaim Admitted +$(dt "$t_push2" "${ADM[exp-kq-reclaim/reclaim]}")초 · $usage2"
	res K2_RECLAIM_VICTIM "${victim} ($(jq -r '.metadata.name' <<<"$vj"))"
	res K2_RECLAIM_PREEMPTED "$pre"
	res K2_RECLAIM_EVICTED "$ev"
	res K2_RECLAIM_SRV "reclaim 생성 $rcreated → Admitted $radm ($(iso_dt "$rcreated" "$radm")초)"
	res K2_RECLAIM_OBS "push→선점된 쪽 Admitted 해제 +$(dt "$t_push2" "${UNADM[$victim]}")초 · push→reclaim Admitted +$(dt "$t_push2" "${ADM[exp-kq-reclaim/reclaim]}")초"
	res K2_RECLAIM_USAGE "$usage2"
	note "Kueue 되찾기" "team-b Job 제출 → team-a의 $victim 선점(Preempted ${pre%%|*}|$(cut -d'|' -f2-3 <<<"$pre")) → reclaim Admitted(서버 대기 $(iso_dt "$rcreated" "$radm")초) · $usage2"
}

phase_priority() {
	local end k running="" victim="" usage wj vj pre ucreated uadm t_push3 readm=""
	for k in exp-kq-borrow/long-1 exp-kq-borrow/long-2; do [ "${CUR[$k]:-}" = True ] && running=$k; done
	echo "$(utc) 우선순위 시험 전: team-a에서 돌고 있는 것 ${running:-없음} · $(cq_gpu)"
	kq_add urgent "Kueue 우선순위: team-a urgent(1000) Job" kq-urgent
	t_push3=$KQ_T_PUSH
	end=$(($(date +%s) + 180))
	while [ "$(date +%s)" -lt "$end" ]; do
		kq_poll
		for k in exp-kq-borrow/long-1 exp-kq-borrow/long-2 exp-kq-reclaim/reclaim; do
			if [ -z "$victim" ] && [ -n "${UNADM[$k]:-}" ] && gt "${UNADM[$k]}" "$t_push3"; then victim=$k; fi
		done
		[ -n "$victim" ] && [ -n "${ADM[exp-kq-urgent/urgent]:-}" ] && break
		sleep 0.3
	done
	if [ -z "$victim" ] || [ -z "${ADM[exp-kq-urgent/urgent]:-}" ]; then
		fail_note "Kueue 우선순위" "180초 안에 선점 · 허용이 관찰되지 않음(선점 ${victim:-없음}): $(cq_gpu) · $(kq_snap | tr '\n' ' ')"
		exit 1
	fi
	sleep 1
	usage=$(cq_gpu)
	vj=$(wl_json "${victim%/*}" "${victim#*/}")
	wj=$(wl_json exp-kq-urgent urgent)
	echo "$vj" >"$REC/kueue_priority.victim.json"
	echo "$wj" >"$REC/kueue_priority.urgent.json"
	pre=$(cond_of "$vj" Preempted)
	ucreated=$(jq -r '.metadata.creationTimestamp' <<<"$wj")
	uadm=$(cond_of "$wj" Admitted | cut -d'|' -f3)
	echo "$(utc) 우선순위: 선점된 Workload $(jq -r '.metadata.name' <<<"$vj")($victim · 우선순위 $(jq -r '.spec.priority // 0' <<<"$vj")) · Preempted $pre"
	echo "  urgent Workload(우선순위 $(jq -r '.spec.priority // 0' <<<"$wj")) 생성 $ucreated → Admitted $uadm(서버 $(iso_dt "$ucreated" "$uadm")초) · 관찰: push → $victim 해제 +$(dt "$t_push3" "${UNADM[$victim]}")초 → urgent Admitted +$(dt "$t_push3" "${ADM[exp-kq-urgent/urgent]}")초 · $usage"
	res K3_VICTIM "$victim ($(jq -r '.metadata.name' <<<"$vj") · 우선순위 $(jq -r '.spec.priority // 0' <<<"$vj"))"
	res K3_PREEMPTED "$pre"
	res K3_SRV "urgent(우선순위 $(jq -r '.spec.priority // 0' <<<"$wj")) 생성 $ucreated → Admitted $uadm ($(iso_dt "$ucreated" "$uadm")초)"
	res K3_OBS "push→선점된 쪽 Admitted 해제 +$(dt "$t_push3" "${UNADM[$victim]}")초 · push→urgent Admitted +$(dt "$t_push3" "${ADM[exp-kq-urgent/urgent]}")초"
	res K3_USAGE "$usage"
	note "Kueue 우선순위 선점" "자리가 다 찬 상태에서 urgent(1000) 제출 → $victim 선점(Preempted ${pre%%|*}|$(cut -d'|' -f2-3 <<<"$pre")) → urgent Admitted(서버 대기 $(iso_dt "$ucreated" "$uadm")초) · $usage"

	# urgent가 끝나면 밀려난 우선순위 0 Job 하나가 다시 들어오는지(참고 · 실패로 치지 않음)
	local n1=${ADMN[exp-kq-borrow/long-1]:-0} n2=${ADMN[exp-kq-borrow/long-2]:-0}
	end=$(($(date +%s) + 90))
	while [ "$(date +%s)" -lt "$end" ]; do
		kq_poll
		if [ -n "${FIN[exp-kq-urgent/urgent]:-}" ]; then
			if [ "${ADMN[exp-kq-borrow/long-1]:-0}" -gt "$n1" ]; then readm="exp-kq-borrow/long-1(push+$(dt "$t_push3" "$(t)")초 관찰)"; fi
			if [ "${ADMN[exp-kq-borrow/long-2]:-0}" -gt "$n2" ]; then readm="exp-kq-borrow/long-2(push+$(dt "$t_push3" "$(t)")초 관찰)"; fi
			[ -n "$readm" ] && break
		fi
		sleep 0.5
	done
	res K3_URGENT_FINISHED_OBS "$([ -n "${FIN[exp-kq-urgent/urgent]:-}" ] && echo "push+$(dt "$t_push3" "${FIN[exp-kq-urgent/urgent]}")초" || echo 관찰 안 됨)"
	res K3_READMITTED "${readm:-90초 안에 관찰 안 됨}"
	sleep 2
	res K3_FINAL_USAGE "$(cq_gpu)"
	echo "$(utc) urgent 완료 뒤 다시 들어온 것: ${readm:-90초 안에 관찰 안 됨} · 2초 뒤 ClusterQueue $(cq_gpu)"
}

main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · Kueue $KUEUE_VERSION · GPU 경합(가짜 확장 자원 nvidia.com/gpu 4)"
	local t0
	t0=$(t)
	kueue_install
	res K_VERSION "$KUEUE_VERSION"
	res K_MANIFEST_SHA256 "$KUEUE_SHA256"
	note "Kueue 설치" "Kueue $KUEUE_VERSION(릴리스 manifests.yaml · SHA-256 확인) $(dt "$t0" "$(t)")초 · ResourceFlavor fake-gpu · ClusterQueue team-a/team-b(cohort gpu-pool · GPU 명목 2씩) · WorkloadPriorityClass urgent(1000)"
	phase_contention
	phase_borrow_reclaim
	phase_priority
	"${KC[@]}" get workloads -A -o wide | grep -E '^(NAMESPACE|exp-kq-)' | tee "$REC/kueue_workloads_final.txt"
	"${KC[@]}" get clusterqueues -o yaml >"$REC/kueue_clusterqueues_final.yaml"
}
main 2>&1 | tee "$REC/p6_kueue.log"
