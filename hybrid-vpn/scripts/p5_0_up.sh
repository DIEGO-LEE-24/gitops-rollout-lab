#!/usr/bin/env bash
# P5-0: 세 docker 망(온프레미스 · WAN · 클라우드) → kind(클라우드 망에 붙임) → WireGuard 키(실행 때 만듦)
#       → 두 게이트웨이 → 온프레미스 서비스 · 클라이언트 → 경로 → 클라우드 작업 부하 → 터널 양방향 확인.
source "$(dirname "$0")/p5_lib.sh"
kv setup_start "$(now)"

# 1) 망. 브리지 이름을 고정해 두면 러너에서 찾기 쉽다.
docker network create --driver bridge --subnet "$ONPREM_NET" --gateway 10.10.0.1 \
	-o com.docker.network.bridge.name=br-p5onprem p5-onprem >/dev/null
docker network create --driver bridge --subnet "$WAN_NET" --gateway 203.0.113.1 \
	-o com.docker.network.bridge.name=br-p5wan p5-wan >/dev/null
# WAN 구간에는 터널(UDP 51820)과 ARP만 지나게 한다: 러너 쪽 WAN 브리지의 IPv6(링크 로컬 RS 등)를 끈다.
sudo sysctl -qw net.ipv6.conf.br-p5wan.disable_ipv6=1 || true
kv wan_bridge_disable_ipv6 "$(cat /proc/sys/net/ipv6/conf/br-p5wan/disable_ipv6 2>/dev/null || echo '?')"
# 클라우드 망: 동적 배정은 .0/25 안에서만(kind 노드) → 게이트웨이 .200은 고정 주소로 겹치지 않음
docker network create --driver bridge --subnet "$KIND_NET" --ip-range "$KIND_RANGE" --gateway 172.30.0.1 \
	-o com.docker.network.bridge.name=br-p5cloud p5-cloud >/dev/null
docker network ls --filter name=p5- --format '{{.Name}} {{.ID}}' >"$OUT/networks.txt"

# 2) kind(클라우드). 미리 만든 망을 쓰게 한다.
KIND_EXPERIMENTAL_DOCKER_NETWORK=p5-cloud kind create cluster --name "$CLUSTER" --config "$P5/k8s/kind.yaml" --wait 120s
kind load docker-image "$IMG" --name "$CLUSTER"
NODE_IP=$(node_ip)
[ -n "$NODE_IP" ] || fail node-ip "kind 노드가 p5-cloud 망 주소를 받지 못함: $(docker inspect -f '{{json .NetworkSettings.Networks}}' "$NODE" 2>&1 | head -c 400)"
kv node_ip "$NODE_IP"
note node "kind $(kind version | awk '{print $2}') · 노드 $NODE $NODE_IP · kubelet $(kubectl --context "kind-$CLUSTER" get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}')"

# 3) WireGuard 키: 러너 임시 디렉터리에서만 만들고 기록에는 공개키만 남긴다.
rm -rf "$KEYS"
(
	umask 077
	mkdir -p "$KEYS/onprem" "$KEYS/cloud"
	for side in onprem cloud; do
		docker run --rm "$IMG" wg genkey >"$KEYS/$side/private.key"
		docker run --rm -i "$IMG" wg pubkey <"$KEYS/$side/private.key" >"$KEYS/$side/public.key"
	done
	cp "$KEYS/cloud/public.key" "$KEYS/onprem/peer.pub"
	cp "$KEYS/onprem/public.key" "$KEYS/cloud/peer.pub"
)
kv pub_onprem "$(cat "$KEYS/onprem/public.key")"
kv pub_cloud "$(cat "$KEYS/cloud/public.key")"

# 4) 게이트웨이. 망 둘에 붙인 뒤 시작해야 entry가 두 인터페이스를 본다.
docker create --name "$GW_ONPREM" --hostname gw-onprem --cap-add NET_ADMIN \
	--sysctl net.ipv4.ip_forward=1 \
	--sysctl net.ipv6.conf.all.disable_ipv6=1 --sysctl net.ipv6.conf.default.disable_ipv6=1 \
	--network p5-onprem --ip "$ONPREM_GW" -v "$KEYS/onprem:/keys:ro" \
	-e ROLE=onprem -e WG_ADDR="$WG_ONPREM/24" -e WG_PORT="$WG_PORT" -e WG_MTU="$WG_MTU" -e KEEPALIVE=5 \
	-e PEER_ENDPOINT="$WAN_CLOUD:$WG_PORT" -e PEER_ALLOWED="$KIND_NET,$POD_NET,$WG_CLOUD/32" \
	-e REMOTE_NETS="$KIND_NET $POD_NET" -e FW=onprem -e ONPREM_NET="$ONPREM_NET" \
	-e SVC_IP="$SVC_IP" -e SVC_PORT="$SVC_PORT" -e CLOUD_NETS="$KIND_NET, $POD_NET" \
	"$IMG" p5gw entry >/dev/null
docker network connect --ip "$WAN_ONPREM" p5-wan "$GW_ONPREM"

