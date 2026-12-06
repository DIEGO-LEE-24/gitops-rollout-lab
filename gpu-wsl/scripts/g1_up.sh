#!/usr/bin/env bash
# g1: k3s 단일 노드 기동(systemd 임시 유닛 · 부가 구성요소 끔) → 노드 Ready · nvidia RuntimeClass 확인
set -euo pipefail
LAB=/opt/gpu-lab; REC="${REC:?}"; mkdir -p "$REC"; K="$LAB/k3s kubectl"
if ! systemctl is-active -q gpu-lab-k3s; then
  systemctl reset-failed gpu-lab-k3s 2>/dev/null || true
  systemd-run --unit gpu-lab-k3s --collect "$LAB/k3s" server \
    --disable traefik,servicelb,metrics-server,local-storage,coredns \
    --write-kubeconfig-mode 644 --node-name wsl-gpu >/dev/null
fi
t0=$(date +%s)
until $K get node wsl-gpu 2>/dev/null | grep -q ' Ready'; do sleep 2; [ $(( $(date +%s) - t0 )) -lt 240 ] || { journalctl -u gpu-lab-k3s --no-pager | tail -30; exit 1; }; done
echo "node Ready after $(( $(date +%s) - t0 ))s ($(date -u +%FT%TZ))" | tee "$REC/g1_up.txt"
$K get node -o wide | tee -a "$REC/g1_up.txt"
$K get runtimeclass | tee -a "$REC/g1_up.txt"
grep -A3 'runtimes."nvidia"\]' /var/lib/rancher/k3s/agent/etc/containerd/config.toml 2>/dev/null | head -4 | tee -a "$REC/g1_up.txt" || true
free -m | head -2 | tee -a "$REC/g1_up.txt"
