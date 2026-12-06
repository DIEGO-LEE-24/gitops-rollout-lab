#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1-2: Terraform이 네임스페이스 + ResourceQuota + RBAC(ServiceAccount · Role · RoleBinding)를 만든다.
# 드리프트 시험: apply → plan(0 기대) → kubectl로 pods 한도 6 → 20(누군가 손으로 푼 상황) → plan -detailed-exitcode(2 기대)
#               → apply(되돌림) → plan(0 기대). 세 종료코드를 모두 기록하고, 기대와 다르면 실패로 끝낸다.
source "$(dirname "$0")/p1_lib.sh"
need terraform kubectl
TF="$LAB/gitops/terraform"
stamp=$(ts)
out="$REC/p1_terraform_$stamp.log"
cd "$TF"   # -chdir 대신 폴더로 들어가서 실행(B2와 같은 이유)
tfplan() { # 이름 → 종료코드를 찍는다(계획 전문은 기록 파일)
	local rc
	set +e
	terraform plan -input=false -no-color -detailed-exitcode >"$REC/p1_terraform_$stamp.$1.plan.txt" 2>&1
	rc=$?
	set -e
	echo "$rc"
}
quota_pods() { "${KC[@]}" -n "$NS_APP" get resourcequota lab-app-quota -o jsonpath='{.spec.hard.pods}'; }
{
	echo "시각 $(now) · $(terraform version | head -1)"
	terraform init -input=false -no-color
	terraform apply -input=false -auto-approve -no-color
	rc_base=$(tfplan base)
	echo "apply 직후 plan 종료코드 = $rc_base (0 기대)"
	p_before=$(quota_pods)

	t_drift=$(utc)
	"${KC[@]}" -n "$NS_APP" patch resourcequota lab-app-quota --type=merge -p '{"spec":{"hard":{"pods":"20"}}}'
	p_drift=$(quota_pods)
	echo "$t_drift kubectl로 pods 한도 $p_before → $p_drift (의도한 드리프트)"
	rc_drift=$(tfplan drift)
	echo "드리프트 뒤 plan 종료코드 = $rc_drift (2 기대)"
	drift_line=$(grep -E '"pods"' "$REC/p1_terraform_$stamp.drift.plan.txt" | head -1 | sed -E 's/^ +//; s/ +/ /g' || true)
	echo "plan이 본 차이: ${drift_line:-없음}"
	grep -E 'Plan:|No changes' "$REC/p1_terraform_$stamp.drift.plan.txt" || true

	terraform apply -input=false -auto-approve -no-color
	p_after=$(quota_pods)
	rc_after=$(tfplan after)
	echo "되돌린 뒤 pods 한도 $p_after · plan 종료코드 = $rc_after (0 기대)"

	"${KC[@]}" -n "$NS_APP" get resourcequota,serviceaccount,role,rolebinding -o wide
	sa="system:serviceaccount:$NS_APP:verify"
	cani() { "${KC[@]}" auth can-i "$@" --as="$sa" 2>/dev/null || true; }
	rbac="list pods(lab-app)=$(cani list pods -n "$NS_APP") · get services(lab-app)=$(cani get services -n "$NS_APP") · delete pods(lab-app)=$(cani delete pods -n "$NS_APP") · get secrets(lab-app)=$(cani get secrets -n "$NS_APP") · list pods(kube-system)=$(cani list pods -n kube-system)"
	echo "RBAC(auth can-i --as $sa): $rbac"

	note "TF 드리프트" "plan 종료코드: apply 직후 $rc_base → kubectl로 pods 한도 $p_before→$p_drift 뒤 $rc_drift → apply 뒤 $rc_after (기대 0 · 2 · 0) · 되돌린 한도 $p_after · 드리프트 $t_drift"
	note "TF 차이" "${drift_line:-plan 출력에서 pods 줄 못 찾음}"
	note "TF RBAC" "$rbac"
	if [ "$rc_base" != 0 ] || [ "$rc_drift" != 2 ] || [ "$rc_after" != 0 ] || [ "$p_after" != 6 ]; then
		fail_note "TF 드리프트" "기대(0 · 2 · 0 · 한도 6)와 다름: $rc_base · $rc_drift · $rc_after · $p_after"$'\n'"$(tail -n 25 "$REC/p1_terraform_$stamp.drift.plan.txt")"
		exit 1
	fi
	printf 'P1 terraform plan 종료코드\tapply직후=%s\t드리프트뒤=%s\tapply뒤=%s\t드리프트시각=%s\n' "$rc_base" "$rc_drift" "$rc_after" "$t_drift" >"$REC/p1_terraform_exitcodes.tsv"
} 2>&1 | tee "$out"
echo "기록: $out"
