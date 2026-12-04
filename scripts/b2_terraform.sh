#!/usr/bin/env bash
# [Claude 준비 · 미실행] B2: Terraform으로 네임스페이스 하나 → 같은 코드로 plan 재실행이 「변경 없음」인지 확인.
source "$(dirname "$0")/lib.sh"
need terraform kubectl
TF="$LAB/gitops/terraform"
out="$REC/b2_terraform_$(ts).log"
{
	echo "시각 $(now) · $(terraform version | head -1)"
	terraform -chdir="$TF" init -input=false
	terraform -chdir="$TF" apply -input=false -auto-approve
	set +e
	terraform -chdir="$TF" plan -input=false -detailed-exitcode
	rc=$?
	set -e
	echo "plan 재실행 종료코드 = $rc (0 = 변경 없음 · 2 = 변경 있음 · 1 = 오류)"
	"${KC[@]}" get ns "$NS_APP" --show-labels
} 2>&1 | tee "$out"
echo "기록: $out"
