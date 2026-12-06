#!/usr/bin/env bash
# g0: WSL2 Ubuntu(root)에 NVIDIA 컨테이너 툴킷 설치 · k3s 바이너리 내려받기(sha256 대조) · 버전 기록
set -euo pipefail
K3S_VER="${K3S_VER:-v1.37.3+k3s1}"
LAB=/opt/gpu-lab; REC="${REC:?REC 기록 폴더}"
mkdir -p "$LAB" "$REC"
{
  echo "## g0 $(date -u +%FT%TZ)"
  nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader
  uname -r
} | tee "$REC/g0_env.txt"
if ! command -v nvidia-ctk >/dev/null; then
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
    | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
    > /etc/apt/sources.list.d/nvidia-container-toolkit.list
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nvidia-container-toolkit >/dev/null
fi
nvidia-ctk --version | head -1 | tee -a "$REC/g0_env.txt"
if [ ! -x "$LAB/k3s" ]; then
  u="https://github.com/k3s-io/k3s/releases/download/${K3S_VER/+/%2B}"
  curl -fsSL -o "$LAB/k3s" "$u/k3s"
  curl -fsSL -o "$LAB/sha256sum-amd64.txt" "$u/sha256sum-amd64.txt"
  want=$(awk '$2=="k3s"{print $1}' "$LAB/sha256sum-amd64.txt"); got=$(sha256sum "$LAB/k3s" | cut -d' ' -f1)
  [ "$want" = "$got" ] || { echo "k3s sha256 불일치 $want $got"; rm -f "$LAB/k3s"; exit 1; }
  chmod +x "$LAB/k3s"
  echo "k3s sha256 $got (공식 sha256sum-amd64.txt와 일치)" | tee -a "$REC/g0_env.txt"
fi
"$LAB/k3s" --version | head -1 | tee -a "$REC/g0_env.txt"
