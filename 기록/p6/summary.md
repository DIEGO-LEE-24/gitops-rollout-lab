### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T16:41:29Z · 커밋 b9389bbaa1c9259255bc61cd04c583b97264301b · 실행 47674253811-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 53.0초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 1.0초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 2.0초 · 합계 12.1초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | 06972a8 | 0.6 | 0.7 | 0.7 | 0.7 | 13.3 | 15.3 | 14 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | 4045959 | 1.1 | 0.7 | 0.7 | 0.7 | 7.9 | 10.3 | 8 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 3.3초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.7초
- push → Application 모두 생성 11.6초 · 모두 동기화 12.7초 · 모두 Healthy 12.8초 · 합계(terraform 시작부터) 16.7초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-8jqj2" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-l5mw2: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-j9w6x kube-system/kindnet-7pxc7 kube-system/kube-proxy-wwz57 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.8초 · Application 삭제 0.7초 → terraform apply 7.8초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 차이 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 드리프트 시각 2026-12-06T16:41:24Z
