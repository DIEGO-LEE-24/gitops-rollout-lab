#!/usr/bin/env bash
# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1-4: 실제 판 승격을 GitOps로 — 정상(v1) → 승격(v2 · 불량) → 실패 판정 → git revert 복구.
# 모든 변경은 클러스터 안 promote.git 커밋으로만 한다(kubectl로 이미지를 바꾸지 않음). 단계마다 결과 표 한 줄(p1_lib.sh row):
#   Git SHA → Argo CD 동기화 revision → Ready 파드의 실제 이미지 → /version 응답(확인 파드 → Service) → rolloutjudge 상태 · 종료코드 → 시각.
# 불량판 동안 /version이 v1로 답하는 것은 옛 v1 파드가 계속 받아서다 — v2 성공으로 세지 않는다(Ready 파드 이미지로 대조).
source "$(dirname "$0")/p1_lib.sh"
need kubectl git jq
build_judge
stamp=$(ts)
base="$REC/p1_promote_$stamp"
watch="$base.watch.tsv"
out="$base.log"
WATCH_MAX=${WATCH_MAX:-150}   # 승격 뒤 FAILED를 기다리는 최대 초(progressDeadlineSeconds 30 + 여유)

el() { awk -v a="$(date +%s.%N)" -v b="$1" 'BEGIN{printf "%.1f", a-b}'; }
die() { fail_note "$1" "$2"; exit 1; }

# watch_line 단계 기준시각 → 관찰 한 줄을 TSV에 남기고 「STATE 종료코드」를 돌려준다.
watch_line() {
	local jr imgs ans a
	jr=$(judge_now "$base.watch.json")
	imgs=$(ready_images)
	ans=$(probe 3 | tally)
	a=$(argo_field '{.status.sync.status} {.status.health.status} {.status.sync.revision}')
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(utc)" "$(el "$2")" "$1" "$jr" "$imgs" "$ans" "${a:0:60}" >>"$watch"
	echo "$(utc) +$(el "$2")s $1 | $jr | Ready $imgs | /version $ans | argo $a" >&2
	echo "$jr"
}

