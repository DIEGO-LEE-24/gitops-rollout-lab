#!/usr/bin/env bash
# g5: 같은 GPU 1개에 반복 Job 2개 — 슬롯 1(기본)에서는 둘째가 대기 · time-slicing 슬롯 2에서는 두 파드가 겹쳐 실행
set -euo pipefail
LAB=/opt/gpu-lab; REC="${REC:?}"; K="$LAB/k3s kubectl"; D="$(cd "$(dirname "$0")/.." && pwd)"
ts() { date -u +%H:%M:%S; }
alloc() { $K get node wsl-gpu -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'; }
job() { sed "s/JOBNAME/$1/" "$D/manifests/gpu-loop-job.yaml" | $K apply -f - >/dev/null; }
pair() {  # $1 접두어
  $K delete job $1-a $1-b --ignore-not-found >/dev/null; job $1-a; job $1-b; sleep 5
  echo "$(ts) 5초 뒤: $($K get pod -l "job-name in ($1-a,$1-b)" -o custom-columns=N:.metadata.labels.job-name,P:.status.phase --no-headers | tr '\n' ' ')"
  $K wait --for=condition=complete job/$1-a job/$1-b --timeout=240s >/dev/null
  for j in a b; do echo "--- $1-$j"; $K logs job/$1-$j; done
  $K get pod -l "job-name in ($1-a,$1-b)" -o custom-columns=JOB:.metadata.labels.job-name,START:.status.containerStatuses[0].state.terminated.startedAt,END:.status.containerStatuses[0].state.terminated.finishedAt,EXIT:.status.containerStatuses[0].state.terminated.exitCode --no-headers
}
{
echo "## g5 $(date -u +%FT%TZ) · 슬롯 1(기본) allocatable=$(alloc)"
pair ts1
$K -n kube-system create configmap gpu-lab-dp-config --from-file=config.yaml="$D/manifests/time-slicing-config.yaml" --dry-run=client -o yaml | $K apply -f - >/dev/null
$K -n kube-system patch ds nvidia-device-plugin-daemonset --type strategic -p '{"spec":{"template":{"spec":{"volumes":[{"name":"dp-config","configMap":{"name":"gpu-lab-dp-config"}}],"containers":[{"name":"nvidia-device-plugin-ctr","env":[{"name":"CONFIG_FILE","value":"/etc/dp/config.yaml"}],"volumeMounts":[{"name":"dp-config","mountPath":"/etc/dp"}]}]}}}}' >/dev/null
$K -n kube-system rollout status ds/nvidia-device-plugin-daemonset --timeout=180s >/dev/null
until [ "$(alloc)" = "2" ]; do sleep 1; done
echo; echo "## $(ts) time-slicing 슬롯 2 · allocatable=$(alloc) capacity=$($K get node wsl-gpu -o jsonpath='{.status.capacity.nvidia\.com/gpu}') · 노드 라벨 $($K get node wsl-gpu -o jsonpath='{.metadata.labels.nvidia\.com/gpu\.replicas}')"
pair ts2
} 2>&1 | tee "$REC/g5_timeslice.txt"
