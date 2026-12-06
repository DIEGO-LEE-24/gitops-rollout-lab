#!/usr/bin/env bash
# P6-1: kind 클러스터(control-plane 1 + worker 2) → worker2를 「GPU 노드」로 꾸밈 → 이미지 미리 받기 → 클러스터 안 git 서버.
# GPU 노드: 라벨 nvidia.com/gpu.present=true · taint nvidia.com/gpu=present:NoSchedule
#           + 노드 status에 가짜 확장 자원 nvidia.com/gpu: 4(capacity · allocatable). device plugin · 실제 GPU 없음.
#           스케줄러와 ResourceQuota는 이 숫자로 진짜 계산하지만, 컨테이너 안에 장치는 없다.
source "$(dirname "$0")/p6_lib.sh"
need kind kubectl docker git jq
main() {
	echo "시각 $(utc) · $(kind version) · $(kubectl version --client 2>/dev/null | head -1)"
	local t0 t1
	t0=$(t)
	kind create cluster --config "$P6/cluster/kind-config.yaml" --wait 180s
	"${KC[@]}" wait --for=condition=Ready nodes --all --timeout=180s
	t1=$(t)
	res CLUSTER_CREATE_S "$(dt "$t0" "$t1")"

	# 「GPU 노드」 꾸미기
	"${KC[@]}" label node "$GPU_NODE" nvidia.com/gpu.present=true lab/gpu=fake --overwrite
	"${KC[@]}" taint node "$GPU_NODE" nvidia.com/gpu=present:NoSchedule --overwrite
	"${KC[@]}" patch node "$GPU_NODE" --subresource=status --type=json \
		-p '[{"op":"add","path":"/status/capacity/nvidia.com~1gpu","value":"4"},{"op":"add","path":"/status/allocatable/nvidia.com~1gpu","value":"4"}]'
	local a="" i
	for i in $(seq 1 30); do
		a=$("${KC[@]}" get node "$GPU_NODE" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')
		[ "$a" = 4 ] && break
		sleep 1
	done
	# kubelet이 노드 상태를 다시 써도(10초 주기) 값이 남는지 한 번 더 본다.
	sleep 15
	a=$("${KC[@]}" get node "$GPU_NODE" -o jsonpath='{.status.capacity.nvidia\.com/gpu}/{.status.allocatable.nvidia\.com/gpu}')
	echo "$(utc) $GPU_NODE nvidia.com/gpu capacity/allocatable = $a (15초 뒤 다시 읽음)"
	if [ "$a" != "4/4" ]; then
		fail_note "GPU 노드" "가짜 확장 자원이 유지되지 않음: $a"
		exit 1
	fi
	"${KC[@]}" get nodes -o custom-columns='NODE:.metadata.name,GPU_CAP:.status.capacity.nvidia\.com/gpu,GPU_ALLOC:.status.allocatable.nvidia\.com/gpu,CPU:.status.allocatable.cpu,MEM:.status.allocatable.memory,TAINTS:.spec.taints[*].key' | tee "$REC/nodes.txt"
	"${KC[@]}" get nodes --show-labels >>"$REC/nodes.txt"
	res GPU_NODE "$GPU_NODE"
	res GPU_NODE_GPU "$a"
	note "GPU 노드" "$GPU_NODE · 라벨 nvidia.com/gpu.present=true · taint nvidia.com/gpu=present:NoSchedule · nvidia.com/gpu capacity/allocatable $a(노드 status에 써 넣은 가짜 확장 자원 · device plugin 없음)"

	# 워크로드 이미지를 두 worker에 미리 받아 둔다(착수 시간 측정에 이미지 내려받기가 섞이지 않게).
	for n in "$CPU_NODE" "$GPU_NODE"; do
		docker exec "$n" crictl pull "docker.io/library/$IMG" | tail -1
	done

	# 클러스터 안 git 서버(B와 같은 매니페스트) + 빈 저장소 experiments.git
	"${KC[@]}" apply -f "$LAB/gitops/cluster/gitsrv.yaml"
	"${KC[@]}" -n gitsrv rollout status deploy/gitsrv --timeout=180s
	"${KC[@]}" -n gitsrv exec deploy/gitsrv -- sh -c \
		"test -d /srv/git/$REPO || { git init -q --bare -b main /srv/git/$REPO && git -C /srv/git/$REPO config daemon.receivepack true; }"
	"${KC[@]}" get pods -A -o wide
	echo "$(utc) 클러스터 준비 끝(생성 $(dt "$t0" "$t1")초)"
}
main 2>&1 | tee "$REC/p6_cluster.log"
