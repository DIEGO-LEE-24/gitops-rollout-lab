# gitops-rollout-lab

배포가 정말 끝났는지 판정하는 작은 Go CLI(`rolloutjudge`)와, 그 판정으로 Argo CD 자동 복구를 확인하는 개인 실습.

- `rolloutjudge/` — `kubectl get deployment NAME -o json` 출력 → `READY`(0) · `PROGRESSING`(2) · `FAILED`(3). 표준 라이브러리만 사용.
- `artifactcheck/` — 실행 ID별 결과 파일 ↔ 기대 SHA-256(`sha256sum` 형식) 대조 → 정상(0) · 누락(2) · 불일치(3). 표준 라이브러리만 사용. 예제 3개와 실제 출력은 `artifactcheck/README.md`.
- `gitops/` — 일회용 kind 클러스터(노드 1) · Terraform(네임스페이스 1) · Argo CD Application(Deployment 1) · 클러스터 안 git 서버.
- `promote/` — P1 실제 판 승격: Go 검증 서비스 v1 → 불량 v2 승격 → 실패 판정 → `git revert` 복구를 Argo CD로 · Terraform 할당량 드리프트 복구(plan 2 → apply → 0) · 서비스 계정 권한 확인(`kubectl auth can-i`)(`promote/README.md`).
- `artifacts-pipeline/` — P2 모델 아티팩트 저장 · 승격 · 재사용: S3 호환 저장소(Versity Gateway · PVC)에 모델 · 평가 · 데이터 해시 · 매니페스트를 올리고 `artifactcheck` 통과 뒤에만 포인터 승격 · 업로드 중단 · 손상 · 저장소 재시작 시험(`artifacts-pipeline/README.md`).
- `nixos-host/` — P3 NixOS 검증 호스트 선언 관리: 설정 A → 고장 B → 세대 롤백 A를 NixOS VM 시험으로(`nixos-host/README.md`).
- `experiment-launch/` — P6 실험 착수 자동화: 실험 명세(폴더 하나)를 커밋 → `terraform apply`가 네임스페이스 · 할당량 · 권한을 만들고 → push 뒤 Argo CD ApplicationSet이 Job을 올리는 경로를 kind 3노드(가짜 GPU 확장 자원 4개)에서 재고, 할당량 · taint 가드레일과 Kueue(v0.20.9) GPU 경합 · 빌리기 · 되찾기 · 우선순위 선점을 1회 실행으로 확인(`experiment-launch/README.md`).
- `search-cluster/` — P4 검색 클러스터 운영: kind 작업 노드 3대에 OpenSearch 3노드(복제본 1 · PDB)를 올리고, 검색을 계속 보내면서 OpenSearch 파드 삭제(노드 손실 가정) · 순차 재시작 · S3 호환 저장소 스냅숏 → 인덱스 삭제 → 복원을 1회 실행으로 확인(`search-cluster/README.md`).
- `hybrid-vpn/` — P5 온프레미스 ↔ 클라우드 사이트 간 VPN: 도커 망으로 만든 온프레미스(서비스 · 게이트웨이)와 kind 클러스터를 WireGuard로 잇고, 양방향 연결 · WAN 캡처의 평문 표지 0회 · 출발 대역 방화벽 · 터널 장애와 복구 · 키 교체 · MTU를 1회 실행으로 확인(`hybrid-vpn/README.md`).
- `gpu-wsl/` — P7 실제 GPU 1개(RTX 3060 Laptop · WSL2 k3s 단일 노드)에 NVIDIA device plugin: CUDA Job 실행 · plugin 정지 → 새 GPU 파드 Pending → 복구 뒤 같은 파드 완료 · time-slicing 슬롯 1 ↔ 2 대조(`gpu-wsl/README.md`).
- `scripts/` — 실행과 기록(b0 점검 · b1 클러스터 · b2 Terraform · b3 Argo CD · b4 복구 관찰 · b9 삭제).
- `tools/grade.py` — 시험 · 소유 범위 · 관찰 증거를 한 장으로.
- `기록/` — 실행 로그 · CSV · 채점 결과.

