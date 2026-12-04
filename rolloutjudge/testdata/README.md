# 시험 자료 (Claude Code로 준비)

- `01~13_*.json`: `kubectl get deployment web -n lab-app -o json` 출력 모양을 본떠 **손으로 만든** 입력이다. 실제 클러스터에서 받은 값이 아니다.
  - kubectl처럼 값이 0인 status 칸(readyReplicas 등)은 뺐다.
  - 기대 판정은 `judge_test.go`의 표에 있다(이유 문구 포함).
- `bad_list.json`(이름 없이 받은 목록) · `bad_service.json`(Deployment 아님): Decode 오류 시험용.
- B 단계에서 받은 실제 출력은 `real_<상황>.json`으로 여기에 더하고, 기대 판정을 시험 표에 추가하면 된다(사용자 몫).
