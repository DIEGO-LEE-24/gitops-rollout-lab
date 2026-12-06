#!/usr/bin/env bash
# P6-4 측정 3(가드레일 앞 두 가지): 한 커밋에 실험 두 개를 더한다.
#  - gpu-overquota: 할당량 GPU 4에서 5개 요청 → ResourceQuota가 파드 생성을 거부(Job FailedCreate 이벤트) · 파드 0개
#  - gpu-notoleration: GPU 1개 요청 · toleration 없음 → 어느 노드에도 놓이지 않음(FailedScheduling) · nodeName 비어 있음
# 둘 다 Argo CD 동기화(Job 객체 생성)는 성공하고, 막는 것은 Kubernetes(할당량 · 스케줄러)다.
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · 가드레일(GPU 할당량 초과 · toleration 없음)"
	cp -r "$P6/scenarios/gpu-overquota" "$P6/scenarios/gpu-notoleration" "$WORK/experiments/"
	local sha tfsum ev1 ev2 npods node phase h1 h2 used t0 t1
	sha=$(git_commit "가드레일 시험: GPU 할당량 초과 · toleration 없음")
	tfsum=$(tf_apply guard)
	echo "$(utc) terraform: $tfsum"
	git_push
	t0=$(t)
	appset_refresh
	for a in exp-gpu-overquota exp-gpu-notoleration; do
		if ! wait_app_synced "$a" "$sha" 180; then
			fail_note "가드레일" "$a 동기화 실패: $(app_dump "$a" | head -c 3000)"
			exit 1
		fi
	done

	# (가) 할당량 초과
	if ! ev1=$(wait_event exp-gpu-overquota FailedCreate 90); then
		fail_note "가드레일 GPU 5개" "90초 안에 FailedCreate 이벤트가 없음: $(job_dump exp-gpu-overquota | tail -n 15)"
		exit 1
	fi
	t1=$(t)
	npods=$("${KC[@]}" -n exp-gpu-overquota get pods -o name | wc -l)
	used=$("${KC[@]}" -n exp-gpu-overquota get resourcequota experiment-quota -o jsonpath='{.status.used.requests\.nvidia\.com/gpu}/{.status.hard.requests\.nvidia\.com/gpu}')
	h1=$(app_field exp-gpu-overquota '{.status.sync.status}/{.status.health.status}')
	echo "$(utc) (가) $ev1"
	echo "  파드 수 $npods · 할당량 사용/한도 requests.nvidia.com/gpu $used · Argo $h1 · push 뒤 거부 이벤트 확인까지 $(dt "$t0" "$t1")초"
	"${KC[@]}" -n exp-gpu-overquota get events --sort-by=.lastTimestamp >"$REC/guard_overquota.events.txt" 2>&1 || true
	res G_OVERQUOTA_EVENT "$ev1"
	res G_OVERQUOTA_PODS "$npods"
	res G_OVERQUOTA_QUOTA_USED "$used"
	res G_OVERQUOTA_ARGO "$h1"
	note "가드레일 GPU 5개" "$ev1 · 파드 $npods개 · Argo $h1"

	# (나) toleration 없는 GPU Job
	if ! ev2=$(wait_event exp-gpu-notoleration FailedScheduling 90); then
		fail_note "가드레일 toleration" "90초 안에 FailedScheduling 이벤트가 없음: $(job_dump exp-gpu-notoleration | tail -n 15)"
		exit 1
	fi
	node=$("${KC[@]}" -n exp-gpu-notoleration get pods -l batch.kubernetes.io/job-name=train -o jsonpath='{.items[*].spec.nodeName}')
	phase=$("${KC[@]}" -n exp-gpu-notoleration get pods -l batch.kubernetes.io/job-name=train -o jsonpath='{.items[*].status.phase}')
	h2=$(app_field exp-gpu-notoleration '{.status.sync.status}/{.status.health.status}')
	echo "$(utc) (나) $ev2"
	echo "  파드 단계 $phase · nodeName '${node}' · Argo $h2"
	"${KC[@]}" -n exp-gpu-notoleration get events --sort-by=.lastTimestamp >"$REC/guard_notoleration.events.txt" 2>&1 || true
	res G_NOTOL_EVENT "$ev2"
	res G_NOTOL_PHASE "$phase"
	res G_NOTOL_NODE "${node:-없음}"
	res G_NOTOL_ARGO "$h2"
	note "가드레일 toleration 없음" "$ev2 · 파드 $phase · nodeName ${node:-없음} · Argo $h2"

	if [ "$npods" != 0 ] || [ -n "$node" ] || [ "$phase" != Pending ]; then
		fail_note "가드레일" "기대와 다름: 할당량 초과 실험 파드 $npods개(0 기대) · toleration 없는 파드 노드 '${node}'(빈 값 기대) · 단계 $phase(Pending 기대)"
		exit 1
	fi
}
main 2>&1 | tee "$REC/p6_guard_gpu.log"
