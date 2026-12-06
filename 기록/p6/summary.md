### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T17:11:41Z · 커밋 43dabe4e8624f0cf6345977408c35a060ae93775 · 실행 47677134288-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 46.0초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 0.9초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 1.4초 · 합계 11.0초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | 6a94403 | 0.9 | 0.6 | 0.6 | 0.7 | 12.9 | 15.1 | 12 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | 5bf276b | 1.0 | 0.6 | 0.6 | 0.7 | 7.6 | 9.9 | 7 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 3.2초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.6초
- push → Application 모두 생성 11.4초 · 모두 동기화 12.5초 · 모두 Healthy 12.5초 · 둘 다 12.5초 · 합계(terraform 시작부터) 16.4초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-628vn" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-hgfbm: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-6xd8x kube-system/kindnet-nd47x kube-system/kube-proxy-2w8qc 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.7초 · Application 삭제 0.7초 → terraform apply 7.6초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 차이 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 드리프트 시각 2026-12-06T17:09:52Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 회차(관찰) | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a3 | team-a | 2026-12-06T17:10:21Z | 2026-12-06T17:10:22Z | 1 | 1.6 | 2026-12-06T17:10:22Z | 2026-12-06T17:10:36Z | 14 | p6-launch-worker2 |
| 1 | b3 | team-b | 2026-12-06T17:10:21Z | 2026-12-06T17:10:21Z | 0 | 1.6 | 2026-12-06T17:10:22Z | 2026-12-06T17:10:35Z | 13 | p6-launch-worker2 |
| 2 | a1 | team-a | 2026-12-06T17:10:21Z | 2026-12-06T17:10:36Z | 15 | 15.2 | 2026-12-06T17:10:36Z | 2026-12-06T17:10:49Z | 13 | p6-launch-worker2 |
| 2 | b2 | team-b | 2026-12-06T17:10:21Z | 2026-12-06T17:10:36Z | 15 | 15.2 | 2026-12-06T17:10:36Z | 2026-12-06T17:10:49Z | 13 | p6-launch-worker2 |
| 3 | a2 | team-a | 2026-12-06T17:10:22Z | 2026-12-06T17:10:50Z | 28 | 29.0 | 2026-12-06T17:10:50Z | 2026-12-06T17:11:03Z | 13 | p6-launch-worker2 |
| 3 | b1 | team-b | 2026-12-06T17:10:21Z | 2026-12-06T17:10:50Z | 29 | 29.0 | 2026-12-06T17:10:50Z | 2026-12-06T17:11:03Z | 13 | p6-launch-worker2 |
- 경합: 허용 회차(관찰 · 같은 회차는 +) a3+b3 → a1+b2 → a2+b1 · 전체 소요 42초(서버) · push→마지막 완료 42.0초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+0.7초 · long-2 push+0.7초
- 되찾기: 선점 exp-kq-borrow/long-2 (job-long-2-8f0da) · Preempted True|InCohortReclamation|2026-12-06T17:11:12Z|Preempted to accommodate a workload (UID: 18e12a48-da31-4b63-9c31-0babfd3c274a, JobUID: c29e2f6a-88fc-4408-abe8-cc89d3d9005a) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-06T17:11:12Z → Admitted 2026-12-06T17:11:13Z (1초) · push→선점된 쪽 Admitted 해제 +1.7초 · push→reclaim Admitted +1.7초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-1 (job-long-1-7d7fc · 우선순위 0) · Preempted True|InClusterQueue|2026-12-06T17:11:19Z|Preempted to accommodate a workload (UID: e82ad77d-bb5f-4d38-b680-ae491252312e, JobUID: 8cfd716a-e6de-4429-b4a8-85eb9947ff35) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-06T17:11:19Z → Admitted 2026-12-06T17:11:20Z (1초) · push→선점된 쪽 Admitted 해제 +1.7초 · push→urgent Admitted +1.7초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+20.2초 · 다시 들어온 것 exp-kq-borrow/long-2(push+20.9초 관찰) · 그 2초 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
