#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1-3: Argo CD core(B3와 같은 버전) → 클러스터 안 git 서버에 promote.git을 만들고 v1 매니페스트 커밋
# → AppProject promote + Application verify → Synced · Healthy(그 커밋으로) 대기 → 확인 파드(p1-probe) 기동.
# GitHub 저장소가 아니라 클러스터 안 git 서버로만 push 한다(포트 포워딩 · force 아님).
source "$(dirname "$0")/p1_lib.sh"
need kubectl git
out="$REC/p1_argocd_$(ts).log"
{
	trap gitpf_stop EXIT
	echo "시각 $(now) · Argo CD $ARGOCD_VERSION core-install"
	"${KC[@]}" create namespace argocd --dry-run=client -o yaml | "${KC[@]}" apply -f -
	"${KC[@]}" apply -n argocd --server-side --force-conflicts -f "$ARGOCD_CORE_URL" >/dev/null
	"${KC[@]}" -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
	"${KC[@]}" -n argocd rollout status deploy/argocd-repo-server --timeout=300s

	# 클러스터 안 git 서버에 빈 저장소 promote.git(B의 app.git과 따로)
	"${KC[@]}" -n gitsrv exec deploy/gitsrv -- sh -c \
		"test -d /srv/git/$PROMOTE_REPO || { git init -q --bare -b main /srv/git/$PROMOTE_REPO && git -C /srv/git/$PROMOTE_REPO config daemon.receivepack true; }"

	rm -rf "$P1_WORK" && mkdir -p "$P1_WORK"
	cp "$LAB/promote/k8s/"*.yaml "$P1_WORK/"
	git -C "$P1_WORK" init -q -b main
	git -C "$P1_WORK" add .
	git_commit "verify v1 배포(정상판)"
	sha1=$(git -C "$P1_WORK" rev-parse HEAD)
	git_push
	echo "$(utc) promote.git main ← ${sha1:0:7} (image $(grep -o "$IMG:v[0-9]*" "$P1_WORK/deployment.yaml"))"

	"${KC[@]}" apply -f "$LAB/promote/argocd/project.yaml"
	"${KC[@]}" apply -f "$LAB/promote/argocd/application.yaml"
	if ! wait_synced "$sha1" 240; then
		fail_note "Argo v1" "동기화 실패: $(argo_field '{.status.sync.status} {.status.health.status} {.status.conditions} {.status.operationState.message}')"
		exit 1
	fi
	h=""
	for _ in $(seq 1 60); do
		h=$(argo_field '{.status.health.status}')
		[ "$h" = Healthy ] && break
		sleep 2
	done
	echo "$(utc) Argo CD verify: $(argo_field '{.status.sync.status} {.status.health.status} {.status.sync.revision}')"
	"${KC[@]}" -n "$NS_APP" get deploy,rs,pods,svc -o wide
	if [ "$h" != Healthy ]; then
		fail_note "Argo v1" "Healthy에 이르지 못함(마지막 $h): $(argo_field '{.status.resources}')"
		exit 1
	fi

	"${KC[@]}" apply -f "$LAB/promote/probe.yaml"
	"${KC[@]}" -n p1-probe rollout status deploy/prober --timeout=120s
	note "Argo v1" "promote.git ${sha1:0:7} → Argo $(argo_field '{.status.sync.status} {.status.health.status}') · 확인 파드 준비"
} 2>&1 | tee "$out"
echo "기록: $out"
