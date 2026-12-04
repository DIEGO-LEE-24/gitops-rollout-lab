# gitops-rollout-lab

배포가 정말 끝났는지 판정하는 작은 Go CLI(`rolloutjudge`)와, 그 판정으로 Argo CD 자동 복구를 확인하는 개인 실습.

- `rolloutjudge/` — `kubectl get deployment NAME -o json` 출력 → `READY`(0) · `PROGRESSING`(2) · `FAILED`(3). 표준 라이브러리만 사용.
- `gitops/` — 일회용 kind 클러스터(노드 1) · Terraform(네임스페이스 1) · Argo CD Application(Deployment 1) · 클러스터 안 git 서버.
- `scripts/` — 실행과 기록(b0 점검 · b1 클러스터 · b2 Terraform · b3 Argo CD · b4 복구 관찰 · b9 삭제).
- `tools/grade.py` — 시험 · 소유 범위 · 관찰 증거를 한 장으로.
- `기록/` — 실행 로그 · CSV · 채점 결과.

## 역할 구분
| 부분 | 작성 |
|---|---|
| `rolloutjudge/judge.go` · `decode.go` · `gitops/terraform/main.tf` · Application의 `syncPolicy` | 사용자(현재 비어 있음) |
| CLI 입출력 · 자료형 · 시험 · 시험 자료 · kind/git 서버/앱 매니페스트 · 스크립트 · 채점 | Claude Code로 준비 |

## 상태
- 2026-12-04 틀만 준비. Go · Terraform · kind가 설치되지 않아 **아무것도 실행하지 않았다**(시험도 아직 안 돌림).
- 설계: `설계_한장.md` · 실행 순서: `직접실행_안내.md` · 필요한 설치: `내려받기_필요목록.md`.
