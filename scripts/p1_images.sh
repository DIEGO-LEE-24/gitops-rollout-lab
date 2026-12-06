#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1-1: verify 이미지 두 개를 만들어 kind 노드에 넣는다.
#   v1 = 정상판 · v2 = 불량판(/healthz가 항상 503 → readinessProbe가 영원히 실패).
# 판과 불량 여부는 -ldflags로 실행 파일에 박는다. 기반 이미지는 scratch(내려받기 없음). 레지스트리 push 없음(kind load만).
source "$(dirname "$0")/p1_lib.sh"
need go docker kind
out="$REC/p1_images_$(ts).log"
build="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/p1-image-build"
{
	echo "시각 $(now) · $(go version) · docker $(docker version --format '{{.Server.Version}}')"
	rm -rf "$build"
	for spec in "v1 ok" "v2 fail"; do
		set -- $spec
		mkdir -p "$build/$1"
		(cd "$LAB/promote/app" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
			go build -trimpath -ldflags "-s -w -X main.version=$1 -X main.healthz=$2" -o "$build/$1/verify" .)
		cp "$LAB/promote/app/Dockerfile" "$build/$1/"
		docker build -q -t "$IMG:$1" "$build/$1"
		echo "$IMG:$1 healthz=$2 이미지 ID $(docker image inspect -f '{{.Id}}' "$IMG:$1")"
	done
	kind load docker-image "$IMG:v1" "$IMG:v2" --name "$CLUSTER"
	docker exec "$CLUSTER-control-plane" crictl images | grep -E "IMAGE|$IMG"
	note "이미지" "$(for v in v1 v2; do printf '%s:%s=%s ' "$IMG" "$v" "$(docker image inspect -f '{{.Id}}' "$IMG:$v" | cut -c8-19)"; done)· v2는 healthz=fail로 빌드 · kind load 완료"
} 2>&1 | tee "$out"
echo "기록: $out"
