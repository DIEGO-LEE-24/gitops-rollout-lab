### P6 실험 착수 자동화(Terraform · Argo CD ApplicationSet) — 2026-12-06T20:50:03Z · 커밋 6ae8e46f1f6a3315383e0ad63358baac152d914c · 실행 47699240971-1
- 클러스터: kind control-plane 1 + worker 2 · 생성 49.6초 · GPU 노드 p6-launch-worker2(nvidia.com/gpu capacity/allocatable 4/4 · 가짜 확장 자원 · device plugin 없음)
- 초기 구성(cpu-baseline): terraform apply 0.6초(Apply complete! Resources: 6 added, 0 changed, 0 destroyed.) · push→동기화 2.1초 · 합계 10.9초

#### 측정 1 새 실험 착수
| 실험 | 커밋 | terraform apply(초) | push(초) | push→Application(초) | push→동기화(초) | 동기화→Job 완료(초) | 합계(초) | 서버: PodScheduled→completionTime(초) | 서버: 컨테이너 실행(초) | 노드 | GPU 할당량 사용 최대 | Terraform 자원 | Argo 자원 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune | b21fb12 | 0.7 | 0.7 | 0.7 | 0.8 | 13.1 | 15.3 | 14 | 10 | p6-launch-worker2×1 | 2 | 6 | 1 |
| cpu-sweep | f11fe5e | 1.2 | 0.7 | 0.7 | 0.9 | 7.6 | 10.4 | 8 | 5 | p6-launch-worker×3 | 0 | 6 | 1 |

#### 측정 2 에이전트 30개 한 번에
- terraform apply 4.6초(Apply complete! Resources: 180 added, 0 changed, 0 destroyed.) · push 0.7초
- push → Application 모두 생성 11.5초 · 모두 동기화 15.2초 · 모두 Healthy 15.2초 · 둘 다 15.2초 · 합계(terraform 시작부터) 20.5초
- Ready 30/30 · Healthy 아님 없음 · 동기화 재시도 합계 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 · 노드 분포 p6-launch-worker×30

#### 측정 3 가드레일
- GPU 5개 요청(할당량 4): Job/train: Error creating: pods "train-r9wf4" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4 · 파드 0개 · 할당량 사용/한도 0/4 · Argo Synced/Progressing
- toleration 없는 GPU Job: Pod/train-tw7n8: 0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling. · 파드 Pending · nodeName 없음 · Argo Synced/Progressing
- 배치: GPU 요청 없는 exp-* 파드 34개 중 GPU 노드 0개 · GPU 요청 파드 GPU 노드 1개 · 다른 노드 0개 · 미배치 1개
- GPU 노드의 전체 파드: exp-gpu-finetune/train-pzb7t kube-system/kindnet-bng9t kube-system/kube-proxy-rtjfj 
- 폴더 삭제(gpu-finetune): push→Job 삭제 0.8초 · Application 삭제 0.8초 → terraform apply 8.5초(Apply complete! Resources: 0 added, 0 changed, 6 destroyed.) → Error from server (NotFound): namespaces "exp-gpu-finetune" not found · Application 수 35→34

#### 측정 4 할당량 드리프트
- requests.nvidia.com/gpu 0 → 2 → 0 · plan 종료코드 0 → 2 → 0 · 감지된 외부 변경 ~ "requests.nvidia.com/gpu" = "0" -> "2" · 적용 예정 ~ "requests.nvidia.com/gpu" = "2" -> "0" · 드리프트 시각 2026-12-06T20:44:59Z

