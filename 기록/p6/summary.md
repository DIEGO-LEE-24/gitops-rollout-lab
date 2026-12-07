### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-07T07:34:47Z · 커밋 63c80ea572b4f24226034618baa8ec336d8b8bb5 · 실행 47771942643-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 51.3초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 0.9초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 1.4초 · 합계 11.1초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | 40ff239 | 0.9 | 0.6 | 0.6 | 0.7 | 12.9 | 15.1 | 13 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | 8ee993c | 1.0 | 0.6 | 0.6 | 0.7 | 7.6 | 9.9 | 7 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 2.9초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.6초
- push → Application 모두 생성 11.4초 · 모두 동기화 12.5초 · 모두 Healthy 12.5초 · 둘 다 12.5초 · 합계(terraform 시작부터) 16.0초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-thbnj" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-4hhzx: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-ccxcc kube-system/kindnet-fmshf kube-system/kube-proxy-5d89q 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.7초 · Application 삭제 0.7초 → terraform apply 7.6초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 감지된 외부 변경 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 적용 예정 ~ "requests.nvidia.com/gpu" = "2" -> "0" · 드리프트 시각 2026-12-07T07:30:33Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 회차(관찰) | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a1 | team-a | 2026-12-07T07:33:26Z | 2026-12-07T07:33:26Z | 0 | 1.0 | 2026-12-07T07:33:26Z | 2026-12-07T07:33:39Z | 13 | p6-launch-worker2 |
| 1 | b2 | team-b | 2026-12-07T07:33:26Z | 2026-12-07T07:33:26Z | 0 | 1.0 | 2026-12-07T07:33:26Z | 2026-12-07T07:33:39Z | 13 | p6-launch-worker2 |
| 2 | a2 | team-a | 2026-12-07T07:33:26Z | 2026-12-07T07:33:40Z | 14 | 15.1 | 2026-12-07T07:33:40Z | 2026-12-07T07:33:53Z | 13 | p6-launch-worker2 |
| 2 | b3 | team-b | 2026-12-07T07:33:26Z | 2026-12-07T07:33:40Z | 14 | 15.1 | 2026-12-07T07:33:40Z | 2026-12-07T07:33:53Z | 13 | p6-launch-worker2 |
| 3 | a3 | team-a | 2026-12-07T07:33:26Z | 2026-12-07T07:33:54Z | 28 | 29.1 | 2026-12-07T07:33:54Z | 2026-12-07T07:34:07Z | 13 | p6-launch-worker2 |
| 3 | b1 | team-b | 2026-12-07T07:33:26Z | 2026-12-07T07:33:54Z | 28 | 29.1 | 2026-12-07T07:33:54Z | 2026-12-07T07:34:07Z | 13 | p6-launch-worker2 |
- 경합: 허용 회차(관찰 · 같은 회차는 +) a1+b2 → a2+b3 → a3+b1 · 전체 소요 41초(서버) · push→마지막 완료 42.3초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+1.3초 · long-2 push+1.3초
- 되찾기: 선점 exp-kq-borrow/long-1 (job-long-1-f0cb9) · Preempted True|InCohortReclamation|2026-12-07T07:34:18Z|Preempted to accommodate a workload (UID: 47f56e2c-805c-4955-912c-890170b2ac07, JobUID: 391c224a-11da-4864-8078-69aca98f96b2) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-07T07:34:18Z → Admitted 2026-12-07T07:34:19Z (1초) · push→선점된 쪽 Admitted 해제 +1.6초 · push→reclaim Admitted +1.6초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-2 (job-long-2-885a0 · 우선순위 0) · Preempted True|InClusterQueue|2026-12-07T07:34:24Z|Preempted to accommodate a workload (UID: 1046e1cb-e575-4d00-9df4-70443384e0e1, JobUID: 787760aa-5c59-4d65-9394-25d03074f2ed) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-07T07:34:24Z → Admitted 2026-12-07T07:34:26Z (2초) · push→선점된 쪽 Admitted 해제 +1.7초 · push→urgent Admitted +1.7초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+19.6초 · 다시 들어온 것 exp-kq-borrow/long-1(push+21.0초 관찰) · 그 2초 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4

#### 측정 6 수동 절차(kubectl 8개) 대비 GitOps · 각 5회 번갈아
| 경로 | 회차 | 네임스페이스 | 자원 제출 단계 | 시작→Job 생성(초 · 서버) | 시작→컨테이너 시작(초 · 서버) | 시작→Job 완료(초 · 관찰) |
|---|---|---|---|---|---|---|
| 수동 | 1 | exp-man-1 | 7(kubectl) | 0 | 0 | 13.3 |
| GitOps | 1 | exp-gpu-ft-1 | 3(commit · terraform apply · push) | 2 | 2 | 16.0 |
| 수동 | 2 | exp-man-2 | 7(kubectl) | -0 | -0 | 13.8 |
| GitOps | 2 | exp-gpu-ft-2 | 3(commit · terraform apply · push) | 2 | 3 | 16.1 |
| 수동 | 3 | exp-man-3 | 7(kubectl) | -0 | -0 | 13.9 |
| GitOps | 3 | exp-gpu-ft-3 | 3(commit · terraform apply · push) | 3 | 3 | 15.7 |
| 수동 | 4 | exp-man-4 | 7(kubectl) | 0 | 0 | 13.3 |
| GitOps | 4 | exp-gpu-ft-4 | 3(commit · terraform apply · push) | 3 | 3 | 15.6 |
| 수동 | 5 | exp-man-5 | 7(kubectl) | -0 | -0 | 12.7 |
| GitOps | 5 | exp-gpu-ft-5 | 3(commit · terraform apply · push) | 2 | 2 | 16.2 |
- 중앙값(범위): 시작→Job 완료(관찰) 수동 13.3(12.7~13.9 · 5회) · GitOps 16.0(15.6~16.2 · 5회) · 시작→컨테이너 시작(서버) 수동 -0(-0~0 · 5회) · GitOps 3(2~3 · 5회) · 시작→Job 생성(서버) 수동 -0(-0~0 · 5회) · GitOps 2(2~3 · 5회)