{
	trap gitpf_stop EXIT
	echo "시각 $(now) · 작업 사본 $P1_WORK"
	rm -f "$P1_ROWS"
	printf 'time_utc\telapsed_s\tphase\tjudge_exit\tready_images\tversion_answers(3)\targo(sync health rev)\n' >"$watch"

	# ---- 0) 정상(v1) ----
	sha1=$(git -C "$P1_WORK" rev-parse HEAD)
	t0=$(date +%s.%N)
	for _ in $(seq 1 30); do
		jr=$(watch_line v1 "$t0")
		[ "${jr% *}" = READY ] && break
		sleep 2
	done
	row "정상(v1)" "$sha1" v1
	[ "$ROW_JUDGE" = READY ] && [ "$ROW_RC" = 0 ] || die "정상 v1" "rolloutjudge가 READY가 아님: $ROW_JUDGE($ROW_RC)"
	[ "$ROW_REV" = "$sha1" ] || die "정상 v1" "Argo revision ${ROW_REV:0:7} ≠ Git ${sha1:0:7}"
	case "$ROW_ANS" in v1×10*) ;; *) die "정상 v1" "/version 응답이 v1×10이 아님: $ROW_ANS" ;; esac

	# ---- 1) 승격: 이미지 태그 한 줄을 v2로 바꾸는 커밋 ----
	sed -i "s#image: $IMG:v1#image: $IMG:v2#" "$P1_WORK/deployment.yaml"
	grep -q "image: $IMG:v2" "$P1_WORK/deployment.yaml" || die "승격" "deployment.yaml 태그 변경 실패"
	git_commit "verify v2로 승격"
	sha2=$(git -C "$P1_WORK" rev-parse HEAD)
	echo "승격 커밋 차이:"; git -C "$P1_WORK" show --stat --oneline "$sha2" | cat
	t_push=$(date +%s.%N); utc_push=$(utc)
	git_push
	argo_refresh
	wait_synced "$sha2" 180 || die "승격" "Argo CD가 v2 커밋 ${sha2:0:7}로 동기화하지 않음: $(argo_field '{.status.sync.status} {.status.conditions}')"
	s_sync=$(el "$t_push")
	echo "$(utc) Argo CD 동기화 완료 ${sha2:0:7} (push 뒤 ${s_sync}초)"

	s_prog="" ans_prog="" imgs_prog="" s_fail=""
	end=$(( $(date +%s) + WATCH_MAX ))
	while [ "$(date +%s)" -lt "$end" ]; do
		jr=$(watch_line v2 "$t_push")
		case "${jr% *}" in
			PROGRESSING)
				if [ -z "$s_prog" ]; then
					s_prog=$(el "$t_push")
					ans_prog=$(tail -1 "$watch" | cut -f6)
					imgs_prog=$(tail -1 "$watch" | cut -f5)
				fi ;;
			FAILED) s_fail=$(el "$t_push"); break ;;
			READY) ;;   # 불량판이라 오면 안 된다 — 아래 확인에서 실패로 잡힌다
		esac
		sleep 1
	done
	[ -n "$s_fail" ] || die "실패 v2" "${WATCH_MAX}초 안에 FAILED가 안 나옴(마지막 $jr)"$'\n'"$(tail -n 5 "$watch")"
	# Argo CD 건강 상태가 Degraded로 바뀌는지(관찰만 · 최대 30초)
	ah=""
	for _ in $(seq 1 15); do
		ah=$(argo_field '{.status.health.status}')
		[ "$ah" = Degraded ] && break
		sleep 2
	done
	row "실패(v2)" "$sha2" v2
	cond=$("${KC[@]}" -n "$NS_APP" get deploy "$APP" -o jsonpath='{.status.conditions[?(@.type=="Progressing")].reason}: {.status.conditions[?(@.type=="Progressing")].message}')
	[ -n "$s_prog" ] || die "실패 v2" "FAILED 전에 PROGRESSING을 못 봄"
	[ "$ROW_JUDGE" = FAILED ] && [ "$ROW_RC" = 3 ] || die "실패 v2" "rolloutjudge가 FAILED(3)가 아님: $ROW_JUDGE($ROW_RC)"
	[ "$ROW_REV" = "$sha2" ] || die "실패 v2" "Argo revision ${ROW_REV:0:7} ≠ v2 커밋 ${sha2:0:7}"
	case "$ROW_ANS" in *v2*) die "실패 v2" "불량판 v2가 /version에 답함(준비 안 된 파드가 Service에 들어감?): $ROW_ANS" ;; esac
	note "실패 경과" "push ${utc_push} → Argo 동기화 +${s_sync}s → rolloutjudge PROGRESSING 첫 관찰 +${s_prog}s(그때 Ready ${imgs_prog} · /version ${ans_prog}) → FAILED(3) 첫 관찰 +${s_fail}s · progressDeadlineSeconds 30"
	note "실패 해석" "Argo CD는 v2 커밋 ${sha2:0:7}를 동기화했고(sync Synced · health ${ah}) Deployment 조건은 ${cond:0:160} · /version ${ROW_ANS}는 옛 v1 파드의 응답이라 v2 성공으로 세지 않음(v2 Ready 파드 0)"

	# ---- 2) 복구: 클러스터 안 Git에서 v2 커밋을 git revert ----
	git -C "$P1_WORK" -c user.name=p1-lab -c user.email=p1-lab@localhost revert --no-edit "$sha2" >/dev/null
	sha3=$(git -C "$P1_WORK" rev-parse HEAD)
	grep -q "image: $IMG:v1" "$P1_WORK/deployment.yaml" || die "복구" "revert 뒤 태그가 v1이 아님"
	t_rev=$(date +%s.%N); utc_rev=$(utc)
	git_push
	argo_refresh
	wait_synced "$sha3" 180 || die "복구" "Argo CD가 revert 커밋 ${sha3:0:7}로 동기화하지 않음"
	s_sync3=$(el "$t_rev")
	s_ready=""
	end=$(( $(date +%s) + 120 ))
	while [ "$(date +%s)" -lt "$end" ]; do
		jr=$(watch_line revert "$t_rev")
		if [ "${jr% *}" = READY ]; then s_ready=$(el "$t_rev"); break; fi
		sleep 1
	done
	[ -n "$s_ready" ] || die "복구" "120초 안에 READY가 안 나옴(마지막 $jr)"
	ah3=""
	for _ in $(seq 1 30); do
		ah3=$(argo_field '{.status.health.status}')
		[ "$ah3" = Healthy ] && break
		sleep 2
	done
	row "복구(revert)" "$sha3" revert
	[ "$ROW_JUDGE" = READY ] && [ "$ROW_RC" = 0 ] || die "복구" "rolloutjudge가 READY가 아님: $ROW_JUDGE($ROW_RC)"
	[ "$ROW_REV" = "$sha3" ] || die "복구" "Argo revision ${ROW_REV:0:7} ≠ revert 커밋 ${sha3:0:7}"
	case "$ROW_ANS" in v1×10*) ;; *) die "복구" "/version 응답이 v1×10이 아님: $ROW_ANS" ;; esac
	[ "$ah3" = Healthy ] || die "복구" "Argo CD 건강 상태가 Healthy가 아님: $ah3"
	note "복구 경과" "git revert ${sha3:0:7} push ${utc_rev} → Argo 동기화 +${s_sync3}s → rolloutjudge READY(0) +${s_ready}s → Argo ${ah3}"

	echo "promote.git 이력:"; git -C "$P1_WORK" log --oneline --format='%h %s' | cat
	echo "결과 표:"; column -t -s $'\t' "$P1_ROWS" 2>/dev/null || cat "$P1_ROWS"
	"${KC[@]}" -n "$NS_APP" get deploy,rs,pods -o wide
	"${KC[@]}" -n "$NS_APP" rollout history deploy/"$APP" || true
} 2>&1 | tee "$out"
echo "기록: $out"
