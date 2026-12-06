# search-cluster (P4 · 검색 클러스터 운영)

| 항목 | 내용 |
|---|---|
| 성격 | 개인 실습 |

## 목적

- OpenSearch 3노드 클러스터를 세우고 운영 절차 네 가지를 실제로 돌려 값으로 남긴다: 대량 적재 · 검색 중 노드 손실 · 순차 재시작 · 스냅숏 복원.
- 「클러스터가 다시 green이 됐다」만 보지 않고, 그동안 들어온 검색 요청이 몇 건 성공 · 실패했는지와 문서 수 · 표본 질의 결과가 같은지를 함께 본다.
- 모든 단계는 GitHub Actions 일회용 러너의 kind 클러스터에서 한 번에 돈다(`.github/workflows/p4-search.yml`).

## 구성

| 부분 | 내용 |
|---|---|
| 클러스터 | kind v0.33.0 · 제어 노드 1 + 작업 노드 3(kubelet v1.37.0) · 러너에서 NodePort로 접근(`k8s/kind.yaml`) |
| 이미지 `p4-opensearch:3.10.1-s3` | 공식 `opensearchproject/opensearch:3.10.1`(목록 다이제스트 고정) + `repository-s3` 플러그인 + 시작 스크립트(S3 자격 증명을 키스토어에 넣음) · CI에서 빌드해 `kind load`(`image/`) |
| OpenSearch | StatefulSet 3복제 · 모든 노드가 모든 역할 · 파드 반친화(required, 노드 이름 기준) → 작업 노드마다 1개 · PDB `maxUnavailable: 1` · 힙 512m · PVC 2Gi(local-path) · 보안 플러그인 끔(`k8s/opensearch.yaml`) |
| 색인 | 템플릿 `p4-events*` → 주 샤드 3 · 복제 1 · 매핑 고정(strict)(`opensearch/index-template.json`) |
| 합성 자료 | 문서 200,000건 · 시드 고정(같은 시드 = 같은 바이트) · 서비스 20 · 수준 INFO/WARN/ERROR · 상태 코드 · 지연(ms) · 메시지 낱말 |
| 스냅숏 저장소 | P2의 S3 호환 저장소(Versity Gateway v1.11.0 · `../artifacts-pipeline/k8s/storage.yaml`)를 네임스페이스만 바꿔 그대로 사용 · 버킷 `p4-snapshots` |
| 도구 `tools/p4tool.py` | 파이썬 표준 라이브러리만: 자료 생성 · `_bulk` 적재 · 검색 루프(5회/초 · 요청마다 CSV 한 줄) · 상태 감시(0.5초) · 요약 · 표본 질의 체크섬 · 단위 시험 `tools/test_p4tool.py` |
| 실행 | `scripts/p4_0_up.sh` ~ `p4_4_snapshot.sh` · `p4_9_summary.sh`(요약 · 진단) |

## 시나리오

| 이름 | 하는 일 | 보는 값 |
|---|---|---|
| 1 적재 | 템플릿 등록 → 색인 생성 → 5,000건씩 `_bulk` | 문서 수 · 적재 시간 · 저장 크기 · `_cat/shards` 배치 |
| 2 노드 손실 | 검색 루프 · 상태 감시를 돌리며, 주 샤드를 가진 노드(선출된 cluster manager 제외) 파드를 `kubectl delete pod` | 상태 전이와 시각 · green 복귀 초 · 검색 성공 · 실패 · 문서 수 전후 |
| 3 순차 재시작 | 노드마다 `cluster.routing.allocation.enable=primaries` → `_flush` → 축출(eviction API) → 새 파드 Ready · 합류 → `all` → green. cluster manager는 마지막 | 노드별 초 · 절차 전체의 검색 오류 · 첫 축출 직후 다른 파드 축출(dry-run)이 PDB에 막히는지 |
| 4 스냅숏 복원 | S3 저장소 등록 · 확인 → 스냅숏 → 색인 삭제(운영자 실수 흉내) → 복원 | 스냅숏 · 복원 시간 · 문서 수 · 표본 질의 5개 결과 체크섬이 같은지 |

## 실행 결과

GitHub Actions `p4-search-cluster` #4 · [run 47675095724](https://github.com/DIEGO-LEE-24/gitops-rollout-lab/actions/runs/47675095724) · 커밋 `9ef3214` · 2026-12-06 16:46:43Z ~ 16:54:06Z(KST 12-07 01:46 ~ 01:54) · success.
값은 실행이 낸 주석과 기록 가지 `ci-records/p4-47675095724-1`(results.env · CSV · 상태 사진)에서 옮겼다. 요약: [`../기록/p4_search_ci_20261207.txt`](../기록/p4_search_ci_20261207.txt).

