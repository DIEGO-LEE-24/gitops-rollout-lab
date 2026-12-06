# gitops-rollout-lab

| 역할 | 누가 |
|---|---|
| 설계 · 구현 · 실행 | Claude Code(사용자 지시) |
| 사용자 검토 일시 | (빈칸) |

배포가 정말 끝났는지 판정하는 작은 Go CLI(`rolloutjudge`)와, 그 판정으로 Argo CD 자동 복구를 확인하는 개인 실습.

- `rolloutjudge/` — `kubectl get deployment NAME -o json` 출력 → `READY`(0) · `PROGRESSING`(2) · `FAILED`(3). 표준 라이브러리만 사용.
- `artifactcheck/` — 실행 ID별 결과 파일 ↔ 기대 SHA-256(`sha256sum` 형식) 대조 → 정상(0) · 누락(2) · 불일치(3). 표준 라이브러리만 사용. 예제 3개와 실제 출력은 `artifactcheck/README.md`.
- `gitops/` — 일회용 kind 클러스터(노드 1) · Terraform(네임스페이스 1) · Argo CD Application(Deployment 1) · 클러스터 안 git 서버.
- `promote/` — P1 실제 판 승격: Go 검증 서비스 v1 → 불량 v2 승격 → 실패 판정 → `git revert` 복구를 Argo CD로 · Terraform 할당량 드리프트 복구(plan 2 → apply → 0) · 서비스 계정 권한 확인(`kubectl auth can-i`)(`promote/README.md`).
- `artifacts-pipeline/` — P2 모델 아티팩트 저장 · 승격 · 재사용: S3 호환 저장소(Versity Gateway · PVC)에 모델 · 평가 · 데이터 해시 · 매니페스트를 올리고 `artifactcheck` 통과 뒤에만 포인터 승격 · 업로드 중단 · 손상 · 저장소 재시작 시험(`artifacts-pipeline/README.md`).
- `nixos-host/` — P3 NixOS 검증 호스트 선언 관리: 설정 A → 고장 B → 세대 롤백 A를 NixOS VM 시험으로(`nixos-host/README.md`).
- `scripts/` — 실행과 기록(b0 점검 · b1 클러스터 · b2 Terraform · b3 Argo CD · b4 복구 관찰 · b9 삭제).
- `tools/grade.py` — 시험 · 소유 범위 · 관찰 증거를 한 장으로.
- `기록/` — 실행 로그 · CSV · 채점 결과.

## 역할 구분
| 부분 | 작성 |
|---|---|
| `rolloutjudge/judge.go` · `decode.go` · `gitops/terraform/main.tf` · Application의 `syncPolicy` | Claude Code 구현 · 사용자 검토 예정(처음에는 사용자 몫으로 비워 두었다가 12-04에 Claude Code 구현 · 사용자 검토로 바꿈) |
| CLI 입출력 · 자료형 · 시험 · 시험 자료 · kind/git 서버/앱 매니페스트 · 스크립트 · 채점 | Claude Code로 준비 |
| `artifactcheck/` 전체(코드 · 시험 76개 · 예제) | Claude Code 구현 · 사용자 검토 예정(커밋 f435852) |

## 상태
- 2026-12-04 22:50 비운 상태에서 시험 32개 중 빨강 27 · 초록 5(기록/채점_20261204_225032.md) → 구현 뒤 32/32 초록(시험은 고치지 않음). B 실행 결과는 기록/ 참고.
- 2026-12-04 23:33 `artifactcheck` 시험 76개 통과(기록/artifactcheck_test_20261204_233348.log) · 예제 3개 종료코드 0 · 2 · 3.
- 2026-12-06 04:06~04:14(KST) C 실행(GitHub Actions · `observe/`): 경보 발화 · 전달 · 해결과 자동 복구 반복 측정. 기본 재시도 대기에서 장애 5회 연속 시 파드 준비 4.72 · 1.66 · 2.44 · 14.97 · 50.50초, 10초 넘은 4 · 5회차만 경보가 클러스터 안 웹훅에 도착(firing · resolved). 대기 2초 고정 20회는 실패 0 · 중앙값 1.79초. 요약 `기록/ci_c1_20261206.txt` · 원자료 `기록/c2_20261205_190922.*`.
- 2026-12-07 00:09~00:12(KST) P1 실행(GitHub Actions run 47665221550 · `.github/workflows/p1-promote.yml`): Terraform plan 0 → 드리프트 뒤 2 → apply 뒤 0 · v2 승격 뒤 rolloutjudge PROGRESSING → FAILED(3)(그동안 `/version`은 옛 v1 응답 · v2 성공으로 세지 않음) · `git revert` 뒤 READY(0). 요약 `기록/p1_promote_ci_20261207.txt`.
- 2026-12-07 00:15~00:18(KST) P2 실행(run 47665813010 · `p2-artifacts.yml`): 기준선 정확도 0.968889 · 업로드 중단 실행은 승격 안 됨(포인터 그대로) · 승격된 모델 16바이트 손상 → 소비 Job artifactcheck 종료 3 · 추론 0건 → 재생산 C 승격 · 저장소 파드 재시작 뒤 같은 PV · 같은 예측. 요약 `기록/p2_artifacts_ci_20261207.txt`.
- 2026-12-07 00:11~00:12(KST) P3 실행(run 47665348883 · `p3-nixos.yml`): A(1세대 · 서비스 active · 점검 ok) → B(2세대 · switch 종료 4 · 서비스 failed · curl rc 7) → `nix-env --rollback` → A(같은 시스템 경로 · active · ok). 요약 `기록/p3_nixos_ci_20261207.txt`.
- 사용자 검토 순서: `검토_순서_한장.md`.
- 설계: `설계_한장.md` · 실행 순서: `직접실행_안내.md` · 필요한 설치: `내려받기_필요목록.md`.
