# P6 · Terraform · GitOps로 실험 착수 자동화

| 항목 | 내용 |
|---|---|
| 성격 | 개인 실습 |

## 목적
- 새 실험 하나를 **폴더 하나 추가 → `terraform apply` → `git push`** 로 착수하고, 착수부터 Job 완료까지를 단계별 시간으로 남기는 것
- 에이전트 수십 개를 한 번에 올릴 때 실험별 네임스페이스 · 할당량 격리와 GPU 노드 분리(taint · toleration · GPU 할당량)가 지켜지는지 확인하는 것
- GPU Job 여러 개가 GPU 수보다 많이 몰릴 때 Kueue로 대기열 · 팀 간 빌리기 · 되찾기 · 우선순위 선점을 보이는 것

## 구성
| 부분 | 파일 | 소유 |
|---|---|---|
| kind 클러스터(control-plane 1 + worker 2) · worker2를 「GPU 노드」로 꾸밈 | `cluster/kind-config.yaml` · `scripts/p6_cluster.sh` | kind · kubectl |
| 실험 명세(한 실험 = 폴더 하나 · `experiment.yaml` 한 장) | `experiments/`(초기 목록) · `scenarios/`(실행 중 추가) · `templates/agent/`(에이전트 틀 · 30개로 복사) | Git(클러스터 안 git 서버 `experiments.git`) |
| 네임스페이스 · ResourceQuota(`pods` · cpu · memory · `requests.nvidia.com/gpu`) · LimitRange · ServiceAccount · Role · RoleBinding | `terraform/modules/experiment/` · `terraform/main.tf`(`fileset` + `yamldecode`로 목록 읽기) | Terraform |
| Job(학습 대역) · Deployment(에이전트 대역) | `experiments/<이름>/manifests/` | Argo CD(ApplicationSet `experiments` → Application `exp-<이름>`) |
| AppProject `experiments`(대상 `exp-*` 네임스페이스 · 허용 자원 Job · Deployment뿐) · ApplicationSet | `argocd/` | kubectl(부트스트랩) |
| Kueue v0.20.9(릴리스 `manifests.yaml` · SHA-256 고정) · ResourceFlavor `fake-gpu` · ClusterQueue `team-a` · `team-b`(cohort `gpu-pool`) · WorkloadPriorityClass `urgent` | `kueue/queues.yaml` · `scripts/p6_kueue.sh` | kubectl(클러스터 단위 · 부트스트랩) |
| 실험 네임스페이스의 LocalQueue `gpu`(`experiment.yaml`의 `queue:` 값 → ClusterQueue) | `terraform/modules/experiment/main.tf`(`kubernetes_manifest`) | Terraform |
| 실행 순서 · 측정 | `scripts/p6_*.sh` · `../.github/workflows/p6-launch.yml` | GitHub Actions |

```
experiments/<이름>/experiment.yaml ─┬─ Terraform 모듈 experiment → exp-<이름>: 네임스페이스 · 할당량 · LimitRange · 권한
                                     └─ ApplicationSet(git files 생성기) → Application exp-<이름> → manifests/(Job · Deployment)
```
- 실험 목록은 이 폴더 구조 하나뿐이다. Terraform은 클러스터 안 git 서버 작업 사본의 `experiments/`를 `-var experiments_dir=…`로 읽고, Argo CD는 같은 커밋을 읽는다
- 착수 순서: 커밋 → `terraform apply`(네임스페이스가 먼저 있어야 함 · Application은 `CreateNamespace=false`) → push → Git webhook 대신 ApplicationSet에 `argocd.argoproj.io/application-set-refresh` 주석 → Application 생성 → 자동 동기화
- 폴더를 지우면 ApplicationSet이 Application을 지우고(finalizer로 Job · Deployment도 삭제), 다음 `terraform apply`가 네임스페이스와 부속 자원을 지운다
- 「GPU 노드」: worker2에 라벨 `nvidia.com/gpu.present=true` · taint `nvidia.com/gpu=present:NoSchedule`을 붙이고, 노드 status의 capacity · allocatable에 **가짜 확장 자원** `nvidia.com/gpu: 4`를 써 넣었다. NVIDIA device plugin · 실제 GPU는 없다. 스케줄러와 ResourceQuota는 이 숫자로 계산하지만 컨테이너 안에 장치는 없다
- 워크로드는 busybox로 만든 대역이다(학습 Job = 1초씩 5 · 10회 기록 · 에이전트 = `/healthz`에 답하는 httpd). 이미지는 두 worker에 미리 받아 두어 측정값에 이미지 내려받기 시간이 없다