| 단계 | 관찰한 값 |
|---|---|
| 클러스터 | kind 노드 4개(제어 1 · 작업 3) · OpenSearch 3.10.1 · 세 노드 모두 역할 `dimr` · 힙 512mb · 파드 3개가 서로 다른 작업 노드 · repository-s3 노드 3개 · apply부터 3노드 Ready 53.8초 · green 56.7초 · PDB `disruptionsAllowed=1` |
| 1 적재 | 200,000건(5,000건 × 40조각) · 실패 0 · 18.45초(10,842.5건/초) · `_count` 200000 · 적재 직후 store.size 43,912,145B(41.9MiB) · pri.store.size 21,989,975B(21.0MiB) · 샤드 `0p@opensearch-1 0r@opensearch-2 1p@opensearch-2 1r@opensearch-0 2p@opensearch-0 2r@opensearch-1`(노드마다 2개) |
| 2 노드 손실 | 16:51:35.682Z `opensearch-1` 파드 삭제(이 노드 샤드 0p · 2r · cluster manager는 opensearch-0) · green → yellow +0.55초(노드 2) → green +27.55초(노드 3) · 새 파드 Ready 27.0초 · 합류 27.2초 · yellow 동안 미할당 2 · 지연 미할당 2 · 같은 작업 노드 · 같은 PVC로 복귀 · 검색 238건(5.02회/초) 성공 238 · 실패 0 · 지연 p50 17.3ms · p95 50.9ms · 최대 375.0ms · 문서 수 200000 → 200000 |
| 3 순차 재시작 | 순서 opensearch-1 → opensearch-2 → opensearch-0(선출된 cluster manager 마지막) · 노드별 25.9 · 27.9 · 26.1초(새 파드 Ready 23.6 · 26.0 · 24.0초 · `all` → green 1.7 · 1.5 · 1.5초) · 첫 축출 직후 opensearch-2 축출(dry-run) → `TooManyRequests: Cannot evict pod as it would violate the pod's disruption budget.` · 절차 80.7초(16:52:18.846Z 시작 → 마지막 green · 실행 기록 요약 줄 끝 시각 16:53:45.101Z는 그 뒤 5초 대기와 감시 정리를 마친 기록 시각) · 검색 404건 성공 404 · 실패 0 · p95 49.3ms · 상태 감시 182회 응답 오류 0 · cluster manager opensearch-0 → opensearch-1 · 문서 수 200000 → 200000 |
| 4 스냅숏 복원 | 저장소 `_verify` 노드 3개 · snap-1 `SUCCESS`(서버 601ms · 샤드 3/3 · 파일 93개 22,011,903B · 버킷 객체 88개 22,037,169B) → `DELETE /p4-events` 뒤 `_count` HTTP 404 → 복원 응답 0.8초 · green 2.2초 · 문서 수 200000 → 200000 · 표본 질의 5개 체크섬 `98513c2cb0d8…` 복원 전후 같음 |

- 전체 실행 7분 23초(runs API). 단계(jobs API): 이미지 빌드 35초 · P4-0 3분 11초(그중 작업 노드 3대 이미지 적재 73.0초) · P4-1 23초 · P4-2 48초 · P4-3 92초 · P4-4 6초.
- 두 장애 모두 green 복귀 시간의 대부분은 새 파드가 뜨는 시간(23.6 ~ 27.0초)이었다. green까지 남은 시간은 노드 손실 때 합류 뒤 0.35초(27.2 → 27.55초), 순차 재시작 때 `all` 설정 뒤 1.5 ~ 1.7초. 노드가 지연 할당 시간(`index.unassigned.node_left.delayed_timeout` · 기본 1분 · 바꾸지 않음) 안에 같은 데이터로 돌아와 복제본을 다른 노드에 새로 만들지 않았다(지연 미할당 2).
- 검색 실패 0건은 이 조건(정상 종료 신호 · 복제본 1 · 5회/초)의 한 번 값이다.
- 앞선 실행(run 47673995110 · 커밋 `5df1cda` · CSV 읽기 보강 전 판 · 기록 가지 `ci-records/p4-47673995110-1`)도 모든 단계 성공: 노드 손실 green 복귀 32.08초 · 순차 재시작 100.1초 · 검색 실패 0 · 표본 체크섬 같은 값(시드 고정 자료).

## 한계

- 러너 한 대 위의 kind다. 「작업 노드 3대」는 같은 VM의 컨테이너라 CPU · 메모리 · 디스크를 같이 쓴다. 실제 노드 · 디스크 · 네트워크가 따로 망가지는 장애가 아니다.
- 보안 플러그인을 껐다(TLS · 인증 · 권한 없음). S3 연결도 클러스터 안 http다.
- 합성 자료 200,000건(주 샤드 약 7MB씩)이라 샤드 크기 · 병합 · 힙 압박 · 복구 대역폭 문제는 드러나지 않는다. 그래서 복구 시간이 파드 재시작 시간에 좌우됐다.
- 노드 손실은 `kubectl delete pod`(정상 종료)다. 프로세스 강제 종료 · 노드 전원 차단 · 네트워크 분할 · 지연 할당 시간을 넘는 장기 이탈은 다루지 않았다.
- 검색 루프는 러너에서 NodePort(kube-proxy)로 보낸 5회/초 · 제한 3초 요청이다. 실제 사용자 부하 · 연결 재사용과 다르다.
- 상태 감시 간격이 0.5초라 전이 시각은 최대 0.5초 늦게 찍힐 수 있다. cluster manager 재선출 시간은 따로 재지 않았다.
- 순차 재시작은 같은 이미지로 다시 띄운 것뿐이다(판 올림 · 설정 변경 없음).
- 스냅숏 저장소가 같은 클러스터 안 S3 호환 서버(복제 1)다. 클러스터 전체 손실 대비 · 다른 클러스터로 복원 · 증분 스냅숏 여러 개는 다루지 않았다.
- 세 노드가 디스크 하나를 같이 써서 디스크 워터마크를 비율 대신 남은 용량 절대값(3gb · 2gb · 1gb)으로 바꿨다.
- 공식 이미지의 플러그인 27개를 그대로 두었다(쓰지 않는 플러그인 제거 안 함 · 이미지 1,737MB).
- 표의 값은 1회 실행 값이다(앞선 실행 1회와 견준 것뿐 · 반복 측정 아님).
