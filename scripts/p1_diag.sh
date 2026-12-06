#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1 실패 진단: 로그를 못 보는 사람도 원인을 짚게 핵심 상태를 ::error 주석으로 남긴다(단계당 10개 이내).
# 실패한 뒤에만 부른다. 여기서 나는 오류는 무시한다(진단이 진단을 막지 않게).
source "$(dirname "$0")/p1_lib.sh"
set +e
cut4k() { tail -c 3500; }
k() { "${KC[@]}" "$@" 2>&1; }
fail_note "진단 앱" "$(k -n "$NS_APP" get deploy,rs,pods,svc,resourcequota -o wide; k -n "$NS_APP" get deploy "$APP" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}: {.message}{"\n"}{end}' | cut4k)"
fail_note "진단 Argo" "$(k -n argocd get application "$APP" -o jsonpath='sync={.status.sync.status} rev={.status.sync.revision} health={.status.health.status} op={.status.operationState.phase} msg={.status.operationState.message}{"\n"}cond={.status.conditions}{"\n"}res={.status.resources}' | cut4k)"
fail_note "진단 이벤트" "$(k -n "$NS_APP" get events --sort-by=.lastTimestamp | tail -n 15 | cut4k)"
fail_note "진단 전체 파드" "$(k get pods -A -o wide | awk 'NR==1 || $4 != "Running"' | cut4k)"
last=$(ls -t "$REC"/p1_*.log 2>/dev/null | head -1)
[ -n "$last" ] && fail_note "진단 마지막 기록" "$(basename "$last")"$'\n'"$(tail -n 30 "$last" | cut4k)"
fail_note "진단 Argo 컨트롤러" "$(k -n argocd logs statefulset/argocd-application-controller --tail=200 | grep -iE 'level=(error|warn)|verify' | tail -n 12 | cut4k)"
fail_note "진단 repo-server" "$(k -n argocd logs deploy/argocd-repo-server --tail=200 | grep -iE 'level=(error|warn)' | tail -n 8 | cut4k)"
fail_note "진단 git 서버" "$(k -n gitsrv logs deploy/gitsrv --tail=15 | cut4k)"
exit 0
