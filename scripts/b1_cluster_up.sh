#!/usr/bin/env bash
# [Claude 준비 · 미실행] B1: 일회용 kind 클러스터 + 클러스터 안 git 서버.
source "$(dirname "$0")/lib.sh"
need kind kubectl docker
need_mem 1000  # 12-05 01:16 기준 조정(총괄 OK): 엔진 기동 뒤 1000MB 이상에서만 시작
out="$REC/b1_cluster_$(ts).log"
{
	echo "시각 $(now) · kind $(kind version)"
	kind create cluster --config "$LAB/gitops/cluster/kind-config.yaml"
	"${KC[@]}" apply -f "$LAB/gitops/cluster/gitsrv.yaml"
	"${KC[@]}" -n gitsrv rollout status deploy/gitsrv --timeout=180s
	"${KC[@]}" get nodes -o wide
} 2>&1 | tee "$out"
echo "기록: $out"