## 상태
- 2026-12-04 22:50 비운 상태에서 시험 32개 중 빨강 27 · 초록 5(기록/채점_20261204_225032.md) → 구현 뒤 32/32 초록(시험은 고치지 않음). B 실행 결과는 기록/ 참고.
- 2026-12-07 18:24(KST) `rolloutjudge` 시험 전체 34개 통과(12-04의 32개 + 12-06 일시 정지 판정 2개 · 판정 15 · 해석 8 · 명령행 11 · 기록/rolloutjudge_test_20261207.txt · 커밋 63c80ea 기준).
- 2026-12-07 22:57(KST) `rolloutjudge` 파드 생성 거부 표시: 실제 k3s 할당량 거부 출력에서 이유가 `새 판 2/3 갱신`뿐이던 것을, 상태(PROGRESSING · 종료 2)는 그대로 두고 조건의 거부 메시지(`exceeded quota …`)를 덧붙이도록 수정 · 새 시험 7개는 수정 전 실패 2 → 수정 뒤 시험 전체 41개 통과(판정 15 · 생성 거부 표시 7 · 해석 8 · 명령행 11) · 기록/rolloutjudge_failedcreate_20261207.txt.
- 2026-12-07 23:06(KST) `rolloutjudge` 「목표 0인데 파드가 남음」: 이전 순서로는 READY(「새 판 1/0 모두 사용 가능」)였던 입력을 PROGRESSING(원하는 수보다 파드가 많음)으로 · 새 시험 1개 수정 전 실패 → 시험 전체 42개 통과(판정 16 · 생성 거부 표시 7 · 해석 8 · 명령행 11) · 기록/rolloutjudge_scaledzero_20261207.txt.
- 2026-12-04 23:33 `artifactcheck` 시험 76개 통과(기록/artifactcheck_test_20261204_233348.log) · 예제 3개 종료코드 0 · 2 · 3.
- 2026-12-06 04:06~04:14(KST) C 실행(GitHub Actions · `observe/`): 경보 발화 · 전달 · 해결과 자동 복구 반복 측정. 기본 재시도 대기에서 장애 5회 연속 시 파드 준비 4.72 · 1.66 · 2.44 · 14.97 · 50.50초, 10초 넘은 4 · 5회차만 경보가 클러스터 안 웹훅에 도착(firing · resolved). 대기 2초 고정 20회는 실패 0 · 중앙값 1.79초. 요약 `기록/ci_c1_20261206.txt` · 원자료 `기록/c2_20261205_190922.*`.
- 2026-12-07 00:09~00:12(KST) P1 실행(GitHub Actions run 47665221550 · `.github/workflows/p1-promote.yml`): Terraform plan 0 → 드리프트 뒤 2 → apply 뒤 0 · v2 승격 뒤 rolloutjudge PROGRESSING → FAILED(3)(그동안 `/version`은 옛 v1 응답 · v2 성공으로 세지 않음) · `git revert` 뒤 READY(0). 요약 `기록/p1_promote_ci_20261207.txt`.
- 2026-12-07 00:15~00:18(KST) P2 실행(run 47665813010 · `p2-artifacts.yml`): 기준선 정확도 0.968889 · 업로드 중단 실행은 승격 안 됨(포인터 그대로) · 승격된 모델 16바이트 손상 → 소비 Job artifactcheck 종료 3 · 추론 0건 → 재생산 C 승격 · 저장소 파드 재시작 뒤 같은 PV · 같은 예측. 요약 `기록/p2_artifacts_ci_20261207.txt`.
- 2026-12-07 00:11~00:12(KST) P3 실행(run 47665348883 · `p3-nixos.yml`): A(1세대 · 서비스 active · 점검 ok) → B(2세대 · switch 종료 4 · 서비스 failed · curl rc 7) → `nix-env --rollback` → A(같은 시스템 경로 · active · ok). 요약 `기록/p3_nixos_ci_20261207.txt`.
- 2026-12-07 01:56~02:02(KST) P6 실행(run 47676109755 · `p6-launch.yml`): 새 GPU 실험은 준비된 클러스터에서 `terraform apply` 시작부터 Job 완료까지 15.7초(push → 동기화 0.8초) · AI 에이전트 대역(BusyBox HTTP Deployment) 30개는 terraform 시작부터 모두 Healthy 18.7초(재시도 0) · GPU 5개 요청은 할당량이 거부(파드 0) · Kueue 2 GPU Job 6개는 4개 한도에서 세 회차(대기 0 · 14 · 28초)로 허용 · 되찾기 · 우선순위 선점 각 허용 2초.
- 2026-12-07 01:46~01:54(KST) P4 실행(run 47675095724 · `p4-search.yml`): 문서 200,000건 적재 실패 0 · 검색 5회/초 중 파드 1개 삭제 → yellow → green 27.55초 · 검색 238건 실패 0 · 순차 재시작 80.7초 동안 검색 404건 실패 0(두 번째 축출 요청은 서버 dry-run으로 보내 PDB가 거부) · 스냅숏 → 인덱스 삭제 → 복원 2.2초 뒤 green · 문서 수 · 표본 질의 체크섬 같음.
- 2026-12-07 01:46~01:48(KST) P5 실행(run 47675049048 · `p5-vpn.yml`): 클라우드 파드 → 온프레미스 서비스 · 온프레미스 → NodePort 모두 성공, 터널을 지우면 둘 다 rc 7 · WAN 캡처 42프레임 중 UDP 51820 40개 · 표지 문자열 0회(LAN 4회) · 클라우드 → 9090과 대역 밖 출발지는 거부 · UDP 51820 20초 차단 때 1초 간격 확인 기준 첫 실패 확인 시작 0.444초 · 되살린 뒤 첫 성공 확인 시작 0.381초(실패 확인은 0.8초 제한으로 끝남) · 준비 상태 NotReady → Ready.
- 2026-12-07 05:51~05:59(KST) P6 측정 6(run 47700223208 · `p6_manual.sh`): 같은 GPU 실험을 수동 절차(자원 제출 kubectl 7개 · 스크립트)와 GitOps 경로(commit · apply · push 3단계)로 각 5회 번갈아 · 완료는 둘 다 같은 자동 조회 → 시작→Job 완료 중앙값 수동 13.3초 · GitOps 15.7초(GitOps가 2.4초 느림). 사람이 치는 시간은 재지 않음.
- 2026-12-07 05:16~05:22(KST) P7 실행(노트북 WSL2 · `gpu-wsl/기록/run_20261207_051635/`): GPU 1개 요청 Job `Test PASSED`(종료 0) · plugin 정지 4.1초 뒤 관찰에서 allocatable 0 · 새 GPU 파드 `Insufficient nvidia.com/gpu` Pending → 복구 6.0초 뒤 allocatable 1 · 10.5초 뒤 같은 파드 완료 · time-slicing 슬롯 2에서 두 Job 동시 실행(16회 모두 통과).
- 필요한 설치: `내려받기_필요목록.md`.