## Kueue 구성
- GPU는 위와 같은 가짜 확장 자원 4개다. Kueue는 이 숫자를 할당량으로 셀 뿐이고, 장치를 나누거나 붙이지 않는다
- ClusterQueue `team-a` · `team-b`: GPU 명목 할당량 각 2 · 같은 cohort라 한쪽이 비면 상대 몫 2개를 빌려 최대 4개까지 씀 · `reclaimWithinCohort: Any`(빌려준 쪽이 제 몫을 쓰려 하면 빌린 워크로드를 선점) · `withinClusterQueue: LowerPriority`(같은 큐 안에서 높은 우선순위가 낮은 것을 선점)
- ResourceFlavor `fake-gpu`: GPU 노드 nodeSelector(`nvidia.com/gpu.present=true`) · toleration을 Kueue가 허용 때 Job에 붙인다 → Kueue Job 매니페스트에는 nodeSelector · toleration이 없다
- Job 제출 경로는 측정 1과 같다: `scenarios/kq-*` 폴더 커밋 → `terraform apply`(네임스페이스 · 할당량 · LocalQueue) → push → ApplicationSet → Argo CD가 Job 생성 → Kueue 웹훅이 suspend → 할당량이 나면 Kueue가 풀어 줌(kubectl로 Job을 직접 만들지 않음)
- Job은 라벨 `kueue.x-k8s.io/queue-name: gpu`(LocalQueue) · 우선순위는 라벨 `kueue.x-k8s.io/priority-class: urgent`. 컨테이너는 SIGTERM을 받으면 바로 끝나도록 trap을 두었고, 선점 뒤 다시 허용되면 새 파드로 처음부터 돈다(`backoffLimit: 6` · 체크포인트 없음)

## 시나리오
1. 새 실험 착수: GPU 실험 `gpu-finetune`(GPU 2개 요청 · nodeSelector · toleration) → CPU 병렬 실험 `cpu-sweep`(파드 3개 동시) 차례로. 단계별 시간 = terraform apply · push · push→Application 생성 · push→동기화 · 동기화→Job 완료 · 서버 시각(PodScheduled→Job completionTime)
2. 규모: 에이전트 실험 30개(네임스페이스 30 · 할당량 GPU 0 · Deployment 30)를 한 커밋 · 한 번의 push로 → 모두 Healthy까지 시간 · 실패
3. 가드레일: 할당량 GPU 4에서 5개 요청 · toleration 없는 GPU Job · GPU를 요청하지 않은 파드의 배치 · 실험 폴더 삭제
4. 할당량 드리프트: kubectl로 `requests.nvidia.com/gpu` 0 → 2 → `terraform plan -detailed-exitcode` 2 → apply → 0
5. Kueue GPU 경합(1~4가 끝난 뒤 같은 클러스터)
   - 경합: GPU 2개짜리 Job 6개(team-a 3 · team-b 3 · 1초씩 10회)를 한 커밋으로 → Job별 대기(Workload 생성 → Admitted) · 허용 순서 · 전체 소요 · GPU 사용 최대(4 중)
   - 빌리기 → 되찾기: team-b가 빈 동안 team-a가 긴 Job 2개(GPU 4 = 명목 2 + 빌림 2) → team-b가 Job 1개를 내면 team-a 쪽 하나가 선점되고 team-b가 들어감
   - 우선순위 선점: 자리가 다 찬 상태에서 team-a에 urgent(1000) Job → team-a의 우선순위 0 워크로드 선점 → urgent 허용 · urgent가 끝나면 밀려난 Job이 다시 들어오는지

