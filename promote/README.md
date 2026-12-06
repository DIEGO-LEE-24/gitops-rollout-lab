# P1 · 실제 판 승격을 GitOps로

| 역할 | 누가 |
|---|---|
| 설계 · 구현 · 실행 | 개인 실습 · 지원자 지시로 Claude Code가 설계 · 구현 · 실행 · 사용자 검토 전 |
| 사용자 검토 일시 | (빈칸) |

## 목적
- 복제 수 자동 복구(B)를 넘어 **판 승격 · 실패 판정 · 되돌리기**를 Git 커밋으로 보이는 것(변경 감지를 기다리지 않도록 push 직후 refresh=hard 주석 · 기록의 시각은 이 조건의 1회 첫 관찰값)
- 「응답이 온다」와 「새 판이 준비됐다」를 구분하는 것: 불량판 동안 옛 판이 답해도 성공으로 세지 않음

## 구성
| 부분 | 파일 | 소유 |
|---|---|---|
| 검증 서비스(Go 표준 라이브러리) · `/version` · `/healthz` · 클라이언트 모드 `-get` | `app/main.go` · `app/main_test.go` · `app/Dockerfile`(scratch) | 이미지 빌드는 러너 · `kind load`(레지스트리 없음) |
| Deployment(복제 2 · `progressDeadlineSeconds: 30` · `maxUnavailable: 0`) · Service | `k8s/` → 클러스터 안 git 서버 `promote.git` | Argo CD |
| AppProject `promote`(허용 자원 Deployment · Service뿐) · Application `verify` | `argocd/` | kubectl(부트스트랩) |
| 네임스페이스 · ResourceQuota · ServiceAccount · Role · RoleBinding | `../gitops/terraform/main.tf` · `p1_quota_rbac.tf` | Terraform |
| 확인 파드(다른 네임스페이스에서 Service 주소로 `/version` 요청) | `probe.yaml` | 시험 도구 |
| 실행 순서 | `../scripts/p1_*.sh` · `../.github/workflows/p1-promote.yml` | GitHub Actions |

- v1 = 정상판 · v2 = `/healthz`가 항상 503인 불량판. 판과 불량 여부는 빌드 때 실행 파일에 박음(`-ldflags -X`) → 승격 커밋은 이미지 태그 한 줄만 바꿈
- Git webhook 대신 push 직후 Application에 `argocd.argoproj.io/refresh=hard` 주석

## 장애 시나리오
1. Terraform 드리프트: kubectl로 할당량 `pods` 6 → 20 → `terraform plan -detailed-exitcode` 2 → `apply` → plan 0
2. 정상(v1) 배포 → rolloutjudge READY · `/version` = v1
3. v2 승격 커밋 → Argo CD 동기화 → 새 파드가 준비되지 않음 → rolloutjudge PROGRESSING → 진행 기한 뒤 FAILED(종료코드 3)
   - 이때 `/version`은 v1(옛 파드가 계속 받음) — v2 성공으로 세지 않음 · Ready 파드의 실제 이미지로 대조
4. 클러스터 안 Git에서 v2 커밋을 `git revert` → Argo CD 동기화 → rolloutjudge READY · `/version` = v1

## 결과 표
GitHub Actions [run 47665221550](https://github.com/DIEGO-LEE-24/gitops-rollout-lab/actions/runs/47665221550) · 커밋 d180d53 · 2026-12-06T15:09:59Z ~ 15:12:42Z · success. 요약 `../기록/p1_promote_ci_20261207.txt`.

| 단계 | Git SHA(promote.git) | Argo 동기화 revision | Ready 파드 이미지 | `/version`(10회) | rolloutjudge | 시각(UTC) |
|---|---|---|---|---|---|---|
| 정상(v1) | 4c12cc2 | 4c12cc2 | promote-verify:v1×2 | v1×10 | READY(0) | 15:11:57Z |
| 실패(v2) | 3a02945 | 3a02945 | promote-verify:v1×2 (준비 안 됨: v2×1) | v1×10 — 옛 v1 응답 · v2 성공 아님 | FAILED(3) | 15:12:30Z |
| 복구(revert) | c3d17ab | c3d17ab | promote-verify:v1×2 | v1×10 | READY(0) | 15:12:34Z |

- Terraform plan 종료코드: apply 직후 0 → 드리프트 뒤 2 → apply 뒤 0 · 차이 `~ "pods" = "20" -> "6"`
- RBAC(`auth can-i` · SA verify): lab-app 파드 · 서비스 읽기 yes · 파드 삭제 · Secret 읽기 · kube-system 파드 no
- 실패 경과: push → Argo 동기화 +2.9초 → PROGRESSING +3.2초 → FAILED +32.6초(`ProgressDeadlineExceeded`) · Argo CD health Degraded
- 복구 경과: revert push → Argo 동기화 +2.8초 → READY +3.2초 · Argo CD Healthy

## 한계
- kind 단일 노드 · 손으로 만든 작은 서비스 · 1회 실행(반복 측정 아님)
- 「첫 관찰」 시각은 1초 쉬는 관찰 루프 기준이라 실제 전환보다 늦을 수 있음
- Git webhook · 이미지 레지스트리 · 서명 검증 없음(refresh 주석 · `kind load`로 대신함)
- docker 이미지 ID와 파드 imageID는 값이 다르게 찍힘 — 같은 이미지인지 digest 대조는 하지 않음(Ready 파드 판 구분은 태그 · `/version`으로 함)
