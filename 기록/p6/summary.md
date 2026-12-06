### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T17:01:53Z · 커밋 bc0d25f4c771f7aa6acc9d8de769eb2155cea0d5 · 실행 47676109755-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 43.8초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 1.1초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 2.1초 · 합계 11.9초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | ac78e68 | 1.2 | 0.7 | 0.7 | 0.8 | 13.1 | 15.7 | 13 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | c22eeaa | 1.2 | 0.7 | 0.8 | 0.9 | 8.1 | 10.9 | 8 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 4.0초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.7초
- push → Application 모두 생성 11.5초 · 모두 동기화 13.9초 · 모두 Healthy 13.9초 · 둘 다 13.9초 · 합계(terraform 시작부터) 18.7초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-9zqnh" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-2d9xd: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-qntzg kube-system/kindnet-p5j98 kube-system/kube-proxy-mwwrm 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.8초 · Application 삭제 0.8초 → terraform apply 8.4초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 차이 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 드리프트 시각 2026-12-06T16:59:55Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 회차(관찰) | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a2 | team-a | 2026-12-06T17:00:26Z | 2026-12-06T17:00:26Z | 0 | 1.7 | 2026-12-06T17:00:26Z | 2026-12-06T17:00:39Z | 13 | p6-launch-worker2 |
| 1 | b1 | team-b | 2026-12-06T17:00:26Z | 2026-12-06T17:00:26Z | 0 | 1.7 | 2026-12-06T17:00:26Z | 2026-12-06T17:00:39Z | 13 | p6-launch-worker2 |
| 2 | a1 | team-a | 2026-12-06T17:00:26Z | 2026-12-06T17:00:40Z | 14 | 15.0 | 2026-12-06T17:00:40Z | 2026-12-06T17:00:53Z | 13 | p6-launch-worker2 |
| 2 | b3 | team-b | 2026-12-06T17:00:26Z | 2026-12-06T17:00:40Z | 14 | 15.0 | 2026-12-06T17:00:40Z | 2026-12-06T17:00:53Z | 13 | p6-launch-worker2 |
| 3 | a3 | team-a | 2026-12-06T17:00:26Z | 2026-12-06T17:00:54Z | 28 | 29.0 | 2026-12-06T17:00:54Z | 2026-12-06T17:01:07Z | 13 | p6-launch-worker2 |
| 3 | b2 | team-b | 2026-12-06T17:00:26Z | 2026-12-06T17:00:54Z | 28 | 29.0 | 2026-12-06T17:00:54Z | 2026-12-06T17:01:07Z | 13 | p6-launch-worker2 |
- 경합: 허용 회차(관찰 · 같은 회차는 +) a2+b1 → a1+b3 → a3+b2 · 전체 소요 41초(서버) · push→마지막 완료 42.0초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+1.5초 · long-2 push+1.5초
- 되찾기: 선점 exp-kq-borrow/long-2 (job-long-2-36be5) · Preempted True|InCohortReclamation|2026-12-06T17:01:21Z|Preempted to accommodate a workload (UID: 7d795808-4ec4-4685-9614-0a9bddd85755, JobUID: 74ef6de2-2133-4fab-89c6-28db9f0e6acf) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-06T17:01:21Z → Admitted 2026-12-06T17:01:23Z (2초) · push→선점된 쪽 Admitted 해제 +2.1초 · push→reclaim Admitted +2.1초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-1 (job-long-1-c7d9d · 우선순위 0) · Preempted True|InClusterQueue|2026-12-06T17:01:29Z|Preempted to accommodate a workload (UID: f21e2ddf-19df-4ad3-bfe8-012f2b81703b, JobUID: c83e7732-ef1c-4e00-9f2f-9570c86a6e92) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-06T17:01:29Z → Admitted 2026-12-06T17:01:31Z (2초) · push→선점된 쪽 Admitted 해제 +1.5초 · push→urgent Admitted +2.1초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+19.7초 · 다시 들어온 것 exp-kq-borrow/long-2(push+21.3초 관찰) · 그 2초 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
