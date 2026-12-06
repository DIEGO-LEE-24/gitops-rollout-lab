# artifacts-pipeline (P2 · 모델 아티팩트 저장 · 승격 · 재사용)

| 역할 | 누가 |
|---|---|
| 설계 · 구현 · 실행 | 개인 실습 · 지원자 지시로 Claude Code가 설계 · 구현 · 실행 |
| 사용자 검토 | 사용자 검토 전 |

## 목적

- 빈칸 「모델 아티팩트 스토리지 구축 없음」을 실제로 도는 파이프라인으로 채운다.
- 모델 · 평가 지표 · 자료 버전 · 실행 정보를 실행 ID별로 저장하고, 확인을 통과한 실행만 「현재 모델」로 승격한다.
- 소비자는 승격된 실행만, 무결성 확인(`artifactcheck`)을 통과했을 때만 쓴다.
- 업로드 중단 · 저장된 모델 손상 · 저장소 파드 재시작 세 장애를 손으로 만들어 동작을 관찰한다.

## 구성

| 부분 | 내용 |
|---|---|
| 저장소 | S3 호환 Versity Gateway `v1.11.0`(posix 백엔드 · 태그 + 다이제스트 고정) + PVC 1Gi(kind 기본 local-path) · 버킷 `ml-artifacts` |
| 이미지 `p2-artifacts:ci` | `python:3.12.16-slim-trixie`(다이제스트 고정) + scikit-learn 1.9.1 · numpy 2.5.5 · scipy 1.18.1 · joblib 1.6.0 · minio-py 7.2.20(S3 SDK) + 저장소 `artifactcheck/`를 CI에서 정적 빌드한 실행 파일 |
| 생산자 Job `app/produce.py` | digits(scikit-learn 패키지 내장 · 내려받기 없음) → StandardScaler + LogisticRegression → `runs/<RUN_ID>/`에 `model.joblib` · `metrics.json`(홀드아웃 25% 정확도) · `data_version.json`(학습 자료 SHA-256) · `run.json` · `manifest.sha256` |
| 승격 | 올린 뒤 저장소 사본을 새 디렉터리로 받아 `artifactcheck` → 0일 때만 `models/current.json`(RUN_ID + 매니페스트 SHA-256)을 맨 마지막에 씀 |
| 소비자 Job `app/consume.py` | 빈 `/work`의 새 파드 → 포인터 → 매니페스트(포인터의 해시와 대조) → 파일 받기 → `artifactcheck` → 0이면 모델을 읽어 고정 입력 18개(`range(0,1797,100)`) 예측 · 모델 체크섬 출력 · 0이 아니면 모델을 읽지 않고 그 종료코드로 끝냄 |
| 점검 파드 `app/s3tool.py` | 버킷 만들기 · 목록 · 포인터 읽기 · 손상 주입 |
| 자체 시험 `app/selftest.py` | 클러스터 없이 디렉터리 저장소로 같은 흐름(CI 이미지 빌드 직후 실행) |
| 실행 | `.github/workflows/p2-artifacts.yml` → `scripts/p2_0_up.sh` ~ `p2_4_restart.sh` · `p2_9_summary.sh` |

저장소 키:

```
runs/<RUN_ID>/model.joblib · metrics.json · data_version.json · run.json · manifest.sha256
models/current.json   {"run_id", "manifest_key", "manifest_sha256", "accuracy", "promoted_at", "previous_run_id"}
```

순서: 결과 파일 → 매니페스트 → 저장소 사본 확인 → 포인터. 포인터는 객체 하나의 PUT이라 읽는 쪽은 이전 값이나 새 값만 본다.

### MinIO 대신 Versity Gateway를 쓴 이유

- 처음 지시는 MinIO 공식 이미지(`minio/minio` · `minio/mc`)였다.
- 2026-12-06 확인: Docker Hub 저장소 API 404, 레지스트리 익명 토큰으로 `minio/minio:latest` · `RELEASE.2025-09-07T16-13-09Z` 매니페스트 401, `minio/mc` 태그 목록 401, quay.io API 401, ghcr.io 403. 당시 확인한 이 경로 · 태그에서는 공식 이미지를 익명으로 받지 못했다(다른 경로 · 인증 사용은 확인하지 않음).
- 그래서 공식 이미지가 있는 Apache-2.0 S3 서버 `versity/versitygw`로 바꿨다. 버킷 · 점검은 `minio/mc` 대신 같은 이미지 안의 S3 SDK(minio-py)로 한다.
- 메타데이터는 sidecar 디렉터리(`/data/meta`)에 둔다(파일 시스템 xattr에 기대지 않음).

