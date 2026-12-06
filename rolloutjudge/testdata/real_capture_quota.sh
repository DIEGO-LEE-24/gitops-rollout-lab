#!/usr/bin/env bash
# real_replica_failure_quota.json · real_after_quota_raised.json 을 받은 절차(2026-12-07 · WSL2 단일 노드 k3s v1.37.3)
#   할당량 pods=2 → 상태(status.hard)가 채워진 뒤 replicas 3 Deployment → ReplicaFailure(FailedCreate · exceeded quota) 출력 저장
#   → 할당량 pods=3 → rollout status 완료 뒤 출력 저장. 할당량을 만든 직후 상태가 비어 있을 때 배포하면 3개가 모두 만들어져 재현되지 않는다.
#   받을 때 값: KUBECTL="k3s kubectl" · PAUSE_IMAGE=docker.io/rancher/mirrored-pause:3.10.2 · ReplicaFailure는 배포 0.42초 뒤 보였고, 할당량을 올리자 5.7초 뒤 rollout 완료
set -u
K="${KUBECTL:-kubectl}"; OUT="${1:-./out}"
mkdir -p "$OUT"; rm -f "$OUT"/*
PAUSE="${PAUSE_IMAGE:-registry.k8s.io/pause:3.10}"
echo "pause image: $PAUSE"; $K version 2>/dev/null | head -2
$K delete ns rj-quota --wait=true >/dev/null 2>&1
$K create ns rj-quota >/dev/null
$K -n rj-quota create quota lab-quota --hard=pods=2 >/dev/null
for i in $(seq 1 60); do [ -n "$($K -n rj-quota get quota lab-quota -o jsonpath={.status.hard.pods} 2>/dev/null)" ] && break; sleep 0.5; done
echo "quota status: $($K -n rj-quota get quota lab-quota -o jsonpath={.status} 2>/dev/null)"
cat <<YAML | $K -n rj-quota apply -f - >/dev/null
apiVersion: apps/v1
kind: Deployment
metadata: {name: web}
spec:
  replicas: 3
  progressDeadlineSeconds: 600
  selector: {matchLabels: {app: web}}
  template:
    metadata: {labels: {app: web}}
    spec:
      containers:
      - {name: web, image: $PAUSE, imagePullPolicy: IfNotPresent}
YAML
t0=$(date +%s.%N); echo "created $(date -u +%FT%T.%3NZ)"
for i in $(seq 1 90); do
  $K -n rj-quota get deploy web -o json > "$OUT/cur.json"
  grep -q '"type": "ReplicaFailure"' "$OUT/cur.json" && break; sleep 0.5
done
t1=$(date +%s.%N); echo "ReplicaFailure seen after $(echo "$t1 - $t0" | bc)s"
sleep 5   # 파드 2개가 준비될 시간
$K -n rj-quota get deploy web -o json > "$OUT/real_replica_failure_quota.json"
$K -n rj-quota get deploy,rs,pods -o wide > "$OUT/state_quota.txt" 2>&1
$K -n rj-quota get events --sort-by=.lastTimestamp 2>&1 | tail -8 > "$OUT/events_quota.txt"
$K -n rj-quota patch quota lab-quota -p '{"spec":{"hard":{"pods":"3"}}}' >/dev/null
t2=$(date +%s.%N); echo "quota raised $(date -u +%FT%T.%3NZ)"
$K -n rj-quota rollout status deploy/web --timeout=180s
t3=$(date +%s.%N); echo "rollout complete after $(echo "$t3 - $t2" | bc)s from quota raise"
$K -n rj-quota get deploy web -o json > "$OUT/real_after_quota_raised.json"
$K delete ns rj-quota --wait=false >/dev/null
rm -f "$OUT/cur.json"; ls -la "$OUT"
