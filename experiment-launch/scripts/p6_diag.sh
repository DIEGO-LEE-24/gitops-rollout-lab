#!/usr/bin/env bash
# P6 진단 묶음: 성공 · 실패와 상관없이 클러스터 상태를 파일로 남긴다($REC/diag/). 기록 가지만 보고 원인을 짚을 수 있게.
# 여기서 나는 오류는 무시한다(진단이 진단을 막지 않게).
source "$(dirname "$0")/p6_lib.sh"
set +e
trap - ERR
D="$REC/diag"
mkdir -p "$D"
k() { timeout 60 "${KC[@]}" "$@" 2>&1; }
k get nodes -o wide >"$D/nodes.txt"
k describe nodes >"$D/nodes.describe.txt"
k get pods -A -o wide >"$D/pods.txt"
k get ns --show-labels >"$D/namespaces.txt"
k get events -A --sort-by=.lastTimestamp | tail -n 300 >"$D/events.txt"
k -n argocd get applications -o wide >"$D/apps.txt"
k -n argocd get applications -o yaml >"$D/apps.yaml"
k -n argocd get applicationset "$APPSET" -o yaml >"$D/appset.yaml"
k -n argocd get appproject experiments -o yaml >"$D/appproject.yaml"
k get resourcequota,limitrange -A >"$D/quota.txt"
k get jobs,deploy -A -o wide | grep -E '^(NAMESPACE|exp-)' >"$D/workloads.txt"
k -n argocd logs statefulset/argocd-application-controller --tail=400 >"$D/log_app_controller.txt"
k -n argocd logs deploy/argocd-applicationset-controller --tail=400 >"$D/log_appset_controller.txt"
k -n argocd logs deploy/argocd-repo-server --tail=300 >"$D/log_repo_server.txt"
k -n gitsrv logs deploy/gitsrv --tail=100 >"$D/log_gitsrv.txt"
[ -d "$WORK/.git" ] && git -C "$WORK" log --stat --format='%h %s' >"$D/experiments_git_log.txt" 2>&1
[ -d "$TF/.terraform" ] && (cd "$TF" && timeout 60 terraform state list 2>&1 | sed 's/^/  /' >"$D/tf_state_list.txt"; timeout 60 terraform output -no-color >"$D/tf_output.txt" 2>&1)
if k get crd workloads.kueue.x-k8s.io >/dev/null 2>&1; then
	k get resourceflavors,clusterqueues,localqueues -A -o wide >"$D/kueue_queues.txt"
	k get workloads -A -o yaml >"$D/kueue_workloads.yaml"
	k -n kueue-system get pods -o wide >"$D/kueue_pods.txt"
	k -n kueue-system logs deploy/kueue-controller-manager --tail=400 >"$D/log_kueue.txt"
fi
free -m >"$D/runner_mem.txt" 2>&1
docker ps -a >"$D/docker_ps.txt" 2>&1
ls -la "$REC" >"$D/records_ls.txt"
# 실패면 핵심을 주석으로도(10줄 이내 · 기록 가지가 원본)
if [ "${1:-}" = failure ]; then
	fail_note "진단 앱" "$(tail -c 3000 "$D/apps.txt")"
	fail_note "진단 파드" "$(awk 'NR==1 || ($4 != "Running" && $4 != "Completed")' "$D/pods.txt" | tail -c 3000)"
	fail_note "진단 이벤트" "$(tail -n 15 "$D/events.txt" | tail -c 3000)"
fi
exit 0
