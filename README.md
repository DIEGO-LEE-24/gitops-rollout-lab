# gitops-rollout-lab

| 역할 | 누가 |
|---|---|
| 설계 · 구현 · 실행 | Claude Code(사용자 지시) |
| 사용자 검토 일시 | (빈칸) |

배포가 정말 끝났는지 판정하는 작은 Go CLI(`rolloutjudge`)와, 그 판정으로 Argo CD 자동 복구를 확인하는 개인 실습.

- `rolloutjudge/` — `kubectl get deployment NAME -o json` 출력 → `READY`(0) · `PROGRESSING`(2) · `FAILED`(3). 표준 라이브러리만 사용.
- `artifactcheck/` — 실행 ID별 결과 파일 ↔ 기대 SHA-256(`sha256sum` 형식) 대조 → 정상(0) · 누락(2) · 불일치(3). 표준 라이브러리만 사용. 예제 3개와 실제 출력은 `artifactcheck/README.md`.
- `gitops/` — 일회용 kind 클러스터(노드 1) · Terraform(네임스페이스 1) · Argo CD Application(Deployment 1) · 클러스터 안 git 서버.
- `scripts/` — 실행과 기록(b0 점검 · b1 클러스터 · b2 Terraform · b3 Argo CD · b4 복구 관찰 · b9 삭제).
- `tools/grade.py` — 시험 · 소유 범위 · 관찰 증거를 한 장으로.
- `기록/` — 실행 로그 · CSV · 채점 결과.

## 역할 구분
| 부분 | 작성 |
|---|---|
| `rolloutjudge/judge.go` · `decode.go` · `gitops/terraform/main.tf` · Application의 `syncPolicy` | Claude Code 구현 · 사용자 검토 예정(12-04 사용자 결정 「핵심 코드는 Claude가 짜고 사용자가 검토」 · 처음에는 사용자 몫으로 비워 둔 칸) |
| CLI 입출력 · 자료형 · 시험 · 시험 자료 · kind/git 서버/앱 매니페스트 · 스크립트 · 채점 | Claude Code로 준비 |
| `artifactcheck/` 전체(코드 · 시험 76개 · 예제) | Claude Code 구현 · 사용자 검토 예정(12-04 diego-01 요청 · GPT 상담 3순위 · 커밋 f435852) |

## 상태
- 2026-12-04 22:50 비운 상태에서 시험 32개 중 빨강 27 · 초록 5(기록/채점_20261204_225032.md) → 구현 뒤 32/32 초록(시험은 고치지 않음). B 실행 결과는 기록/ 참고.
- 2026-12-04 23:33 `artifactcheck` 시험 76개 통과(기록/artifactcheck_test_20261204_233348.log) · 예제 3개 종료코드 0 · 2 · 3.
- 2026-12-06 04:06~04:14(KST) C 실행(GitHub Actions · `observe/`): 경보 발화 · 전달 · 해결과 자동 복구 반복 측정. 기본 재시도 대기에서 장애 5회 연속 시 파드 준비 4.72 · 1.66 · 2.44 · 14.97 · 50.50초, 10초 넘은 4 · 5회차만 경보가 클러스터 안 웹훅에 도착(firing · resolved). 대기 2초 고정 20회는 실패 0 · 중앙값 1.79초. 요약 `기록/ci_c1_20261206.txt` · 원자료 `기록/c2_20261205_190922.*`.
- 사용자 검토 순서: `검토_순서_한장.md`.
- 설계: `설계_한장.md` · 실행 순서: `직접실행_안내.md` · 필요한 설치: `내려받기_필요목록.md`.