docker create --name "$GW_CLOUD" --hostname gw-cloud --cap-add NET_ADMIN \
	--sysctl net.ipv4.ip_forward=1 \
	--sysctl net.ipv6.conf.all.disable_ipv6=1 --sysctl net.ipv6.conf.default.disable_ipv6=1 \
	--network p5-cloud --ip "$CLOUD_GW" -v "$KEYS/cloud:/keys:ro" \
	-e ROLE=cloud -e WG_ADDR="$WG_CLOUD/24" -e WG_PORT="$WG_PORT" -e WG_MTU="$WG_MTU" -e KEEPALIVE=5 \
	-e PEER_ENDPOINT="$WAN_ONPREM:$WG_PORT" -e PEER_ALLOWED="$ONPREM_NET,$WG_ONPREM/32" \
	-e REMOTE_NETS="$ONPREM_NET" -e EXTRA_ROUTES="$POD_NET via $NODE_IP" -e FW=cloud \
	"$IMG" p5gw entry >/dev/null
docker network connect --ip "$WAN_CLOUD" p5-wan "$GW_CLOUD"

docker start "$GW_ONPREM" "$GW_CLOUD" >/dev/null
for g in "$GW_ONPREM" "$GW_CLOUD"; do
	if ! wait_until 30 sh -c "docker logs $g 2>&1 | grep -q ' ready'"; then
		docker logs "$g" >"$OUT/$g.log" 2>&1 || true
		fail gw-start "$g 준비 안 됨: $(tail -c 600 "$OUT/$g.log")"
	fi
done
kv wan_ports_disable_ipv6 "$(wan_ports_no_ipv6)"
note gateways "$GW_ONPREM LAN $ONPREM_GW · WAN $WAN_ONPREM · wg0 $WG_ONPREM / $GW_CLOUD 클라우드 $CLOUD_GW · WAN $WAN_CLOUD · wg0 $WG_CLOUD · UDP $WG_PORT · MTU $WG_MTU · keepalive 5s"
docker logs "$GW_ONPREM" 2>&1 | grep -E 'mss clamp|firewall' | tr '\n' ' ' | sed 's/^/onprem: /' >"$OUT/gw_start_msgs.txt" || true
docker logs "$GW_CLOUD" 2>&1 | grep -E 'mss clamp|firewall' | tr '\n' ' ' | sed 's/^/ cloud: /' >>"$OUT/gw_start_msgs.txt" || true
kv gw_start_msgs "$(cat "$OUT/gw_start_msgs.txt")"

# 5) 온프레미스 서비스(8080 + 관리 포트 9090) · 클라이언트. 이 둘에는 NET_ADMIN을 주지 않고
#    러너에서 nsenter로 「클라우드 대역은 온프레미스 게이트웨이로」 경로만 넣는다.
docker run -d --name "$SVC" --hostname onprem-svc --network p5-onprem --ip "$SVC_IP" "$IMG" \
	python3 -u /opt/p5/p5svc.py --name onprem-svc --port "$SVC_PORT" --admin-port "$ADMIN_PORT" >/dev/null
docker run -d --name "$CLIENT" --hostname onprem-client --network p5-onprem --ip "$CLIENT_IP" "$IMG" >/dev/null
for c in "$SVC" "$CLIENT"; do
	pid=$(docker inspect -f '{{.State.Pid}}' "$c")
	for n in "$KIND_NET" "$POD_NET" "$WG_NET"; do
		sudo nsenter -t "$pid" -n ip route replace "$n" via "$ONPREM_GW"
	done
done

# 6) 클라우드 노드: 온프레미스 대역은 클라우드 게이트웨이로
dx "$NODE" ip route replace "$ONPREM_NET" via "$CLOUD_GW"

# 7) 클라우드 작업 부하
kubectl --context "kind-$CLUSTER" create namespace "$NS" >/dev/null
"${KC[@]}" apply -f "$P5/k8s/cloud.yaml"
"${KC[@]}" rollout status deploy/cloud-api --timeout=120s
"${KC[@]}" wait --for=condition=Ready pod/toolbox --timeout=120s

# 8) 터널 양방향(클라우드 파드 → 온프레미스 서비스, 온프레미스 클라이언트 → NodePort)
t0=$(ms)
if ! wait_until 60 tunnel_ok; then
	try pod_curl "http://$SVC_IP:$SVC_PORT/healthz" 2
	a="pod→svc rc=$RC $RC_OUT"
	try client_curl "http://$NODE_IP:$NODEPORT/healthz" 2
	fail tunnel-first "60초 안에 양방향 성공 안 함 · $a · client→NodePort rc=$RC $RC_OUT · 핸드셰이크 $(handshake_age "$GW_ONPREM")초 전"
fi
kv tunnel_first_ok_ms "$(($(ms) - t0))"
"${KC[@]}" rollout status deploy/onprem-dependent --timeout=120s
for g in "$GW_ONPREM" "$GW_CLOUD"; do dx "$g" p5gw show >"$OUT/${g}_show_0_setup.txt" 2>&1 || true; done
note setup "터널 양방향 확인까지 $(get tunnel_first_ok_ms)ms · 핸드셰이크 $(handshake_age "$GW_ONPREM")초 전 · onprem-dependent Ready"
kv setup_end "$(now)"
