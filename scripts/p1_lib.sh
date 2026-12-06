# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1(실제 판 승격을 GitOps로) 공용 함수. 각 p1_*.sh가 source 한다.
# lib.sh(B 공용)를 그대로 불러 쓰고, P1에만 필요한 것만 더한다. B 스크립트는 이 파일을 쓰지 않는다.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

APP=verify
IMG=promote-verify
PROMOTE_REPO=promote.git
GIT_PF_PORT=19419
P1_WORK="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/p1-promote-git"   # 클러스터 안 promote.git의 작업 사본(단계 사이에 유지)
P1_ROWS="$REC/p1_promote_rows.tsv"                          # 결과 표(단계마다 한 줄)
SVC_URL="http://verify.lab-app.svc.cluster.local/version"
JUDGE="$LAB/rolloutjudge/rolloutjudge.exe"

utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# GitHub Actions 주석 값 이스케이프(% · CR · LF).
_esc() { local s=${1//'%'/'%25'}; s=${s//$'\r'/'%0D'}; s=${s//$'\n'/'%0A'}; printf '%s' "$s"; }

# note 제목 내용 — CI에선 ::notice(공개 API로 읽힘), 로컬에선 그냥 출력. 제목에 : , 를 넣지 않는다.
note() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice title=P1 $1::$(_esc "$2")"; else echo "[P1 $1] $2"; fi
}
fail_note() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error title=P1 $1::$(_esc "$2")"; else echo "[P1 오류 $1] $2" >&2; fi
}

build_judge() {
	if [ ! -x "$JUDGE" ]; then
		need go
		(cd "$LAB/rolloutjudge" && go build -o rolloutjudge.exe .)
	fi
}

# judge_now 저장파일 → 「STATE 종료코드」를 찍는다(판정 이유는 저장파일.judge.txt).
judge_now() {
	local f=$1 rc
	"${KC[@]}" -n "$NS_APP" get deploy "$APP" -o json >"$f"
	set +e
	"$JUDGE" -f "$f" >"$f.judge.txt" 2>&1
	rc=$?
	set -e
	echo "$(awk '{print $1; exit}' "$f.judge.txt") $rc"
}

