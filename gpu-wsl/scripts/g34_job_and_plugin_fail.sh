#!/usr/bin/env bash
# g3: GPU 1개 요청 Job → 배정 노드 · CUDA 결과 · 종료코드
# g4: device plugin만 멈춤(DaemonSet nodeSelector로 재생성 막음) → allocatable 변화 → 새 GPU Job Pending(사유) → plugin 복구 → 같은 파드(UID) 배정 · 완료
set -euo pipefail
LAB=/opt/gpu-lab; REC="${REC:?}"; K="$LAB/k3s kubectl"; D="$(cd "$(dirname "$0")/.." && pwd)"
ts() { date -u +%H:%M:%S.%3N; }
alloc() { $K get node wsl-gpu -o jsonpath='{.status.allocatable.nvidia\.com/gpu}'; }
cap() { $K get node wsl-gpu -o jsonpath='{.status.capacity.nvidia\.com/gpu}'; }
job() { sed "s/JOBNAME/$1/" "$D/manifests/gpu-vectoradd-job.yaml" | $K apply -f - >/dev/null; }
{
echo "## g3 $(date -u +%FT%TZ)"
$K delete job gpu-vectoradd-1 gpu-vectoradd-2 --ignore-not-found >/dev/null
job gpu-vectoradd-1
$K wait --for=condition=complete job/gpu-vectoradd-1 --timeout=300s || $K wait --for=condition=failed job/gpu-vectoradd-1 --timeout=5s || true
p=$($K get pod -l job-name=gpu-vectoradd-1 -o jsonpath='{.items[0].metadata.name}')
echo "pod $p node=$($K get pod $p -o jsonpath='{.spec.nodeName}') phase=$($K get pod $p -o jsonpath='{.status.phase}') exitCode=$($K get pod $p -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}') gpu_limit=$($K get pod $p -o jsonpath='{.spec.containers[0].resources.limits.nvidia\.com/gpu}')"
echo "--- 로그"; $K logs $p
echo "--- 이벤트"; $K get events --field-selector involvedObject.name=$p -o custom-columns=TIME:.lastTimestamp,REASON:.reason,MSG:.message --no-headers

echo; echo "## g4 $(date -u +%FT%TZ)"
echo "$(ts) 시작 · capacity=$(cap) allocatable=$(alloc)"
$K -n kube-system patch ds nvidia-device-plugin-daemonset --type merge -p '{"spec":{"template":{"spec":{"nodeSelector":{"gpu-lab/plugin":"off"}}}}}' >/dev/null
t0=$(date +%s.%N); echo "$(ts) plugin 정지(nodeSelector 불일치로 재생성 막음)"
$K -n kube-system wait --for=delete pod -l name=nvidia-device-plugin-ds --timeout=120s >/dev/null 2>&1 || true
echo "$(ts) plugin 파드 없음 · capacity=$(cap) allocatable=$(alloc)"
for i in $(seq 1 90); do a=$(alloc); [ "$a" = "0" ] || [ -z "$a" ] && break; sleep 1; done
el=$(printf '%.1f' "$(echo "$(date +%s.%N) - $t0" | bc)"); echo "$(ts) allocatable='$(alloc)' capacity='$(cap)' (정지 뒤 ${el}s · 조회 전 계산)"
job gpu-vectoradd-2; sleep 6
p2=$($K get pod -l job-name=gpu-vectoradd-2 -o jsonpath='{.items[0].metadata.name}'); u2=$($K get pod $p2 -o jsonpath='{.metadata.uid}')
echo "$(ts) 새 GPU Job 파드 $p2 uid=$u2 phase=$($K get pod $p2 -o jsonpath='{.status.phase}')"
$K get events --field-selector involvedObject.name=$p2 -o custom-columns=REASON:.reason,MSG:.message --no-headers | head -3
$K -n kube-system patch ds nvidia-device-plugin-daemonset --type json -p '[{"op":"remove","path":"/spec/template/spec/nodeSelector"}]' >/dev/null
t1=$(date +%s.%N); echo "$(ts) plugin 복구(nodeSelector 제거)"
$K -n kube-system rollout status ds/nvidia-device-plugin-daemonset --timeout=180s >/dev/null
echo "$(ts) plugin Ready (복구 뒤 $(printf '%.1f' "$(echo "$(date +%s.%N) - $t1" | bc)")s)"
until [ "$(alloc)" = "1" ]; do sleep 0.5; done
echo "$(ts) allocatable=1 (복구 뒤 $(printf '%.1f' "$(echo "$(date +%s.%N) - $t1" | bc)")s)"
$K wait --for=condition=complete job/gpu-vectoradd-2 --timeout=300s >/dev/null || true
echo "$(ts) Job 2 끝 (복구 뒤 $(printf '%.1f' "$(echo "$(date +%s.%N) - $t1" | bc)")s) · pod $p2 uid=$($K get pod $p2 -o jsonpath='{.metadata.uid}') (같은 uid=$( [ "$($K get pod $p2 -o jsonpath='{.metadata.uid}')" = "$u2" ] && echo 예 || echo 아니오)) phase=$($K get pod $p2 -o jsonpath='{.status.phase}') exitCode=$($K get pod $p2 -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}')"
echo "--- Job 2 로그"; $K logs $p2 | tail -3
echo "--- Job 2 이벤트"; $K get events --field-selector involvedObject.name=$p2 -o custom-columns=TIME:.lastTimestamp,REASON:.reason,MSG:.message --no-headers
} 2>&1 | tee "$REC/g34.txt"
