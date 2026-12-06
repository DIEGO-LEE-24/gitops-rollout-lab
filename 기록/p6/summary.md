### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T16:54:31Z · 커밋 f3cf591e061abe264581fa4c3d8a79c75bc8c29a · 실행 47675381382-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 48.4초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 0.6초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 2.1초 · 합계 10.9초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | 4f41cdb | 0.7 | 0.7 | 0.7 | 0.8 | 12.5 | 14.7 | 13 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | 461f28c | 0.7 | 0.7 | 0.8 | 1.5 | 6.9 | 9.7 | 8 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 4.6초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.7초
- push → Application 모두 생성 11.5초 · 모두 동기화 미달초 · 모두 Healthy 14.1초 · 합계(terraform 시작부터) 19.4초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-zr9g4" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-5l5zs: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-qjrpn kube-system/kindnet-zk5nb kube-system/kube-proxy-s7d84 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.8초 · Application 삭제 0.8초 → terraform apply 8.3초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 차이 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 드리프트 시각 2026-12-06T16:52:36Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 순서 | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a3 | team-a | 2026-12-06T16:53:06Z | 2026-12-06T16:53:06Z | 0 | 2.4 | 2026-12-06T16:53:06Z | 2026-12-06T16:53:19Z | 13 | p6-launch-worker2 |
| 2 | b2 | team-b | 2026-12-06T16:53:06Z | 2026-12-06T16:53:06Z | 0 | 2.4 | 2026-12-06T16:53:06Z | 2026-12-06T16:53:19Z | 13 | p6-launch-worker2 |
| 3 | a1 | team-a | 2026-12-06T16:53:06Z | 2026-12-06T16:53:20Z | 14 | 15.0 | 2026-12-06T16:53:20Z | 2026-12-06T16:53:33Z | 13 | p6-launch-worker2 |
| 4 | b1 | team-b | 2026-12-06T16:53:06Z | 2026-12-06T16:53:20Z | 14 | 15.0 | 2026-12-06T16:53:20Z | 2026-12-06T16:53:33Z | 13 | p6-launch-worker2 |
| 5 | a2 | team-a | 2026-12-06T16:53:06Z | 2026-12-06T16:53:34Z | 28 | 29.1 | 2026-12-06T16:53:34Z | 2026-12-06T16:53:47Z | 13 | p6-launch-worker2 |
| 6 | b3 | team-b | 2026-12-06T16:53:06Z | 2026-12-06T16:53:34Z | 28 | 29.1 | 2026-12-06T16:53:34Z | 2026-12-06T16:53:47Z | 13 | p6-launch-worker2 |
- 경합: 허용 순서 a3 → b2 → a1 → b1 → a2 → b3 · 전체 소요 41초(서버) · push→마지막 완료 42.5초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+1.5초 · long-2 push+1.5초
- 되찾기: 선점 exp-kq-borrow/long-2 (job-long-2-92296) · Preempted True|InCohortReclamation|2026-12-06T16:54:02Z|Preempted to accommodate a workload (UID: 3de741cc-6365-461f-8031-7e125d3be664, JobUID: 945a454c-5508-408f-9868-2ff7ddcd63f0) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-06T16:54:02Z → Admitted 2026-12-06T16:54:03Z (1초) · push→선점된 쪽 Admitted 해제 +2.1초 · push→reclaim Admitted +2.1초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-1 (job-long-1-2b81c · 우선순위 0) · Preempted True|InClusterQueue|2026-12-06T16:54:10Z|Preempted to accommodate a workload (UID: 59b46ca9-2fc4-4eb5-8b93-6102e35cb566, JobUID: cf905a72-0451-4476-bef9-3a847a87fa09) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-06T16:54:10Z → Admitted 2026-12-06T16:54:11Z (1초) · push→선점된 쪽 Admitted 해제 +1.5초 · push→urgent Admitted +2.2초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+19.8초 · 다시 들어온 것 exp-kq-borrow/long-2(push+21.4초 관찰)
