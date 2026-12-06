# 시험 자료 (Claude Code로 준비)

- `01~13_*.json`: `kubectl get deployment web -n lab-app -o json` 출력 모양을 본떠 **손으로 만든** 입력이다. 실제 클러스터에서 받은 값이 아니다.
  - kubectl처럼 값이 0인 status 칸(readyReplicas 등)은 뺐다.
  - 기대 판정은 `judge_test.go`의 표에 있다(이유 문구 포함).
- `14_paused_new_spec.json` · `15_paused_complete.json`(2026-12-06 Claude Code 작성 · 손으로 만든 입력): 일시 정지(`spec.paused`)된 배포. 14는 정지 중에 이미지를 바꾼 상태(새 판 0개 · 정지 중에는 새 롤아웃이 시작되지 않고 진행 기한도 검사하지 않음 — Kubernetes 문서 Deployments의 「Pausing and Resuming」 · 「Failed Deployment」 절), 15는 롤아웃이 끝난 뒤 정지만 한 상태. `Progressing` 조건의 `DeploymentPaused` · `Unknown`은 Kubernetes 배포 컨트롤러 소스의 값을 옮긴 것이다(문서에는 없음). 기대 판정(14 FAILED · 15 READY)과 판정 수정(`judge.go` 2-1)도 Claude Code가 했다(사용자 검토 전).
- `bad_list.json`(이름 없이 받은 목록) · `bad_service.json`(Deployment 아님): Decode 오류 시험용.
- B 단계에서 받은 실제 출력은 `real_<상황>.json`으로 여기에 더하고, 기대 판정을 시험 표에 추가하면 된다(사용자 몫).
