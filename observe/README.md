# observe — 경보 발화 · 전달 · 해결과 자동 복구 반복 측정

| 역할 | 누가 |
|---|---|
| 설계 · 구현 · 실행 | Claude Code(사용자 지시 · 12-06) |
| 사용자 검토 일시 | (빈칸) |

B(../scripts)가 세운 일회용 kind 클러스터에 관측 도구를 올리고, 같은 실행 안에서 두 가지를 잰다. 실행은 GitHub Actions(`.github/workflows/c-observe.yml`)에서만 한다.

## 구성
- `vendor/kube-state-metrics-v2.20.0/` — 공식 예제 매니페스트 원본 그대로(출처 · SHA-256은 `SOURCE.txt`, CI가 매번 대조).
- `ksm/` — 위 원본에 이미지 digest 고정과 수집 범위(lab-app의 Deployment)만 덧씌움.
- `monitoring/` — Prometheus(1초 수집 · 규칙 1개) · Alertmanager(웹훅 1곳 · 클러스터 모드 끔) · 웹훅 수신기(받은 본문을 시각과 함께 한 줄 JSON으로 출력). 이미지는 모두 digest 고정.
- `scripts/c1_observe_up.sh` — 설치 → 수집 · 규칙 · Alertmanager 연결 확인 → 시험 경보(PathCheck)로 전달 경로 점검.
- `scripts/c2_trials.sh` — 1단계: Argo CD 기본 self-heal backoff 그대로 복제 수 1 → 0을 5번 거듭함. 2단계: backoff 배수만 1(2초 고정)로 바꾸고 20번 반복.
- `scripts/c3_analyze.py` — 감시 로그 · 웹훅 수신 · Prometheus 원표본만으로 회차별 시간과 최소 · 중앙값 · 최대를 계산.

## 경보 규칙
`kube_deployment_status_replicas_available{namespace="lab-app",deployment="web"} < 1`이 10초 이어지면 `WebUnavailable`.
Argo CD가 몇 초 안에 되돌리는 짧은 장애는 알리지 않고, 자동 복구가 늦어진 때만 알리려는 설정이다(실습이라 10초로 짧게 둠).

## 왜 두 단계인가
Argo CD v3.6.4는 같은 Git 리비전에서 자동 복구가 거듭되면 다음 복구까지 2초 · 6초 · 18초 · 54초 …(최대 300초)를 기다린다
(`controller/appcontroller.go`의 `selfHealRemainingBackoff` · 기본값 2초 · 3배 · 300초). 그래서 기본 설정으로 20번을 연달아 재면
복구 시간이 아니라 backoff 대기를 재게 된다. 1단계는 이 대기가 실제로 생기는지와 그때 경보가 오는지를, 2단계는 대기를 뺀 감지 · 동기화 · 파드 준비 시간을 본다.

## 한계
노드 1개 · 앱 1개(pause 이미지) · 실습 클러스터 · 경보 수신처는 클러스터 안 수신기뿐(사람에게 가는 알림 아님). 결과는 `../기록/c2_*`.
