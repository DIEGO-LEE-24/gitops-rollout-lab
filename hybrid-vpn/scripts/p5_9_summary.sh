#!/usr/bin/env bash
# P5 요약: 상태 덤프(게이트웨이 · 노드 · 러너 · 클러스터)를 기록 폴더에 남기고 results.env를 작업 요약 칸에 붙인다.
# 실패했으면(인자 failed) 마지막 로그 몇 줄을 오류 주석으로도 낸다. 개인키는 기록에 들어가지 않는지 마지막에 확인한다.
source "$(dirname "$0")/p5_lib.sh"
trap - ERR
set +e
D="$OUT/debug"
mkdir -p "$D"
kv job_status "${1:-unknown}"
kv summary_utc "$(now)"

{
	echo "## uname"; uname -a
	echo "## docker"; docker version --format '{{.Server.Version}}'
	echo "## lsmod"; lsmod | grep -E '^(wireguard|nf_tables|nft_|nf_conntrack|br_netfilter)'
	echo "## wireguard module"; cat /sys/module/wireguard/version 2>&1
	echo "## docker ps -a"; docker ps -a --format '{{.Names}}\t{{.Status}}\t{{.Image}}'
	echo "## ip -br link (host)"; ip -br link | grep -E 'br-p5|docker0|veth' | head -40
	echo "## iptables FORWARD / DOCKER-USER (host)"; sudo iptables -S FORWARD; sudo iptables -S DOCKER-USER 2>&1
	echo "## iptables-save (host, filter+raw · 앞 200줄)"; sudo iptables-save -t filter | head -200; sudo iptables-save -t raw | head -60
	echo "## dmesg tail"; sudo dmesg | tail -40
} >"$D/host.txt" 2>&1

for n in p5-onprem p5-wan p5-cloud; do
	docker network inspect "$n" --format '{{.Name}} {{json .IPAM.Config}} {{range $k,$v := .Containers}}{{$v.Name}}={{$v.IPv4Address}} {{end}}' >>"$D/networks.txt" 2>&1
done

for g in "$GW_ONPREM" "$GW_CLOUD"; do
	dx "$g" p5gw show >"$D/$g.show.txt" 2>&1
	docker logs "$g" >"$D/$g.log" 2>&1
done
for c in "$SVC" "$CLIENT"; do
	{
		echo "## ip -br addr"; dx "$c" ip -br addr
		echo "## ip route"; dx "$c" ip route
	} >"$D/$c.net.txt" 2>&1
done
docker logs --tail 300 "$SVC" >"$D/$SVC.log" 2>&1

{
	echo "## ip -br addr"; dx "$NODE" ip -br addr
	echo "## ip route"; dx "$NODE" ip route
	echo "## iptables-save nat (앞 120줄)"; dx "$NODE" sh -c 'iptables-save -t nat 2>/dev/null | head -120'
	echo "## nft list ruleset (앞 200줄)"; dx "$NODE" sh -c 'nft list ruleset 2>/dev/null | head -200'
} >"$D/node.txt" 2>&1

{
	kubectl --context "kind-$CLUSTER" get pods -A -o wide
	echo "## events"; "${KC[@]}" get events --sort-by=.lastTimestamp
	echo "## describe"; "${KC[@]}" describe pods
} >"$D/k8s.txt" 2>&1
"${KC[@]}" logs probe >"$OUT/probe.log" 2>/dev/null || true

if [ "${1:-}" = failed ]; then
	echo "::error title=P5 debug results::$(_esc "$(grep -E '^(FAIL|ERR) ' "$RES" | tail -4)")"
	echo "::error title=P5 debug steps::$(_esc "$(tail -12 "$OUT/steps.log" 2>/dev/null | cut -c1-200)")"
fi

{
	echo "### P5 온프레미스 ↔ 클라우드 VPN ($(now) · 커밋 ${GITHUB_SHA::7} · 상태 ${1:-unknown})"
	echo '```'
	cat "$RES" 2>/dev/null || echo "results.env 없음"
	echo '```'
} >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"

# 개인키 유출 확인: 기록 폴더 어디에도 개인키 문자열이 없어야 한다
leak=0
for k in "$KEYS"/*/private*.key; do
	[ -f "$k" ] || continue
	for f in $(grep -rlF "$(cat "$k")" "$OUT"); do
		echo "::error title=P5 key leak::$f 에 개인키 문자열 — 파일을 지움"
		rm -f "$f"
		leak=1
	done
done
if [ "$leak" = 1 ]; then
	echo "KEY_LEAK_REMOVED=1" >>"$RES"
	exit 1
fi
echo "개인키 유출 확인: 없음"
exit 0
