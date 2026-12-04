# [Claude 준비] 스크립트 공용 함수(Git Bash). 각 b*.sh가 source 한다.
set -euo pipefail
# 사용자 폴더에 푼 도구(UAC 없이 · 12-04): Go · Terraform · kind
for _d in /c/DevRestore/_tools/go/bin /c/DevRestore/_tools/bin; do [ -d "$_d" ] && PATH="$_d:$PATH"; done
export PATH GOTOOLCHAIN=local
LAB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REC="$LAB/기록"
mkdir -p "$REC"
CLUSTER=rollout-lab
CTX=kind-rollout-lab
NS_APP=lab-app
ARGOCD_VERSION=v3.6.4
ARGOCD_CORE_URL="https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/core-install.yaml"
KC=(kubectl --context "$CTX")

ts() { date +%Y%m%d_%H%M%S; }
now() { date +%Y-%m-%dT%H:%M:%S%z; }

need() {
	local missing=0 t
	for t in "$@"; do
		if ! command -v "$t" >/dev/null 2>&1; then
			echo "없음: $t — 내려받기_필요목록.md 참고(설치는 사용자 허락 뒤)" >&2
			missing=1
		fi
	done
	[ "$missing" -eq 0 ] || exit 127
}

free_mb() {
	# Windows(Git Bash)는 PowerShell 값, Linux(CI 러너)는 /proc/meminfo의 MemAvailable(12-05 CI 초안용으로 나눔)
	if command -v powershell.exe >/dev/null 2>&1; then
		powershell.exe -NoProfile -Command "[math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)" | tr -d '\r'
	else
		awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo
	fi
}

# 빈 메모리가 $1 MB 미만이면 멈춘다(클러스터 단계는 무겁다).
need_mem() {
	local f
	f=$(free_mb)
	if [ "$f" -lt "$1" ]; then
		echo "빈 메모리 ${f}MB < ${1}MB — 다른 프로그램을 닫고 다시 실행" >&2
		exit 75
	fi
	echo "빈 메모리 ${f}MB (기준 ${1}MB)"
}