#### 측정 5 Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
| 허용 회차(관찰) | Job | ClusterQueue | Workload 생성(서버) | Admitted(서버) | 대기(서버 · 초) | push→Admitted(관찰 · 초) | Job 시작(서버) | Job 완료(서버) | 실행(서버 · 초) | 노드 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | a2 | team-a | 2026-12-06T20:45:34Z | 2026-12-06T20:45:34Z | 0 | 2.4 | 2026-12-06T20:45:34Z | 2026-12-06T20:45:48Z | 14 | p6-launch-worker2 |
| 1 | b1 | team-b | 2026-12-06T20:45:34Z | 2026-12-06T20:45:34Z | 0 | 2.4 | 2026-12-06T20:45:35Z | 2026-12-06T20:45:48Z | 13 | p6-launch-worker2 |
| 2 | a1 | team-a | 2026-12-06T20:45:34Z | 2026-12-06T20:45:49Z | 15 | 15.5 | 2026-12-06T20:45:49Z | 2026-12-06T20:46:02Z | 13 | p6-launch-worker2 |
| 2 | b3 | team-b | 2026-12-06T20:45:34Z | 2026-12-06T20:45:49Z | 15 | 15.5 | 2026-12-06T20:45:49Z | 2026-12-06T20:46:02Z | 13 | p6-launch-worker2 |
| 3 | a3 | team-a | 2026-12-06T20:45:34Z | 2026-12-06T20:46:03Z | 29 | 29.5 | 2026-12-06T20:46:03Z | 2026-12-06T20:46:16Z | 13 | p6-launch-worker2 |
| 3 | b2 | team-b | 2026-12-06T20:45:34Z | 2026-12-06T20:46:03Z | 29 | 29.5 | 2026-12-06T20:46:03Z | 2026-12-06T20:46:16Z | 13 | p6-launch-worker2 |
- 경합: 허용 회차(관찰 · 같은 회차는 +) a2+b1 → a1+b3 → a3+b2 · 전체 소요 42초(서버) · push→마지막 완료 42.5초(관찰) · GPU 사용 최대 Kueue 4/4(team-a=2(빌림 0) team-b=2(빌림 0) 합계=4) · 노드 4/4
- Kueue가 붙인 배치 조건: nodeSelector {"nvidia.com/gpu.present":"true"} · toleration [{"effect":"NoSchedule","key":"nvidia.com/gpu","operator":"Exists"}]
- 빌리기: team-a=4(빌림 2) team-b=0(빌림 0) 합계=4 · long-1 push+1.6초 · long-2 push+1.6초
- 되찾기: 선점 exp-kq-borrow/long-1 (job-long-1-56f77) · Preempted True|InCohortReclamation|2026-12-06T20:46:31Z|Preempted to accommodate a workload (UID: 85d24c5e-7cb3-4093-aca0-d17c81fa5c79, JobUID: c43d4af6-db51-4c29-b042-1d80afc2f484) due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a · reclaim 생성 2026-12-06T20:46:30Z → Admitted 2026-12-06T20:46:32Z (2초) · push→선점된 쪽 Admitted 해제 +2.1초 · push→reclaim Admitted +2.1초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4
- 우선순위: 선점 exp-kq-borrow/long-2 (job-long-2-96256 · 우선순위 0) · Preempted True|InClusterQueue|2026-12-06T20:46:39Z|Preempted to accommodate a workload (UID: 344fbc67-95b2-4c8c-a118-0edfd38ea2e1, JobUID: 20b58f20-f0b4-4c62-8738-f21bbcee51c2) due to prioritization in the ClusterQueue; preemptor path: /gpu-pool/team-a; preemptee path: /gpu-pool/team-a · urgent(우선순위 1000) 생성 2026-12-06T20:46:39Z → Admitted 2026-12-06T20:46:40Z (1초) · push→선점된 쪽 Admitted 해제 +2.1초 · push→urgent Admitted +2.1초 · 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4 · urgent 완료 push+19.8초 · 다시 들어온 것 exp-kq-borrow/long-1(push+20.8초 관찰) · 그 2초 뒤 team-a=2(빌림 0) team-b=2(빌림 0) 합계=4

#### 측정 6 수동 절차(kubectl 8개) 대비 GitOps · 각 기록 없음회 번갈아
| 경로 | 회차 | 네임스페이스 | 작업자 명령 | 시작→Job 생성(초 · 서버) | 시작→컨테이너 시작(초 · 서버) | 시작→Job 완료(초 · 관찰) |
|---|---|---|---|---|---|---|
- 중앙값(범위): 시작→Job 완료(관찰) 수동 기록 없음 · GitOps 기록 없음 · 시작→컨테이너 시작(서버) 수동 기록 없음 · GitOps 기록 없음 · 시작→Job 생성(서버) 수동 기록 없음 · GitOps 기록 없음
