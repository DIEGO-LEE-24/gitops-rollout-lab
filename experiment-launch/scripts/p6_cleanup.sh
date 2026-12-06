#!/usr/bin/env bash
# P6-6 측정 3(가드레일 뒤 두 가지)
#  - 실험 폴더 삭제: experiments/gpu-finetune을 지우는 커밋 push → ApplicationSet이 Application 삭제 → finalizer로 Job 삭제
#    → terraform apply가 네임스페이스 · 할당량 · 권한(모듈 1개)을 지움 → 네임스페이스 없음 확인
#  - 할당량 드리프트(측정 4): kubectl로 exp-cpu-baseline의 requests.nvidia.com/gpu 0 → 2
#    → terraform plan -detailed-exitcode 2 → apply → plan 0
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · 실험 폴더 삭제 · 할당량 드리프트"
	local sha t0 t1 t2 t3 t_app="" t_job="" end tfsum nsst apps_before apps_after
	apps_before=$("${KC[@]}" -n argocd get applications -o name | wc -l)
	git -C "$WORK" rm -r -q experiments/gpu-finetune
	sha=$(git_commit "실험 삭제: gpu-finetune")
	t0=$(t)
	git_push
	t1=$(t)
	appset_refresh
	end=$(($(date +%s) + 180))
	while [ "$(date +%s)" -lt "$end" ]; do
		if [ -z "$t_app" ] && ! "${KC[@]}" -n argocd get application exp-gpu-finetune >/dev/null 2>&1; then t_app=$(t); fi
		if [ -z "$t_job" ] && ! "${KC[@]}" -n exp-gpu-finetune get job train >/dev/null 2>&1; then t_job=$(t); fi
		[ -n "$t_app" ] && [ -n "$t_job" ] && break
		sleep 0.5
	done
	if [ -z "$t_app" ] || [ -z "$t_job" ]; then
		fail_note "폴더 삭제" "180초 안에 Application · Job이 지워지지 않음: $(app_dump exp-gpu-finetune | head -c 2500)"
		exit 1
	fi
	echo "$(hms "$t_job") Job 삭제 관찰(push +$(dt "$t1" "$t_job")초) · $(hms "$t_app") Application 삭제 관찰(push +$(dt "$t1" "$t_app")초)"
	t2=$(t)
	tfsum=$(tf_apply remove)
	t3=$(t)
	nsst=$("${KC[@]}" get namespace exp-gpu-finetune -o name 2>&1 || true)
	apps_after=$("${KC[@]}" -n argocd get applications -o name | wc -l)
	echo "$(utc) terraform apply $(dt "$t2" "$t3")초 · $tfsum"
	echo "  kubectl get namespace exp-gpu-finetune → $nsst"
	echo "  Application 수 $apps_before → $apps_after"
	grep -E 'Destroying|Destruction complete' "$REC/tf_remove.log" | sed -E 's/^ +//' | head -20 || true
	res R_SHA "${sha:0:7}"
	res R_PUSH_S "$(dt "$t0" "$t1")"
	res R_PUSH_TO_JOB_GONE_S "$(dt "$t1" "$t_job")"
	res R_PUSH_TO_APP_GONE_S "$(dt "$t1" "$t_app")"
	res R_TF_APPLY_S "$(dt "$t2" "$t3")"
	res R_TF_SUMMARY "$tfsum"
	res R_NAMESPACE_AFTER "$nsst"
	res R_APPS "$apps_before→$apps_after"
	note "가드레일 폴더 삭제" "gpu-finetune 폴더 삭제 push → Job 삭제 +$(dt "$t1" "$t_job")초 · Application 삭제 +$(dt "$t1" "$t_app")초 → terraform apply $(dt "$t2" "$t3")초($tfsum) → $nsst · Application $apps_before→$apps_after"
	case "$nsst" in *NotFound*) ;; *) fail_note "폴더 삭제" "네임스페이스가 남음: $nsst"; exit 1 ;; esac

	# 할당량 드리프트
	local q0 q1 q2 rc0 rc1 rc2 line tdrift
	q() { "${KC[@]}" -n exp-cpu-baseline get resourcequota experiment-quota -o jsonpath='{.spec.hard.requests\.nvidia\.com/gpu}'; }
	rc0=$(tf_plan drift_base)
	q0=$(q)
	tdrift=$(utc)
	"${KC[@]}" -n exp-cpu-baseline patch resourcequota experiment-quota --type=merge -p '{"spec":{"hard":{"requests.nvidia.com/gpu":"2"}}}'
	q1=$(q)
	rc1=$(tf_plan drift)
	# plan 전문의 두 블록을 나눠 읽는다: 「Terraform 밖에서 바뀐 것」(감지된 외부 변경)과 「적용할 변경」(선언값으로 되돌림)
	ext=$(awk '/changed outside of Terraform/{f=1} /will perform the following actions/{f=0} f && /nvidia\.com\/gpu/' "$REC/tf_drift.plan.txt" | head -1 | sed -E 's/^ +//; s/ +/ /g' || true)
	act=$(awk '/will perform the following actions/{f=1} f && /nvidia\.com\/gpu/' "$REC/tf_drift.plan.txt" | head -1 | sed -E 's/^ +//; s/ +/ /g' || true)
	line="감지된 외부 변경 ${ext:-없음} · 적용 예정 ${act:-없음}"
	grep -E '^Plan:|No changes' "$REC/tf_drift.plan.txt" || true
	tf_apply drift_fix >/dev/null
	q2=$(q)
	rc2=$(tf_plan drift_after)
	echo "$tdrift requests.nvidia.com/gpu $q0 → $q1(kubectl) · plan 종료코드 $rc0 → $rc1 → apply 뒤 $rc2 · 되돌린 값 $q2 · ${line}"
	res D_PLAN_CODES "$rc0 → $rc1 → $rc2"
	res D_QUOTA "$q0 → $q1 → $q2"
	res D_DIFF "${line}"
	res D_TIME "$tdrift"
	note "TF 드리프트" "exp-cpu-baseline requests.nvidia.com/gpu $q0→$q1(kubectl · $tdrift) · plan -detailed-exitcode $rc0 → $rc1 → apply 뒤 $rc2(기대 0 · 2 · 0) · ${line} · 되돌린 값 $q2"
	if [ "$rc0" != 0 ] || [ "$rc1" != 2 ] || [ "$rc2" != 0 ] || [ "$q2" != 0 ]; then
		fail_note "TF 드리프트" "기대(0 · 2 · 0 · 값 0)와 다름: $rc0 · $rc1 · $rc2 · $q2"$'\n'"$(grep -E '^ +[-+~]' "$REC/tf_drift_base.plan.txt" | head -n 20)"
		exit 1
	fi
}
main 2>&1 | tee "$REC/p6_cleanup.log"
