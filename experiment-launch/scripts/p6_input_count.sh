#!/usr/bin/env bash
# 측정 6 보충: 새 실험 하나에서 실험마다 바뀌는 입력의 글자 수를 두 경로에서 센다(클러스터 불필요 · 실제 타이핑량 · 작성 시간 아님).
#   측정 6 실행에서는 수동 경로도 함수에 회차만 넘겼고 GitOps 경로도 준비된 폴더를 복사했다 — 아래 수는 사람이 실제로 친 양이 아니다.
#   수동  = p6_manual.sh 의 manual_run 이 실행하는 kubectl 7줄(측정 6에서 실제로 돈 명령 그대로 · "${KC[@]}" → kubectl · $ns → exp-man-1)
#   GitOps = scenarios/gpu-finetune/experiment.yaml 의 값 줄(주석 · 빈 줄 제외) + 실험 이름(폴더 이름) 1번
#   두 경로 모두 같은 Job 매니페스트(manifests/job.yaml)와 공용 YAML(LimitRange · ServiceAccount, 수동만)은 미리 준비된 것으로 보고 세지 않는다.
#   GitOps의 commit · terraform apply · push 3개 명령은 실험 내용과 무관한 고정 명령이라 따로 적는다.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
ns=exp-man-1
man=$(awk '/^manual_run\(\)/{f=1} f && /wait_job_complete/{exit} f && /"\$\{KC\[@\]\}"/' "$here/scripts/p6_manual.sh" |
	sed -E 's/^[[:space:]]+//; s/"\$\{KC\[@\]\}"/kubectl/; s/ >\/dev\/null$//; s/"\$MAN\/([^"]+)"/\1/; s#"\$P6/scenarios/gpu-finetune/manifests/job.yaml"#job.yaml#' |
	sed "s/\"\$ns\"/$ns/g; s/\$ns/$ns/g")
spec=$(grep -vE '^[[:space:]]*(#|$)' "$here/scenarios/gpu-finetune/experiment.yaml")
count() { printf '%s\n' "$1" | awk -v n="$2" '{ c += length($0) } END { printf "줄 %d · 글자 %d · 실험 이름 %d번\n", NR, c, gsub_total }' gsub_total="$(printf '%s\n' "$1" | grep -o "$2" | wc -l)"; }
echo "# 새 실험 하나에서 실험마다 바뀌는 입력의 글자 수(측정 6과 같은 GPU 실험 · 변수를 전개한 명령 기준 · 실제 타이핑량 아님 · $(date -u +%Y-%m-%dT%H:%M:%SZ))"
echo
echo "## 수동(변수를 전개한 kubectl 7줄 · p6_manual.sh manual_run)"
printf '%s\n' "$man"
echo "→ $(count "$man" "$ns")"
vals=$(printf '%s\n' "$man" | grep -oE -- '--hard=[^ ]+' | tr ',' '\n' | wc -l)
echo "→ 할당량 값 ${vals}개를 명령줄에 직접 씀(Terraform 모듈과 같은 값이어야 함) · RoleBinding의 서비스 계정에도 네임스페이스 이름을 다시 씀"
echo
echo "## GitOps(experiment.yaml 본문 값 줄 · 폴더 이름과 고정 명령은 따로)"
echo "폴더: experiments/gpu-ft-1/"
printf '%s\n' "$spec"
echo "→ 줄 $(printf '%s\n' "$spec" | wc -l) · 글자 $(printf '%s' "$spec" | tr -d '\n' | wc -m) · 실험 이름 1번(폴더) · 네임스페이스 · 할당량 · 권한은 Terraform 모듈이 이 값에서 만듦"
echo "→ 고정 명령 3개: git commit · terraform apply · git push(실험마다 바뀌는 내용 없음)"