## 실행 결과
GitHub Actions [run 47676109755](https://github.com/DIEGO-LEE-24/gitops-rollout-lab/actions/runs/47676109755) · 커밋 bc0d25f · 2026-12-06T16:56:58Z ~ 17:02:04Z(KST 12-07 01:56 ~ 02:02) · success · ubuntu-24.04 러너 1대. 원자료는 기록 가지 `ci-records/p6-47676109755-1`의 `기록/p6/`, 요약 `../기록/p6_launch_ci_20261207.txt`.
아래 값은 모두 이 실행 1회의 값이다. 관찰 시각은 스크립트가 0.5초 간격으로 조회해 처음 본 시각(조회 시간 포함), 서버 시각은 Kubernetes 객체 타임스탬프(1초 단위).

### 준비
- kind 3노드 생성 43.8초 · GPU 노드 `p6-launch-worker2` nvidia.com/gpu capacity/allocatable 4/4(15초 뒤 다시 읽어도 유지)
- 초기 실험 cpu-baseline: terraform apply 1.1초(6 added) · push→동기화 2.1초 · Job 완료까지 11.9초(AppProject · ApplicationSet 적용 포함)

### 측정 1 · 새 실험 하나 착수(커밋 뒤 terraform apply 시작 → Job 완료)
Git 변경 감지: 웹훅 대신 push 직후 ApplicationSet에 refresh 주석을 단다(Argo CD 기본 폴링으로 감지한 시간이 아님).

| 실험 | terraform apply | push | push→Application 생성 | push→동기화 | 동기화→Job 완료 | **합계** | 서버: PodScheduled→Job 완료 | 서버: 컨테이너 실행 | 노드 |
|---|---|---|---|---|---|---|---|---|---|
| gpu-finetune(GPU 2개 · 1초×10회) | 1.2초(6 added) | 0.7초 | 0.7초 | 0.8초 | 13.1초 | **15.7초** | 13초 | 10초 | p6-launch-worker2(GPU 노드) |
| cpu-sweep(파드 3개 동시 · 1초×5회) | 1.2초(6 added) | 0.7초 | 0.8초 | 0.9초 | 8.1초 | **10.9초** | 8초 | 5초 | p6-launch-worker × 3 |

- gpu-finetune 실행 중 네임스페이스 할당량 사용 `requests.nvidia.com/gpu` 2/4 · GPU 노드 Allocated `nvidia.com/gpu 2`
- 합계 중 대부분은 Job 자체 실행(가짜 학습 10초 · 5초)이다. 합계에서 동기화→Job 완료를 뺀 값(terraform 시작 → 동기화 끝)은 2.6초 · 2.8초(0.1초 단위 값끼리 뺀 것)
- 손으로 할 때의 절차(시간은 재지 않음): 실험 하나에 `kubectl create namespace` → ResourceQuota → LimitRange → ServiceAccount → Role → RoleBinding → Job 적용(GPU면 nodeSelector · toleration을 손으로) → `kubectl wait` = 명령 8개(자원 제출 7 + 완료 대기 1 · 측정 6은 완료 대기를 양쪽 같은 자동 조회로 두고 제출 7 ↔ 3을 비교). 생성 명령 7개는 이 실행에서 실험 하나당 Terraform이 만든 자원 6개 + Argo CD가 만든 Job 1개에 해당한다. 자동화 경로는 커밋 · push 1번 + `terraform apply` 1번
- 실험마다 바뀌는 입력의 글자 수(2026-12-07 · `scripts/p6_input_count.sh` · 기록 `../기록/p6_input_count_20261207.txt` · **실제 타이핑량 · 작성 시간 아님**): 측정 6의 같은 GPU 실험에서 변수(`$ns`)를 전개한 kubectl 명령 7줄은 534자로 실험 이름이 8번(RoleBinding의 서비스 계정 포함) · 할당량 값 6개가 들어가고, GitOps는 `experiment.yaml` 본문 5줄 48자다(폴더 이름 · 고정 명령 3개는 따로 · 네임스페이스 · 할당량 · 권한은 Terraform 모듈이 이 값에서 만듦). 같은 Job 매니페스트와 수동 쪽 공용 YAML 2개는 세지 않았다. 측정 6 실행에서는 수동도 함수에 회차만 넘겼고 GitOps도 준비된 폴더를 복사했으므로, 이 수는 사람이 실제로 친 양의 비교가 아니다.

### 측정 2 · 에이전트 30개 한 커밋 · 한 번의 push로
Git 변경 감지: push 직후 ApplicationSet에 refresh 주석 · 새로 보인 Application에 `refresh=hard` 주석(웹훅 대신).

| 항목 | 값 |
|---|---|
| terraform apply | 4.0초(`Resources: 180 added`) · push 0.7초 |
| push → Application 30개 모두 생성 | 11.5초 |
| push → 30개 모두 동기화(Succeeded) · 모두 Healthy | 13.9초 · 13.9초 |
| 합계(terraform 시작 → 모두 끝) | 18.7초 |
| 서버 시각 | 첫 Application 생성 16:59:26Z · 마지막 동기화 완료 16:59:39Z · 마지막 Deployment Available 16:59:39Z |
| 실패 | Ready 30/30 · Healthy 아님 0 · 동기화 재시도 0 · 컨테이너 재시작 0 · Running 아닌 파드 0 |
| 배치 | 30개 모두 p6-launch-worker(GPU 노드 0) |

- 손으로 하면 kubectl 생성 명령 210개(Terraform 자원 180 + Deployment 30)에 해당 · 자동화 경로는 커밋 · push 1번 + `terraform apply` 1번
- 같은 측정이 들어간 앞선 실행 2회(run 47674253811 · 47675381382 · 기록 가지 각각)의 push→30개 모두 Healthy는 12.8초 · 14.1초, gpu-finetune 합계는 15.3초 · 14.7초(반복 측정 통계는 아님)

### 측정 3 · 가드레일
| 시험 | 결과(이 실행의 원문) |
|---|---|
| GPU 5개 요청 · 할당량 4 | Job 이벤트 `FailedCreate`: `Error creating: pods "train-9zqnh" is forbidden: exceeded quota: experiment-quota, requested: requests.nvidia.com/gpu=5, used: requests.nvidia.com/gpu=0, limited: requests.nvidia.com/gpu=4` · 파드 0개 · Argo CD는 Synced/Progressing(실패로 표시하지 않음 → 이벤트로 확인) |
| toleration 없는 GPU Job(GPU 1개) | 파드 이벤트 `FailedScheduling`: `0/3 nodes are available: 1 Insufficient nvidia.com/gpu, 2 node(s) had untolerated taint(s). preemption: 0/3 nodes are available: 3 Preemption is not helpful for scheduling.` · Pending · nodeName 없음 |
| GPU를 요청하지 않은 파드의 배치 | exp-* 파드 34개(cpu-baseline 1 · cpu-sweep 3 · 에이전트 30) 중 GPU 노드 0개. GPU 노드에 있던 파드는 gpu-finetune 1개 + kindnet · kube-proxy(DaemonSet) |
| 실험 폴더 삭제(gpu-finetune) | push → Job 삭제 0.8초 · Application 삭제 0.8초(관찰) → terraform apply 8.4초 `Resources: 0 added, 0 changed, 6 destroyed.` → `namespaces "exp-gpu-finetune" not found` · Application 35 → 34 |

### 측정 4 · 할당량 드리프트
- 16:59:55Z kubectl로 exp-cpu-baseline의 `requests.nvidia.com/gpu` 0 → 2 → `terraform plan -detailed-exitcode` 종료코드 0 → 2 → `apply` 뒤 0 · plan이 감지한 외부 변경 `~ "requests.nvidia.com/gpu" = "0" -> "2"` · 적용 예정 변경 `"2" -> "0"`(선언값으로 되돌림) · 되돌린 값 0

### 측정 5 · Kueue GPU 경합(Kueue v0.20.9 · 가짜 GPU 4)
Kueue 설치(릴리스 manifests.yaml SHA-256 확인 · 큐 구성 적용) 19.7초. Job 제출은 모두 ApplicationSet 경로(kubectl로 Job을 직접 만들지 않음).

경합 — GPU 2개짜리 Job 6개(team-a 3 · team-b 3 · 1초×10회)를 한 커밋으로. push 17:00:25.9Z · Workload 6개 생성 17:00:26Z.

| 허용 회차(관찰) | Job | ClusterQueue | 대기(서버: Workload 생성→Admitted) | push→Admitted(관찰) | 실행(서버: Job 시작→완료) | 노드 |
|---|---|---|---|---|---|---|
| 1 | a2 · b1 | team-a · team-b | 0초 · 0초 | 1.7초 | 13초 · 13초 | GPU 노드 |
| 2 | a1 · b3 | team-a · team-b | 14초 · 14초 | 15.0초 | 13초 · 13초 | GPU 노드 |
| 3 | a3 · b2 | team-a · team-b | 28초 · 28초 | 29.0초 | 13초 · 13초 | GPU 노드 |

- 같은 회차의 두 Job은 같은 조회에서 함께 보여 둘 사이 순서는 가르지 못함(Workload 생성 시각도 같은 초)
- 전체 소요: 서버 41초(첫 Job 생성 17:00:26Z → 마지막 완료 17:01:07Z) · 관찰 push → 마지막 Finished 42.0초
- GPU 사용 최대: Kueue ClusterQueue 합계 4/4(team-a 2 · team-b 2 · 빌림 0) · GPU 노드 Running 파드의 GPU 요청 합계 4/4 — 조회하는 동안 4를 넘은 적 없음
- Kueue가 허용 때 Job에 붙인 배치 조건(매니페스트에는 없음): nodeSelector `{"nvidia.com/gpu.present":"true"}` · toleration `nvidia.com/gpu Exists NoSchedule`

빌리기 → 되찾기 → 우선순위 선점(긴 Job은 600초짜리라 시험 중에는 스스로 끝나지 않음)

| 단계 | 시각(UTC) | 결과 |
|---|---|---|
| team-b가 빈 동안 team-a 긴 Job 2개 | push 17:01:14.1Z | long-1 · long-2 모두 push+1.5초에 Admitted · ClusterQueue `team-a=4(빌림 2) team-b=0` |
| team-b가 Job 1개(reclaim) 제출 | push 17:01:21.4Z | `exp-kq-borrow/long-2`(Workload job-long-2-36be5) 선점: `Preempted` True · reason `InCohortReclamation` · 17:01:21Z · "…due to reclamation within the cohort; preemptor path: /gpu-pool/team-b; preemptee path: /gpu-pool/team-a" → reclaim Admitted 17:01:23Z(서버 대기 2초 · 관찰 push+2.1초) · 뒤 `team-a=2(빌림 0) team-b=2(빌림 0)` |
| 자리가 다 찬 상태에서 team-a에 urgent(우선순위 1000) | push 17:01:29.5Z | `exp-kq-borrow/long-1`(job-long-1-c7d9d · 우선순위 0) 선점: `Preempted` True · reason `InClusterQueue` · 17:01:29Z · "…due to prioritization in the ClusterQueue" → urgent Admitted 17:01:31Z(서버 대기 2초 · 관찰 push+2.1초) · 뒤 `team-a=2 team-b=2` |
| urgent 완료 뒤 | 17:01:49.2Z(완료 관찰) | 밀려났던 long-2가 17:01:50.6Z에 다시 Admitted(두 번째 허용) · 2초 뒤 `team-a=2(빌림 0) team-b=2(빌림 0)` |

- 선점 때 이벤트(이 실행): job/long-1 `Deleted pod` · pod `Killing`(Stopping container train) · job `Suspended` → urgent `Resumed`. 다시 허용된 long-2는 `Resumed` 뒤 새 파드(long-2-8zrs2)로 처음부터 돈다(체크포인트 없음). 선점된 파드의 종료코드는 기록하지 않았다
- Argo CD 쪽: Kueue가 막 만든 Job을 suspend해 Application health가 Suspended → 허용 뒤 Progressing → 완료 뒤 Healthy로 바뀌었다. Kueue가 nodeSelector · toleration · suspend를 바꾼 뒤에도 Application은 Synced로 남았다(처음 생성 때 말고는 OutOfSync 이벤트 없음 · 셋 다 매니페스트에 없는 필드)

### 측정 6 · 같은 실험의 수동 절차 대비(run 47700223208 · 각 5회 번갈아 · `scripts/p6_manual.sh`)
같은 클러스터 · 같은 GPU 실험(`scenarios/gpu-finetune` · GPU 2개 · 1초×10회) · 같은 이미지(GPU 노드에 이미 있음)로 두 경로를 번갈아 돌렸다. 워크플로 단계 P6-6b로 Kueue 단계(P6-7) 앞에서 돌았다(측정 6 시작 20:54:31Z · Kueue 단계 시작 20:56:56Z · `p6_manual.log` · `p6_kueue.log`). 시작 전에 GPU를 요청한 파드가 GPU 노드에 없는지 확인한다. 매니페스트(수동)와 실험 폴더 커밋(GitOps)은 시작 전에 준비하고, 완료는 두 경로 모두 같은 0.5초 조회로 본다.

- 수동: 자원 제출 kubectl 7개(네임스페이스 · 할당량 · LimitRange · 서비스 계정 · Role · RoleBinding · Job). 완료 확인은 두 경로 모두 같은 자동 조회라 제출 단계로 비교하면 7 ↔ 3이다(run 47700223208 기록 표의 「작업자 명령 8」은 완료 확인 1을 더해 출력한 옛 열이고, 이후 스크립트는 「자원 제출 단계 7 · 3」으로 낸다). 시작(t0)은 첫 kubectl 직전. 스크립트가 명령을 연달아 실행한 값이라 사람이 명령을 치거나 YAML을 고치는 시간은 들어 있지 않다(사람 기준의 하한).
- GitOps: commit 뒤 `terraform apply` → push → ApplicationSet(웹훅 대신 refresh 주석) → Argo CD가 Job 적용. 제출 단계 3개(commit · apply · push). 시작(t0)은 측정 1과 같은 기준인 커밋 뒤 apply 직전(커밋 시간은 빠짐).

| 경로 | 자원 제출 단계 | 시작→Job 완료(관찰) 중앙값 · 범위 | 시작→컨테이너 시작(서버 · 1초 단위) |
|---|---|---|---|
| 수동(kubectl · 스크립트) | 7 | **13.3초** · 12.7~13.9 | 0초(같은 초) · 5회 모두 |
| GitOps(Terraform · Argo CD) | 3 | **15.7초** · 15.1~16.2 | 2~3초 |

- 벽시계로는 GitOps 경로가 중앙값 2.4초 느렸다(terraform apply · push · 동기화 몫). 줄어든 것은 제출 단계 수(7 → 3)와, 실험 정의가 Git 커밋 · Terraform state로 남는다는 점이다. 사람이 직접 치는 수동 절차의 소요 시간은 재지 않았다.
- 같은 실행의 측정 1(gpu-finetune)은 14.7초였다(위 표는 run 47676109755의 15.7초).

## 한계
- **GPU는 가짜다.** 노드 status에 써 넣은 확장 자원 `nvidia.com/gpu: 4`일 뿐 NVIDIA device plugin · GPU Operator · 드라이버 · 실제 GPU가 없다. 스케줄러 · ResourceQuota · Kueue의 개수 계산만 실제이고, 컨테이너 안에는 장치가 없다. GPU 사용률 · 메모리 · MIG · 토폴로지 · 장치 고장은 다루지 않았다
- kind 클러스터 1개(GitHub 호스팅 러너 1대 · 메모리 15983MiB 위 노드 컨테이너 3개). 실제 노드 풀 · 오토스케일 · 여러 클러스터 없음. 클러스터는 kind가 만들고 Terraform은 클러스터 안 자원(네임스페이스 · 할당량 · 권한 · LocalQueue)만 만든다
- 워크로드는 busybox 대역(실제 학습 · 에이전트 아님) · 이미지는 미리 받아 두어 착수 시간에 이미지 내려받기가 없다
- terraform apply 시간은 로컬 state · 같은 러너의 kind API 기준이다(원격 backend · 상태 잠금 · 리뷰 · 승인 단계 없음)
- Git webhook 대신 push 직후 ApplicationSet · Application에 refresh 주석을 단다. 클러스터 안 git 서버는 인증이 없고 emptyDir라 실행마다 비어서 시작한다. Argo CD는 core 설치(UI · API 서버 · SSO 없음)
- 측정 1~5는 1회 실행 값이다(같은 측정이 들어간 앞선 실행 2회는 참고로만 적음 · 통계 아님). 측정 6만 후속 실행(run 47700223208)의 각 5회 중앙값이다. 관찰 시각은 조회 루프 기준이라 실제 전환보다 늦을 수 있고, 서버 시각은 1초 단위다
- NetworkPolicy는 쓰지 않았다 — 실험 간 네트워크 격리는 확인하지 않았다(격리는 네임스페이스 · 할당량 · RBAC까지)
- 할당량 초과 실험은 Argo CD에서 Synced/Progressing으로 남아 실패로 보이지 않는다. 이 실습은 이벤트로 확인했고, 경보 · 정책 검사(예: 머지 전 할당량 대조)는 넣지 않았다
- Kueue: ClusterQueue 2개 · Job 10개 규모. 공정 분배(fair sharing) · TAS · MultiKueue · waitForPodsReady는 쓰지 않았다. 경합 대기 시간은 10초짜리 Job 길이로 정해진 값이다. LocalQueue는 Terraform `kubernetes_manifest`라 Kueue CRD가 있어야 plan이 되고, 드리프트 시험(측정 4)은 Kueue 설치 전이라 LocalQueue는 대상이 아니다
