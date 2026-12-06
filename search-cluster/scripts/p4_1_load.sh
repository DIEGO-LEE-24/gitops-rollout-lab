#!/usr/bin/env bash
# P4-1: 색인 템플릿(주 샤드 3 · 복제 1) → 색인 생성 → 합성 문서 _bulk 적재 → 문서 수 · 시간 · 저장 크기 · 샤드 배치.
source "$(dirname "$0")/p4_lib.sh"
DOCS=${P4_DOCS:-200000}

osreq PUT "/_index_template/p4-events" "$(cat "$P4/opensearch/index-template.json")" >"$OUT/p4_1_template.json" ||
	fail template "템플릿 등록 실패: $(cat "$OUT/p4_1_template.json")"
osreq PUT "/$INDEX" >"$OUT/p4_1_create.json" || fail index "색인 생성 실패: $(cat "$OUT/p4_1_create.json")"
settings=$(osjq "/$INDEX/_settings" ".\"$INDEX\".settings.index | \"shards=\(.number_of_shards) replicas=\(.number_of_replicas) refresh=\(.refresh_interval)\"")
note template "_index_template/p4-events(패턴 p4-events*) 적용 → $INDEX $settings"
wait_green 120 || fail green "빈 색인이 green이 되지 않음"

rm -rf "$WORK/bulk"
gen=$("${TOOL[@]}" gen --count "$DOCS" --seed 4 --chunk 5000 --out "$WORK/bulk")
echo "$gen" >"$OUT/p4_1_gen.json"
note gen "합성 문서 $(jq -r .docs <<<"$gen")건 · 조각 $(jq -r .chunks <<<"$gen")개(5000건씩) · $(jq -r .bytes <<<"$gen")바이트 · 시드 4 · NDJSON sha256 $(jq -r .sha256 <<<"$gen" | cut -c1-16)…"

t_start=$(now_ms)
if ! res=$("${TOOL[@]}" bulk --url "$OS" --index "$INDEX" --dir "$WORK/bulk"); then
	echo "$res" >"$OUT/p4_1_bulk.json"
	state p4_1_fail
	fail bulk "적재 실패: $res"
fi
echo "$res" >"$OUT/p4_1_bulk.json"
t_end=$(now_ms)
osreq POST "/$INDEX/_refresh" >/dev/null
wait_green 180 || { state p4_1_fail; fail green "적재 뒤 green이 되지 않음"; }
osreq POST "/$INDEX/_flush" >/dev/null

count=$(doc_count)
note bulk "$(jq -r '"성공 \(.docs_ok)건 · 실패 \(.docs_failed)건 · \(.seconds)초(\(.docs_per_sec)건/초) · 요청 재시도 \(.request_retries) · 항목 재시도 \(.item_retries)"' <<<"$res") · $t_start ~ $t_end"
kv load_seconds "$(jq -r .seconds <<<"$res")"
kv docs_per_sec "$(jq -r .docs_per_sec <<<"$res")"
idx=$(osreq GET "/_cat/indices/$INDEX?h=health,pri,rep,docs.count,store.size,pri.store.size&bytes=b" | tr -s ' ')
read -r health pri rep dc store pstore <<<"$idx"
note index "health=$health · pri=$pri rep=$rep · _count=$count(docs.count $dc) · store.size ${store}B($(awk -v b="$store" 'BEGIN{printf "%.1fMiB", b/1048576}')) · pri.store.size ${pstore}B($(awk -v b="$pstore" 'BEGIN{printf "%.1fMiB", b/1048576}'))"
kv doc_count_loaded "$count"
osreq GET "/_cat/shards/$INDEX?v&h=index,shard,prirep,state,docs,store,node" >"$OUT/p4_1_shards.txt"
cat "$OUT/p4_1_shards.txt"
layout=$(osreq GET "/_cat/shards/$INDEX?h=shard,prirep,node" | awk '{print $1 $2 "@" $3}' | sort | tr '\n' ' ')
per_node=$(osreq GET "/_cat/shards/$INDEX?h=node" | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')
note shards "$layout· 노드별 샤드 수 $per_node"
[ "$count" = "$DOCS" ] || fail count "문서 수 $count ≠ $DOCS"
state p4_1_loaded
