### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T19:06:58Z · 커밋 8c81fee906e0d61059fa77017629c8fb474ae6d0 · 실행 47688897146-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 52.1초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 0.4초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 1.4초 · 합계 10.6초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | 9051344 | 0.4 | 0.7 | 0.6 | 0.7 | 13.4 | 15.2 | 13 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | d99e842 | 0.9 | 0.7 | 0.7 | 0.7 | 7.6 | 9.9 | 7 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 3.1초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.7초
- push → Application 모두 생성 11.4초 · 모두 동기화 12.4초 · 모두 Healthy 12.4초 · 둘 다 12.4초 · 합계(terraform 시작부터) 16.2초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-f522p" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-d264w: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-5h4th kube-system/kindnet-r9vqm kube-system/kube-proxy-9qzw8 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.7초 · Application 삭제 0.7초 → terraform apply 7.5초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 감지된 외부 변경 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 적용 예정 ~ "requests.nvidia.com/gpu" = "2" -> "0" · 드리프트 시각 2026-12-06T19:05:07Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 회차(관찰) | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a1 | team-a | 2026-12-06T19:05:36Z | 2026-12-06T19:05:36Z | 0 | 1.5 | 2026-12-06T19:05:36Z | 2026-12-06T19:05:49Z | 13 | p6-launch-worker2 |
| 1 | b2 | team-b | 2026-12-06T19:05:36Z | 2026-12-06T19:05:36Z | 0 | 1.5 | 2026-12-06T19:05:36Z | 2026-12-06T19:05:51Z | 15 | p6-launch-worker2 |
| 2 | a3 | team-a | 2026-12-06T19:05:36Z | 2026-12-06T19:05:50Z | 14 | 15.4 | 2026-12-06T19:05:51Z | 2026-12-06T19:06:03Z | 12 | p6-launch-worker2 |
| 3 | b3 | team-b | 2026-12-06T19:05:36Z | 2026-12-06T19:05:52Z | 16 | 17.6 | 2026-12-06T19:05:53Z | 2026-12-06T19:06:05Z | 12 | p6-launch-worker2 |
| 4 | a2 | team-a | 2026-12-06T19:05:36Z | 2026-12-06T19:06:04Z | 28 | 29.3 | 2026-12-06T19:06:05Z | 2026-12-06T19:06:17Z | 12 | p6-launch-worker2 |
| 5 | b1 | team-b | 2026-12-06T19:05:36Z | 2026-12-06T19:06:07Z | 31 | 31.5 | 2026-12-06T19:06:07Z | 2026-12-06T19:06:19Z | 12 | p6-launch-worker2 |
- 경합: 허용 회차(관찰 · 같은 회차는 +) a1+b2 → a3 → b3 → a2 → b1 · 전체 소요 43초(서버) · push→마지막 완료 44.4초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+0.7초 · long-2 push+0.7초
- 되찾기: 선점 exp-kq-borrow/long-1 (job-long-1-1cda0) · Preempted True|InCohortReclamation|2026-12-06T19:06:29Z|Preempted to accommodate a workload (UID: 4e72f835-010d-4354-b8b4-4dd6b9780cc3, JobUID: 4e16a58c-9c39-4191-9d53-ebf557e08152) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-06T19:06:29Z → Admitted 2026-12-06T19:06:30Z (1초) · push→선점된 쪽 Admitted 해제 +1.7초 · push→reclaim Admitted +1.7초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-2 (job-long-2-b5f86 · 우선순위 0) · Preempted True|InClusterQueue|2026-12-06T19:06:35Z|Preempted to accommodate a workload (UID: 5d5dbb55-48e8-4d21-b0e4-911367094332, JobUID: 8a966afe-d917-49a8-be62-bfa0756e79ac) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-06T19:06:35Z → Admitted 2026-12-06T19:06:36Z (1초) · push→선점된 쪽 Admitted 해제 +1.7초 · push→urgent Admitted +1.7초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+19.4초 · 다시 들어온 것 exp-kq-borrow/long-1(push+20.9초 관찰) · 그 2초 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