## 장애 시나리오

| 이름 | 만드는 방법 | 기대 |
|---|---|---|
| a 업로드 중단 | 생산자 B를 파일 사이 15초 대기로 돌리고 `UPLOADED 2/5` 줄이 보이면 파드 삭제(`--grace-period=1`) · Job은 재시도 없음 | 포인터는 A 그대로 · B는 일부 객체만 있고 매니페스트 없음 · 소비자는 A를 받음 |
| b 모델 손상 | 승격된 A의 `model.joblib` 객체 가운데 16바이트를 뒤집어 같은 키 · 같은 크기로 덮어씀 | 소비자 `artifactcheck` 3(MISMATCH) · 추론 안 함(RESULT 줄 없음) → 생산자 C 재실행 · 승격 → 소비자 정상 |
| c 저장소 재시작 | S3 서버 파드 삭제(PVC 유지) → 새 파드 준비 | 소비자 결과(실행 · 모델 체크섬 · 예측)가 재시작 전과 같음 |

## 결과

GitHub Actions `p2-model-artifacts` #1 · [run 47665813010](https://github.com/DIEGO-LEE-24/gitops-rollout-lab/actions/runs/47665813010) · 커밋 `2fc30cd` · 2026-12-06 15:15:38Z ~ 15:18:18Z(KST 12-07 00:15 ~ 00:18) · success.
값은 실행이 낸 주석에서 옮겼다. 전체: [`../기록/p2_artifacts_ci_20261207.txt`](../기록/p2_artifacts_ci_20261207.txt).

| 단계 | 관찰한 값 |
|---|---|
| 기준선 | 실행 A `run-20261206T151721Z-a` · 홀드아웃 정확도 0.968889 · 저장소 사본 확인 exit 0 → 승격 · 모델 `2de0932f6661…` · 소비자 1 exit 0(A · 체크섬 같음) |
| a 업로드 중단 | 실행 B `run-20261206T151728Z-b` · `UPLOADED 2/5` 직후 파드 삭제 · Job `Failed/BackoffLimitExceeded` · B 객체 2개(`metrics.json` · `model.joblib`) · 매니페스트 없음 · 포인터 A 그대로 · 소비자 2는 A를 받음(체크섬 · 예측이 소비자 1과 같음) |
| b 모델 손상 | A 모델 8137바이트 중 16바이트 뒤집음(`2de0932f…` → `a6ebcd40…`) · 소비자 3 exit **3** · `MISMATCH model.joblib` · RESULT 줄 0개(추론 안 함) → 실행 C `run-20261206T151758Z-c` 정확도 0.98 · 승격(이전 포인터 A) · 소비자 4 exit 0(C · `71ea1ca18173…`) |
| c 저장소 재시작 | 파드 `s3-…-ffs2q` 삭제 → `s3-…-g4m8m` 준비 · 같은 PV · 소비자 5 exit 0 · 실행 · 모델 체크섬 · 예측 모두 소비자 4와 같음 |

- 전체 실행 2분 40초(runs API 기준). 장애 단계 P2-a ~ P2-c는 15:17:28 ~ 15:18:12.
- A와 C의 고정 입력 18개 예측은 같았다. 두 실행은 RUN_ID와 모델 체크섬으로 구분된다.

## 한계

- kind 단일 노드 · 저장소 복제 1개. 노드 · 디스크 장애, 여러 소비자 동시 읽기는 다루지 않는다.
- 작은 CPU 모델(digits · 로지스틱 회귀). 큰 모델의 멀티파트 업로드 · 속도는 재지 않았다.
- 장애는 손으로 만든 것(파드 삭제 · 바이트 덮어쓰기 · 파드 삭제)이다.
- 포인터 자체의 진위(서명)는 확인하지 않는다. 포인터 → 매니페스트 해시 → 파일 해시 사슬이라, 포인터와 매니페스트를 함께 바꾸면 잡지 못한다.
- `joblib`(pickle)은 확인을 통과한 파일만 연다. 확인 기준은 같은 저장소의 매니페스트다.
- 중단된 실행의 남은 객체는 지우지 않는다(정리 작업 없음).
