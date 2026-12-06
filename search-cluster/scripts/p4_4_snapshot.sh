#!/usr/bin/env bash
# P4-4: S3 스냅숏 → 색인 삭제(운영자 실수 흉내) → 복원 → 문서 수 · 표본 질의 체크섬 대조.
# 저장소는 클러스터 안 S3 호환 서버(P2와 같은 Versity Gateway) · 버킷 p4-snapshots.
source "$(dirname "$0")/p4_lib.sh"
wait_green 120 || fail green "시작 상태가 green이 아님"

repo_body="{\"type\":\"s3\",\"settings\":{\"bucket\":\"$BUCKET\",\"base_path\":\"p4-search\",\"client\":\"default\"}}"
osreq PUT "/_snapshot/$REPO" "$repo_body" >"$OUT/p4_4_repo.json" || fail repo "저장소 등록 실패: $(cat "$OUT/p4_4_repo.json")"
osreq POST "/_snapshot/$REPO/_verify" >"$OUT/p4_4_verify.json" || fail repo-verify "저장소 확인 실패: $(cat "$OUT/p4_4_verify.json")"
note snapshot-repo "$REPO(type s3 · bucket $BUCKET · base_path p4-search · endpoint s3.p4-search.svc:7070 · path-style) · _verify 노드 $(jq -r '.nodes|length' "$OUT/p4_4_verify.json")개"

before=$("${TOOL[@]}" checksum --url "$OS" --index "$INDEX") || fail checksum "복원 전 체크섬 실패: $before"
echo "$before" >"$OUT/p4_4_checksum_before.json"
count_before=$(jq -r .count <<<"$before")
sum_before=$(jq -r .sha256 <<<"$before")
note sample-before "문서 수 $count_before · 표본 질의 5개 체크섬 $sum_before · message:timeout 총 $(jq -r .match_timeout_total <<<"$before")건 · 11-10 하루 $(jq -r .day_range_total <<<"$before")건"

t=$(epoch)
t_iso=$(now_ms)
OS_TIMEOUT=600 osreq PUT "/_snapshot/$REPO/snap-1?wait_for_completion=true" "{\"indices\":\"$INDEX\",\"include_global_state\":false}" >"$OUT/p4_4_snapshot.json" ||
	{ state p4_4_fail; fail snapshot "스냅숏 실패: $(head -c 600 "$OUT/p4_4_snapshot.json")"; }
snap_s=$(since "$t")
sst=$(jq -r '.snapshot.state' "$OUT/p4_4_snapshot.json")
osreq GET "/_snapshot/$REPO/snap-1/_status" >"$OUT/p4_4_snapshot_status.json" || true
size=$(jq -r '.snapshots[0].stats.total.size_in_bytes // empty' "$OUT/p4_4_snapshot_status.json")
files=$(jq -r '.snapshots[0].stats.total.file_count // empty' "$OUT/p4_4_snapshot_status.json")
s3cli s3 ls "s3://$BUCKET/" --recursive --summarize >"$OUT/p4_4_bucket_ls.txt" 2>&1 || true
objs=$(awk '/Total Objects:/{print $3}' "$OUT/p4_4_bucket_ls.txt")
osize=$(awk '/Total Size:/{print $3}' "$OUT/p4_4_bucket_ls.txt")
note snapshot "$t_iso snap-1 state=$sst · 요청~완료 ${snap_s}초(서버 duration_in_millis $(jq -r '.snapshot.duration_in_millis' "$OUT/p4_4_snapshot.json")) · 샤드 $(jq -r '.snapshot.shards|"\(.successful)/\(.total) 성공 · 실패 \(.failed)"' "$OUT/p4_4_snapshot.json") · 파일 $files개 · ${size}B · 버킷 객체 $objs개 · ${osize}B"
kv snapshot_seconds "$snap_s"
[ "$sst" = SUCCESS ] || fail snapshot "상태 $sst"

# 운영자 실수 흉내: 색인 삭제
t_del=$(now_ms)
osreq DELETE "/$INDEX" >"$OUT/p4_4_delete.json" || fail delete "색인 삭제 실패"
gone_code=$(curl -s -o /dev/null -w '%{http_code}' "$OS/$INDEX/_count")
note index-deleted "$t_del DELETE /$INDEX → $(jq -c . "$OUT/p4_4_delete.json") · 직후 GET /$INDEX/_count HTTP $gone_code"
[ "$gone_code" = 404 ] || fail delete "삭제 뒤 _count가 404가 아님($gone_code)"

t=$(epoch)
t_iso=$(now_ms)
OS_TIMEOUT=600 osreq POST "/_snapshot/$REPO/snap-1/_restore?wait_for_completion=true" "{\"indices\":\"$INDEX\",\"include_global_state\":false}" >"$OUT/p4_4_restore.json" ||
	{ state p4_4_fail; fail restore "복원 실패: $(head -c 600 "$OUT/p4_4_restore.json")"; }
restore_s=$(since "$t")
wait_green 300 || { state p4_4_fail; fail green "복원 뒤 green이 되지 않음"; }
green_s=$(since "$t")
osreq POST "/$INDEX/_refresh" >/dev/null
after=$("${TOOL[@]}" checksum --url "$OS" --index "$INDEX") || fail checksum "복원 뒤 체크섬 실패: $after"
echo "$after" >"$OUT/p4_4_checksum_after.json"
count_after=$(jq -r .count <<<"$after")
sum_after=$(jq -r .sha256 <<<"$after")
same_count=no; same_sum=no
[ "$count_after" = "$count_before" ] && same_count=yes
[ "$sum_after" = "$sum_before" ] && same_sum=yes
note restore "$t_iso 복원 요청 → 주 샤드 복원 응답 ${restore_s}초 · green ${green_s}초 · 샤드 $(jq -r '.snapshot.shards|"\(.successful)/\(.total) 성공 · 실패 \(.failed)"' "$OUT/p4_4_restore.json")"
note restore-verify "문서 수 $count_before → $count_after(같음 $same_count) · 표본 체크섬 $sum_after(같음 $same_sum)"
osreq GET "/_cat/shards/$INDEX?v&h=index,shard,prirep,state,docs,store,node" >"$OUT/p4_4_shards_after_restore.txt" || true
kv restore_seconds "$green_s"
state p4_4_after
[ "$same_count$same_sum" = yesyes ] || fail restore-verify "복원 결과가 다름: before=$before after=$after"
