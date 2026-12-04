#!/usr/bin/env bash
# [Claude 준비] 일회용 클러스터 삭제(메모리 반납). Terraform 상태 파일도 함께 지운다(다음 실행은 처음부터).
source "$(dirname "$0")/lib.sh"
need kind
kind delete cluster --name "$CLUSTER"
rm -f "$LAB/gitops/terraform/terraform.tfstate" "$LAB/gitops/terraform/terraform.tfstate.backup"
echo "$(now) 클러스터 $CLUSTER 삭제 · tfstate 삭제" | tee -a "$REC/b9_down.log"