# 준비(Ready)된 파드의 실제 이미지(containerStatuses) 집계 — 예: 「promote-verify:v1×2」. 준비 안 된 파드는 따로 센다.
ready_images() {
	"${KC[@]}" -n "$NS_APP" get pods -l app="$APP" -o json | jq -r '
		[.items[] | select(.metadata.deletionTimestamp == null)
		 | {ready: ([.status.conditions[]? | select(.type=="Ready") | .status][0] == "True"),
		    image: ((.status.containerStatuses // [])[0].image // .spec.containers[0].image | sub("^docker.io/library/"; ""))}]
		| (map(select(.ready)) | group_by(.image) | map("\(.[0].image)×\(length)") | join(" + ")) as $r
		| (map(select(.ready | not)) | group_by(.image) | map("\(.[0].image)×\(length)") | join(" + ")) as $n
		| (if $r == "" then "없음" else $r end) + (if $n == "" then "" else " (준비 안 됨: " + $n + ")" end)'
}

# 준비된 파드의 이미지 ID(앞 12자) — 같은 태그라도 실제 내용이 같은지 대조용.
ready_image_ids() {
	"${KC[@]}" -n "$NS_APP" get pods -l app="$APP" -o json | jq -r '
		[.items[] | select(.metadata.deletionTimestamp == null)
		 | select([.status.conditions[]? | select(.type=="Ready") | .status][0] == "True")
		 | (.status.containerStatuses[0].imageID | sub("^.*sha256:"; "") | .[0:12])] | unique | join(",")'
}

# probe 횟수 → 확인 파드에서 Service 주소로 /version을 부른 원자료(한 줄 = 본문<TAB>응답 파드).
probe() {
	"${KC[@]}" -n p1-probe exec deploy/prober -- /verify -get "$SVC_URL" -count "$1" 2>&1 || true
}
# 원자료 → 「v1×10 (파드 2개)」
tally() {
	awk -F'\t' '{n[$1]++; if ($1 != "ERR") p[$2]=1} END {
		s=""; for (k in n) s = s (s==""?"":" · ") k "×" n[k];
		c=0; for (k in p) c++; printf "%s (응답 파드 %d개)", s, c }'
}

argo_field() { "${KC[@]}" -n argocd get application "$APP" -o jsonpath="$1" 2>/dev/null || true; }

# 클러스터 안 git 서버로 가는 포트 포워딩(push할 때만 연다).
gitpf_start() {
	"${KC[@]}" -n gitsrv port-forward svc/gitsrv "$GIT_PF_PORT":9418 >/dev/null 2>&1 &
	GITPF_PID=$!
	local i
	for i in $(seq 1 20); do
		if git ls-remote "git://127.0.0.1:$GIT_PF_PORT/$PROMOTE_REPO" >/dev/null 2>&1; then return 0; fi
		sleep 0.5
	done
	echo "git 서버 포트 포워딩 실패" >&2
	return 1
}
gitpf_stop() { [ -n "${GITPF_PID:-}" ] && kill "$GITPF_PID" 2>/dev/null || true; GITPF_PID=""; }

# git_push — 작업 사본의 main을 클러스터 안 promote.git으로 보낸다(force 아님).
git_push() {
	gitpf_start
	git -C "$P1_WORK" push -q "git://127.0.0.1:$GIT_PF_PORT/$PROMOTE_REPO" main
	gitpf_stop
}

git_commit() { # 메시지
	git -C "$P1_WORK" -c user.name=p1-lab -c user.email=p1-lab@localhost commit -q -am "$1"
}

# Git webhook 대신: Argo CD에 즉시 다시 비교하라고 알린다.
argo_refresh() {
	"${KC[@]}" -n argocd annotate application "$APP" argocd.argoproj.io/refresh=hard --overwrite >/dev/null
}

# wait_synced SHA 제한초 — Argo CD가 그 커밋으로 동기화를 끝낼 때까지(Synced · 동기화 작업 Succeeded · 두 revision 모두 SHA).
wait_synced() {
	local sha=$1 end=$(( $(date +%s) + $2 )) n=0 s
	while [ "$(date +%s)" -lt "$end" ]; do
		s=$(argo_field '{.status.sync.status}|{.status.sync.revision}|{.status.operationState.phase}|{.status.operationState.syncResult.revision}')
		if [ "$s" = "Synced|$sha|Succeeded|$sha" ]; then return 0; fi
		n=$((n + 1))
		if [ $((n % 5)) -eq 0 ]; then echo "$(utc) Argo 대기 ${s}"; argo_refresh; fi
		sleep 2
	done
	echo "Argo CD가 ${2}초 안에 ${sha:0:7}로 동기화하지 않음(마지막: $s)" >&2
	return 1
}

# row 단계 gitSHA — 지금 상태로 결과 표 한 줄을 남기고 notice로도 보낸다(판정 파일은 $REC/p1_<단계>.json).
row() {
	local phase=$1 sha=$2 tag=$3 jr rev imgs ids ans t
	jr=$(judge_now "$REC/p1_$tag.json")
	rev=$(argo_field '{.status.sync.revision}')
	imgs=$(ready_images)
	ids=$(ready_image_ids)
	probe 10 >"$REC/p1_$tag.probe.txt"
	ans=$(tally <"$REC/p1_$tag.probe.txt")
	t=$(utc)
	[ -s "$P1_ROWS" ] || printf '단계\tGit SHA\tArgo 동기화 revision\tReady 파드 이미지\t이미지 ID\t/version 응답(10회)\trolloutjudge\t시각(UTC)\n' >"$P1_ROWS"
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$phase" "${sha:0:7}" "${rev:0:7}" "$imgs" "$ids" "$ans" "${jr% *}(${jr#* })" "$t" >>"$P1_ROWS"
	note "표 $phase" "git ${sha:0:7} → argo ${rev:0:7} → Ready ${imgs} [${ids}] → /version ${ans} → rolloutjudge ${jr% *}(${jr#* }) → ${t}"
	ROW_JUDGE=${jr% *}
	ROW_RC=${jr#* }
	ROW_REV=$rev
	ROW_ANS=$ans
}
