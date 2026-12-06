#!/usr/bin/env bash
# P6-2: 초기 구성 — Argo CD core(ApplicationSet 컨트롤러 포함) → experiments.git에 초기 목록(experiments/cpu-baseline) 커밋
# → terraform init · apply(실험 네임스페이스 · 할당량 · 권한) → push → AppProject · ApplicationSet → cpu-baseline Job 완료.
# 여기까지는 한 번만 하는 준비이고, 착수 시간 측정(p6_launch.sh)은 이 뒤에 새 실험을 더하면서 한다.
source "$(dirname "$0")/p6_lib.sh"
need kubectl git terraform jq
main() {
	trap gitpf_stop EXIT
	echo "시각 $(utc) · Argo CD $ARGOCD_VERSION core-install · $(terraform version | head -1)"
	"${KC[@]}" create namespace argocd --dry-run=client -o yaml | "${KC[@]}" apply -f -
	"${KC[@]}" apply -n argocd --server-side --force-conflicts -f "$ARGOCD_CORE_URL" >/dev/null
	"${KC[@]}" -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
	"${KC[@]}" -n argocd rollout status deploy/argocd-repo-server --timeout=300s
	"${KC[@]}" -n argocd rollout status deploy/argocd-applicationset-controller --timeout=300s
	"${KC[@]}" -n argocd get pods -o wide

	# experiments.git 작업 사본 = 이 저장소의 초기 목록(experiment-launch/experiments/)
	rm -rf "$WORK" && mkdir -p "$WORK/experiments"
	cp -r "$P6/experiments/." "$WORK/experiments/"
	git -C "$WORK" init -q -b main
	local sha t0 t1 t2 tfsum
	sha=$(git_commit "초기 실험 목록: cpu-baseline")

	(cd "$TF" && terraform init -input=false -no-color) >"$REC/tf_init.log" 2>&1 || { cat "$REC/tf_init.log"; exit 1; }
	t0=$(t)
	tfsum=$(tf_apply bootstrap)
	t1=$(t)
	echo "$(utc) terraform apply $(dt "$t0" "$t1")초 · $tfsum"
	git_push
	t2=$(t)
	echo "$(utc) experiments.git main ← ${sha:0:7}"

	"${KC[@]}" apply -f "$P6/argocd/project.yaml"
	"${KC[@]}" apply -f "$P6/argocd/applicationset.yaml"
	if ! wait_app_synced exp-cpu-baseline "$sha" 240; then
		fail_note "초기 구성" "exp-cpu-baseline 동기화 실패: $(app_dump exp-cpu-baseline | head -c 3000)"
		exit 1
	fi
	if ! wait_job_complete exp-cpu-baseline train 1 180; then
		fail_note "초기 구성" "cpu-baseline Job이 끝나지 않음"
		exit 1
	fi
	"${KC[@]}" -n argocd get applications -o wide
	"${KC[@]}" -n exp-cpu-baseline get job,pods -o wide
	res BOOT_TF_APPLY_S "$(dt "$t0" "$t1")"
	res BOOT_TF_SUMMARY "$tfsum"
	res BOOT_PUSH_TO_SYNCED_S "$(dt "$t2" "$T_APP_SYNCED")"
	res BOOT_TOTAL_S "$(dt "$t0" "$T_JOB_DONE")"
	note "초기 구성" "Argo CD $ARGOCD_VERSION core + ApplicationSet · cpu-baseline: terraform apply $(dt "$t0" "$t1")초($tfsum) → push → Application 동기화 $(dt "$t2" "$T_APP_SYNCED")초 → Job 완료(합계 $(dt "$t0" "$T_JOB_DONE")초 · AppProject · ApplicationSet 적용 포함)"
}
main 2>&1 | tee "$REC/p6_bootstrap.log"
