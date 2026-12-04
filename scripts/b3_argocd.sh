#!/usr/bin/env bash
# [Claude 준비 · 미실행] B3: Argo CD(core 설치 · 버전 고정) → 앱 매니페스트를 클러스터 안 git 서버에 반영 → Application 적용 → Synced · Healthy 대기.
# Argo CD 설치와 Application 생성은 kubectl(부트스트랩)이 하고, Terraform은 네임스페이스만 가진다.
source "$(dirname "$0")/lib.sh"
need kubectl git
need_mem 700  # 12-05 01:16 기준 조정(총괄 OK): 700MB 아래면 멈춤
out="$REC/b3_argocd_$(ts).log"
pf_pid=""
cleanup() { [ -n "$pf_pid" ] && kill "$pf_pid" 2>/dev/null || true; }
trap cleanup EXIT
{
	echo "시각 $(now) · Argo CD $ARGOCD_VERSION core-install"
	"${KC[@]}" create namespace argocd --dry-run=client -o yaml | "${KC[@]}" apply -f -
	"${KC[@]}" apply -n argocd --server-side --force-conflicts -f "$ARGOCD_CORE_URL"
	"${KC[@]}" -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
	"${KC[@]}" -n argocd rollout status deploy/argocd-repo-server --timeout=300s

	# 앱 매니페스트를 git 서버로(로컬 포트 포워딩 · GitHub 아님)
	"${KC[@]}" -n gitsrv port-forward svc/gitsrv 19418:9418 >/dev/null 2>&1 &
	pf_pid=$!
	sleep 3
	work=$(mktemp -d)
	cp "$LAB/gitops/app/"*.yaml "$work/"
	git -C "$work" init -q -b main
	git -C "$work" add .
	git -C "$work" -c user.name=lab -c user.email=lab@localhost commit -q -m "app manifests $(now)"
	git -C "$work" push -f git://127.0.0.1:19418/app.git main
	echo "반영한 커밋: $(git -C "$work" rev-parse --short HEAD)"

	"${KC[@]}" apply -f "$LAB/gitops/argocd/project.yaml"   # core 설치엔 default 프로젝트가 없음(12-05 CI 1차 실패 원인)
	"${KC[@]}" apply -f "$LAB/gitops/argocd/application.yaml"
	for i in $(seq 1 90); do
		s=$("${KC[@]}" -n argocd get application web -o jsonpath='{.status.sync.status} {.status.health.status}' 2>/dev/null || true)
		echo "$(now) $s"
		[ "$s" = "Synced Healthy" ] && break
		sleep 2
	done
	"${KC[@]}" -n argocd get application web -o jsonpath='{.status.conditions}{"\n"}' || true
	"${KC[@]}" -n "$NS_APP" get deploy,pods -o wide
	if [ "$s" != "Synced Healthy" ]; then echo "Synced Healthy에 이르지 못함(마지막 상태: ${s:-없음})"; exit 1; fi
} 2>&1 | tee "$out"
echo "기록: $out"
