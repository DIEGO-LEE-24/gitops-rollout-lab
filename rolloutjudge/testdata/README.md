# 시험 자료

- `01~13_*.json`: `kubectl get deployment web -n lab-app -o json` 출력 모양을 본떠 **손으로 만든** 입력이다. 실제 클러스터에서 받은 값이 아니다.
  - kubectl처럼 값이 0인 status 칸(readyReplicas 등)은 뺐다.
  - 기대 판정은 `judge_test.go`의 표에 있다(이유 문구 포함).
- `14_paused_new_spec.json` · `15_paused_complete.json`(2026-12-06 추가 · 손으로 만든 입력): 일시 정지(`spec.paused`)된 배포. 14는 정지 중에 이미지를 바꾼 상태(새 판 0개 · 정지 중에는 새 롤아웃이 시작되지 않고 진행 기한도 검사하지 않음 — Kubernetes 문서 Deployments의 「Pausing and Resuming」 · 「Failed Deployment」 절), 15는 롤아웃이 끝난 뒤 정지만 한 상태. `Progressing` 조건의 `DeploymentPaused` · `Unknown`은 Kubernetes 배포 컨트롤러 소스의 값을 옮긴 것이다(문서에는 없음). 기대 판정은 14 FAILED · 15 READY이고, 이에 맞춰 `judge.go` 판정 순서 2-1이 추가됐다.
- `bad_list.json`(이름 없이 받은 목록) · `bad_service.json`(Deployment 아님): Decode 오류 시험용.
- B 단계에서 받은 실제 출력은 `real_<상황>.json`으로 여기에 더하고, 기대 판정을 시험 표에 추가하면 된다.
- `real_replica_failure_quota.json` · `real_after_quota_raised.json`(2026-12-07 · **실제 출력** · WSL2 단일 노드 k3s v1.37.3 · 절차 `real_capture_quota.sh`): 할당량 `pods=2`인 네임스페이스에 replicas 3 Deployment를 올려 세 번째 파드 생성이 거부된 상태(`ReplicaFailure=True` · `FailedCreate` · `exceeded quota` · 새 판 2/3 · 사용 가능 0 · `Progressing=True`)와, 할당량을 3으로 올린 뒤 끝난 상태. 같은 때의 `kubectl get deploy,rs,pods` · 이벤트는 `real_replica_failure_quota.state.txt`.
  - 받을 때의 판정(이 커밋 시점 `judge.go`): 앞의 것 `PROGRESSING 새 판 2/3 갱신`(종료 2 · 할당량 거부는 이유에 안 나옴 · 진행 기한 600초가 지나야 FAILED) · 뒤의 것 `READY`(종료 0).
  - 2026-12-07 반영: 상태는 PROGRESSING(종료 2) 그대로 두고, 이유에 조건의 거부 메시지를 덧붙인다(`judge.go` 판정 순서 6 · 시험 `createfailure_test.go`). 바로 FAILED로 보지 않은 까닭: 할당량을 올린 뒤 같은 세대에서 3/3으로 끝났고(뒤의 출력), 계속 막히면 진행 기한 초과로 FAILED가 된다. 수정 전후 출력은 `기록/rolloutjudge_failedcreate_20261207.txt`.
- `16_failedcreate_podsecurity.json`(2026-12-07 · **손으로 만든 입력**): 할당량이 아닌 이유(PodSecurity 위반)로 파드 생성이 모두 거부된 상태(새 판 0/2 · `ReplicaFailure=True` · `FailedCreate`). 판정기가 메시지의 `quota` 낱말이 아니라 조건(`FailedCreate`)으로 거부를 알아보는지 확인하는 용도.
- `17_scaled_to_zero_pod_remaining.json`(2026-12-07 · **손으로 만든 입력**): 목표 0(`replicas: 0`)으로 줄였는데 새 판 파드 1개가 아직 남은 상태(전체 1 · 새 판 1 · 사용 가능 1). 이전 판정 순서로는 READY(「새 판 1/0 모두 사용 가능」)였다. 기대 판정 PROGRESSING(`judge.go` 4-1). 기록 `기록/rolloutjudge_scaledzero_20261207.txt`.
