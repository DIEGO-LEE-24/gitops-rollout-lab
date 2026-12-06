#!/usr/bin/env bash
# g2: NVIDIA device plugin v0.20.2(공식 정적 매니페스트 + runtimeClassName: nvidia) → 노드 allocatable nvidia.com/gpu 확인
set -euo pipefail
LAB=/opt/gpu-lab; REC="${REC:?}"; K="$LAB/k3s kubectl"; D="$(cd "$(dirname "$0")/.." && pwd)"
sed 's/^      priorityClassName: "system-node-critical"$/      priorityClassName: "system-node-critical"\n      runtimeClassName: nvidia/' \
  "$D/manifests/nvidia-device-plugin.v0.20.2.yml" > /tmp/dp.yml
grep -q 'runtimeClassName: nvidia' /tmp/dp.yml
t0=$(date +%s)
$K apply -f /tmp/dp.yml
$K -n kube-system rollout status ds/nvidia-device-plugin-daemonset --timeout=300s
until [ "$($K get node wsl-gpu -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')" = "1" ]; do sleep 1; [ $(( $(date +%s) - t0 )) -lt 300 ] || break; done
{
  echo "## g2 $(date -u +%FT%TZ) · apply → allocatable 확인 $(( $(date +%s) - t0 ))s(이미지 내려받기 포함)"
  echo "capacity:    $($K get node wsl-gpu -o jsonpath='{.status.capacity.nvidia\.com/gpu}')"
  echo "allocatable: $($K get node wsl-gpu -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
  $K -n kube-system get pod -l name=nvidia-device-plugin-ds -o wide
  $K -n kube-system logs -l name=nvidia-device-plugin-ds --tail=40
} 2>&1 | tee "$REC/g2_plugin.txt"
