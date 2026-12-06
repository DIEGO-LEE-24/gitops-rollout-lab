#!/usr/bin/env python3
"""P4 검색 클러스터 운영 실습 도구(파이썬 표준 라이브러리만).

하위 명령
  gen       합성 문서를 _bulk NDJSON 조각 파일로 만든다(시드 고정 → 같은 입력이면 같은 바이트).
  bulk      조각 파일을 차례로 _bulk에 보낸다. 요청 429 · 5xx는 쉬었다 다시, 항목 단위 거부는 그 항목만 다시.
  qloop     정해진 속도로 검색 요청을 보내고 요청마다 CSV 한 줄(멈춤 파일이 생기면 끝).
  hwatch    _cluster/health를 짧은 간격으로 읽어 CSV 한 줄씩(멈춤 파일이 생기면 끝).
  qsum      qloop CSV 요약(구간 지정 가능) → JSON.
  hsum      hwatch CSV의 상태 전이 · 기준 시각 뒤 첫 비green · green 복귀 → JSON.
  checksum  고정 표본 질의 결과를 정규화해 SHA-256 → JSON.

결과 JSON은 표준출력 한 줄. 스크립트(scripts/p4_*.sh)가 jq로 읽어 results.env와 주석으로 옮긴다.
"""
import argparse
import csv
import glob
import hashlib
import json
import os
import random
import sys
import threading
import time
import urllib.error
import urllib.request
from collections import Counter

SERVICES = [f"svc-{i:02d}" for i in range(1, 21)]
REGIONS = ["kr-seoul", "kr-busan", "jp-tokyo", "us-east", "eu-west"]
LEVELS = (("INFO", 80), ("WARN", 15), ("ERROR", 5))
WORDS = (
    "request handled cache miss hit timeout retry upstream downstream db query slow fast "
    "user login logout payment order shipment queue consumer producer batch index search "
    "refresh flush merge shard replica node restart deploy config reload"
).split()
BASE_EPOCH = 1793491200  # 2026-11-01T00:00:00Z — 문서 i의 시각 = BASE_EPOCH + 12*i 초
STEP_SECONDS = 12

Q_HEADER = ["t", "epoch", "n", "kind", "http", "result", "took_ms", "client_ms", "hits", "shards_total", "shards_failed", "error"]
H_HEADER = ["t", "epoch", "status", "nodes", "active_primary", "active", "relocating", "initializing", "unassigned", "delayed_unassigned", "error"]


def iso_ms(epoch):
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(epoch)) + f".{int((epoch % 1) * 1000):03d}Z"


def http(method, url, body=None, ctype="application/json", timeout=30.0):
    """(상태코드, 본문 바이트). 연결 실패 · 시간 초과는 예외 그대로."""
    data = body.encode() if isinstance(body, str) else body
    headers = {"Content-Type": ctype} if data is not None else {}
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def short_err(exc_or_bytes, limit=140):
    if isinstance(exc_or_bytes, (bytes, bytearray)):
        s = exc_or_bytes.decode("utf-8", "replace")
        try:
            j = json.loads(s)
            err = j.get("error")
            if isinstance(err, dict):
                s = f"{err.get('type')}: {err.get('reason')}"
            elif err:
                s = str(err)
        except ValueError:
            pass
    else:
        s = f"{type(exc_or_bytes).__name__}: {exc_or_bytes}"
    return " ".join(s.split())[:limit].replace(",", ";")


# ---------------------------------------------------------------- gen


def make_doc(i, rng):
    r = rng.random() * 100
    level = "INFO" if r < LEVELS[0][1] else ("WARN" if r < LEVELS[0][1] + LEVELS[1][1] else "ERROR")
    if level == "ERROR":
        status = rng.choice((500, 502, 503, 504))
    elif level == "WARN":
        status = rng.choice((400, 404, 429))
    else:
        status = rng.choice((200, 200, 200, 201, 204))
    latency = int(rng.lognormvariate(3.5, 0.8)) + (500 if level == "ERROR" else 0)
    return {
        "@timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(BASE_EPOCH + STEP_SECONDS * i)),
        "seq": i,
        "service": SERVICES[rng.randrange(len(SERVICES))],
        "level": level,
        "region": REGIONS[rng.randrange(len(REGIONS))],
        "status": status,
        "latency_ms": latency,
        "user_id": f"u{rng.randrange(50000):05d}",
        "message": " ".join(rng.choice(WORDS) for _ in range(rng.randint(4, 10))),
    }


def gen_chunks(count, seed, chunk):
    """(조각 번호, 바이트) 생성기. 행동 줄 _id = 문서 번호."""
    rng = random.Random(seed)
    buf = []
    k = 0
    for i in range(count):
        buf.append('{"index":{"_id":"%d"}}\n' % i)
        buf.append(json.dumps(make_doc(i, rng), separators=(",", ":")) + "\n")
        if (i + 1) % chunk == 0:
            yield k, "".join(buf).encode()
            buf, k = [], k + 1
    if buf:
        yield k, "".join(buf).encode()


def cmd_gen(a):
    os.makedirs(a.out, exist_ok=True)
    h = hashlib.sha256()
    total = 0
    n = 0
    for k, data in gen_chunks(a.count, a.seed, a.chunk):
        with open(os.path.join(a.out, f"bulk_{k:05d}.ndjson"), "wb") as f:
            f.write(data)
        h.update(data)
        total += len(data)
        n += 1
    print(json.dumps({"docs": a.count, "chunks": n, "bytes": total, "seed": a.seed, "sha256": h.hexdigest()}))


# ---------------------------------------------------------------- bulk


def cmd_bulk(a):
    files = sorted(glob.glob(os.path.join(a.dir, "bulk_*.ndjson")))
    if not files:
        print(json.dumps({"error": "조각 파일 없음", "dir": a.dir}))
        return 1
    url = f"{a.url}/{a.index}/_bulk"
    t0 = time.monotonic()
    ok_docs = failed_docs = req_retries = item_retries = took_sum = 0
    for path in files:
        with open(path, "rb") as f:
            lines = f.read().splitlines(keepends=True)
        pairs = [lines[j] + lines[j + 1] for j in range(0, len(lines), 2)]
        for attempt in range(a.item_attempts):
            body = b"".join(pairs)
            resp = None
            for r_try in range(8):
                try:
                    st, raw = http("POST", url, body, "application/x-ndjson", timeout=a.timeout)
                except Exception as e:  # 연결 끊김 · 시간 초과
                    st, raw = 0, short_err(e).encode()
                if st == 200:
                    resp = json.loads(raw)
                    break
                req_retries += 1
                time.sleep(min(2 ** r_try, 10))
            if resp is None:
                print(json.dumps({"error": "bulk 요청 실패", "file": os.path.basename(path), "last": raw[:300].decode("utf-8", "replace")}))
                return 1
            took_sum += resp.get("took", 0)
            retry_pairs = []
            for pair, item in zip(pairs, resp["items"]):
                res = next(iter(item.values()))
                if res.get("status", 500) < 300:
                    ok_docs += 1
                elif res.get("status") in (429, 503) and attempt + 1 < a.item_attempts:
                    retry_pairs.append(pair)
                else:
                    failed_docs += 1
            if not retry_pairs:
                break
            item_retries += len(retry_pairs)
            pairs = retry_pairs
            time.sleep(1 + attempt)
    sec = time.monotonic() - t0
    out = {
        "docs_ok": ok_docs,
        "docs_failed": failed_docs,
        "chunks": len(files),
        "seconds": round(sec, 2),
        "docs_per_sec": round(ok_docs / sec, 1) if sec > 0 else None,
        "request_retries": req_retries,
        "item_retries": item_retries,
        "took_ms_sum": took_sum,
    }
    print(json.dumps(out))
    return 0 if failed_docs == 0 else 1


# ---------------------------------------------------------------- qloop


def query_for(n):
    """요청 번호 n → (종류, 본문). 네 종류를 돌아가며."""
    svc = SERVICES[n % len(SERVICES)]
    k = n % 4
    if k == 0:
        return "filter_sort", {
            "size": 10,
            "query": {"bool": {"filter": [{"term": {"service": svc}}, {"range": {"status": {"gte": 500}}}]}},
            "sort": [{"seq": "desc"}],
        }
    if k == 1:
        return "terms_agg", {"size": 0, "aggs": {"by_level": {"terms": {"field": "level"}}}}
    if k == 2:
        return "match", {"size": 5, "query": {"match": {"message": "timeout retry"}}}
    day = 1 + (n // 4) % 27
    return "range_pct", {
        "size": 0,
        "query": {"range": {"@timestamp": {"gte": f"2026-11-{day:02d}T00:00:00Z", "lt": f"2026-11-{day + 1:02d}T00:00:00Z"}}},
        "aggs": {"p95": {"percentiles": {"field": "latency_ms", "percents": [95]}}},
    }


def run_search(url, index, n, timeout):
    kind, body = query_for(n)
    wall = time.time()
    t0 = time.monotonic()
    status, result, took, hits, s_tot, s_fail, err = 0, "fail", "", "", "", "", ""
    try:
        status, raw = http("POST", f"{url}/{index}/_search", json.dumps(body), timeout=timeout)
        if status == 200:
            r = json.loads(raw)
            took = r.get("took", "")
            sh = r.get("_shards", {})
            s_tot, s_fail = sh.get("total", ""), sh.get("failed", 0)
            tot = r.get("hits", {}).get("total", "")
            hits = tot.get("value", "") if isinstance(tot, dict) else tot
            if s_fail == 0 and not r.get("timed_out"):
                result = "ok"
            else:
                result = "partial"
                fails = sh.get("failures") or []
                err = short_err(json.dumps({"error": (fails[0].get("reason") if fails else "timed_out")}).encode())
        else:
            err = short_err(raw)
    except Exception as e:
        err = short_err(e)
    client_ms = (time.monotonic() - t0) * 1000
    return [iso_ms(wall), f"{wall:.3f}", n, kind, status, result, took, f"{client_ms:.1f}", hits, s_tot, s_fail, err]


def cmd_qloop(a):
    lock = threading.Lock()
    f = open(a.out, "w", newline="")
    w = csv.writer(f)
    w.writerow(Q_HEADER)
    f.flush()

    def one(n):
        row = run_search(a.url, a.index, n, a.timeout)
        with lock:
            w.writerow(row)
            f.flush()

    interval = 1.0 / a.rate
    deadline = time.monotonic() + a.max_seconds
    nxt = time.monotonic()
    threads = []
    n = 0
    while not os.path.exists(a.stop_file) and time.monotonic() < deadline:
        th = threading.Thread(target=one, args=(n,), daemon=True)
        th.start()
        threads.append(th)
        n += 1
        nxt += interval
        delay = nxt - time.monotonic()
        if delay > 0:
            time.sleep(delay)
        else:
            nxt = time.monotonic()  # 밀렸으면 몰아서 보내지 않고 다음 칸부터
        threads = [t for t in threads if t.is_alive()]
    for th in threads:
        th.join(a.timeout + 2)
    f.close()
    return 0


# ---------------------------------------------------------------- hwatch


def cmd_hwatch(a):
    f = open(a.out, "w", newline="")
    w = csv.writer(f)
    w.writerow(H_HEADER)
    f.flush()
    deadline = time.monotonic() + a.max_seconds
    nxt = time.monotonic()
    url = f"{a.url}/_cluster/health?cluster_manager_timeout={a.cm_timeout}"
    while not os.path.exists(a.stop_file) and time.monotonic() < deadline:
        wall = time.time()
        row = [iso_ms(wall), f"{wall:.3f}"] + [""] * 9
        try:
            st, raw = http("GET", url, timeout=a.timeout)
            if st == 200:
                h = json.loads(raw)
                row[2:10] = [
                    h.get("status"),
                    h.get("number_of_nodes"),
                    h.get("active_primary_shards"),
                    h.get("active_shards"),
                    h.get("relocating_shards"),
                    h.get("initializing_shards"),
                    h.get("unassigned_shards"),
                    h.get("delayed_unassigned_shards"),
                ]
            else:
                row[2] = f"http{st}"
                row[10] = short_err(raw)
        except Exception as e:
            row[2] = "error"
            row[10] = short_err(e)
        w.writerow(row)
        f.flush()
        nxt += a.interval
        delay = nxt - time.monotonic()
        if delay > 0:
            time.sleep(delay)
        else:
            nxt = time.monotonic()
    f.close()
    return 0


# ---------------------------------------------------------------- 요약


def _valid(row):
    try:
        float(row.get("epoch") or "")
    except ValueError:
        return False
    return bool(row.get("t")) and (row.get("result") is not None or row.get("status") is not None)


def read_csv(path):
    """다른 프로세스가 아직 쓰는 중인 마지막 줄(잘린 줄)은 건너뛴다."""
    with open(path, newline="") as f:
        return [r for r in csv.DictReader(f) if _valid(r)]


def pct(values, p):
    if not values:
        return None
    s = sorted(values)
    k = min(len(s) - 1, max(0, int(round(p / 100.0 * (len(s) - 1)))))
    return round(s[k], 1)


def qsummary(rows, t_from=None, t_to=None):
    sel = [r for r in rows if (t_from is None or float(r["epoch"]) >= t_from) and (t_to is None or float(r["epoch"]) <= t_to)]
    sel.sort(key=lambda r: float(r["epoch"]))
    c = Counter(r["result"] for r in sel)
    errs = Counter((r["error"] or r["http"]).split(":")[0] for r in sel if r["result"] != "ok")
    lat_ok = [float(r["client_ms"]) for r in sel if r["result"] == "ok"]
    bad = [r for r in sel if r["result"] != "ok"]
    # 가장 긴 연속 비정상 구간(첫 실패 시작 ~ 마지막 실패 시작, 요청 수)
    longest_n, longest_s, cur = 0, 0.0, []
    for r in sel + [None]:
        if r is not None and r["result"] != "ok":
            cur.append(r)
            continue
        if cur and len(cur) > longest_n:
            longest_n = len(cur)
            longest_s = round(float(cur[-1]["epoch"]) - float(cur[0]["epoch"]), 2)
        cur = []
    span = round(float(sel[-1]["epoch"]) - float(sel[0]["epoch"]), 1) if len(sel) > 1 else 0.0
    return {
        "requests": len(sel),
        "ok": c.get("ok", 0),
        "partial": c.get("partial", 0),
        "failed": c.get("fail", 0),
        "span_s": span,
        "rate_per_s": round(len(sel) / span, 2) if span else None,
        "ok_p50_ms": pct(lat_ok, 50),
        "ok_p95_ms": pct(lat_ok, 95),
        "ok_max_ms": round(max(lat_ok), 1) if lat_ok else None,
        "first_bad": bad[0]["t"] if bad else None,
        "last_bad": bad[-1]["t"] if bad else None,
        "longest_bad_streak": longest_n,
        "longest_bad_streak_s": longest_s,
        "errors": dict(errs.most_common(6)),
    }


def transitions(rows):
    out = []
    for r in rows:
        if not out or out[-1]["status"] != r["status"]:
            out.append({"t": r["t"], "epoch": float(r["epoch"]), "status": r["status"], "nodes": r["nodes"]})
    return out


def hsummary(rows, t0=None):
    rows = sorted(rows, key=lambda r: float(r["epoch"]))
    tr = transitions(rows)
    base = t0 if t0 is not None else (float(rows[0]["epoch"]) if rows else 0.0)
    out = {
        "polls": len(rows),
        "errors": sum(1 for r in rows if r["status"] not in ("green", "yellow", "red")),
        "statuses": dict(Counter(r["status"] for r in rows)),
        "min_nodes": min((int(r["nodes"]) for r in rows if r["nodes"]), default=None),
        "transitions": [dict(t, rel_s=round(t["epoch"] - base, 2)) for t in tr],
        "transitions_text": " → ".join(f"{t['status']}@{t['t'][11:23]}({t['epoch'] - base:+.1f}s,n={t['nodes'] or '-'})" for t in tr),
        "first_non_green": None,
        "first_non_green_s": None,
        "green_again": None,
        "green_again_s": None,
    }
    if t0 is not None:
        after = [r for r in rows if float(r["epoch"]) >= t0]
        bad_i = next((i for i, r in enumerate(after) if r["status"] != "green"), None)
        if bad_i is not None:
            out["first_non_green"] = after[bad_i]["t"]
            out["first_non_green_s"] = round(float(after[bad_i]["epoch"]) - t0, 2)
            g = next((r for r in after[bad_i:] if r["status"] == "green"), None)
            if g is not None:
                out["green_again"] = g["t"]
                out["green_again_s"] = round(float(g["epoch"]) - t0, 2)
    return out


def cmd_qsum(a):
    print(json.dumps(qsummary(read_csv(a.csv), a.t_from, a.t_to), ensure_ascii=False))


def cmd_hsum(a):
    s = hsummary(read_csv(a.csv), a.t0)
    if not a.full:
        s.pop("transitions")
    print(json.dumps(s, ensure_ascii=False))


# ---------------------------------------------------------------- checksum

SAMPLE = [
    ("errors_by_seq", {"size": 100, "query": {"term": {"level": "ERROR"}}, "sort": [{"seq": "asc"}], "_source": ["seq", "service", "status", "latency_ms"]}),
    ("svc_latency_sum", {"size": 0, "aggs": {"svc": {"terms": {"field": "service", "size": 50, "order": {"_key": "asc"}}, "aggs": {"lat": {"sum": {"field": "latency_ms"}}}}}}),
    ("match_timeout_total", {"size": 0, "track_total_hits": True, "query": {"match": {"message": "timeout"}}}),
    ("day_range_total", {"size": 0, "track_total_hits": True, "query": {"range": {"@timestamp": {"gte": "2026-11-10T00:00:00Z", "lt": "2026-11-11T00:00:00Z"}}}}),
    ("top_5xx_latency", {"size": 20, "query": {"range": {"status": {"gte": 500}}}, "sort": [{"latency_ms": "desc"}, {"seq": "asc"}], "_source": ["seq", "latency_ms", "status"]}),
]


def normalize(name, resp):
    """검색 응답에서 결과 값만 남긴다(took · 샤드 · 점수 같은 실행마다 다른 값 제외)."""
    if "aggregations" in resp:
        b = resp["aggregations"]["svc"]["buckets"]
        return [[x["key"], x["doc_count"], x["lat"]["value"]] for x in b]
    if resp.get("hits", {}).get("hits"):
        return [[h["_id"], h["_source"]] for h in resp["hits"]["hits"]]
    tot = resp["hits"]["total"]
    return tot["value"] if isinstance(tot, dict) else tot


def digest(parts):
    return hashlib.sha256(json.dumps(parts, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def cmd_checksum(a):
    parts = {}
    for name, body in SAMPLE:
        st, raw = http("POST", f"{a.url}/{a.index}/_search", json.dumps(body), timeout=30)
        if st != 200:
            print(json.dumps({"error": f"{name} http {st}", "detail": short_err(raw)}))
            return 1
        r = json.loads(raw)
        if r.get("_shards", {}).get("failed", 0):
            print(json.dumps({"error": f"{name} 샤드 실패", "shards": r["_shards"]}))
            return 1
        parts[name] = normalize(name, r)
    st, raw = http("GET", f"{a.url}/{a.index}/_count", timeout=30)
    count = json.loads(raw).get("count") if st == 200 else None
    print(json.dumps({
        "sha256": digest(parts),
        "count": count,
        "part_sha256": {k: digest(v)[:12] for k, v in parts.items()},
        "match_timeout_total": parts["match_timeout_total"],
        "day_range_total": parts["day_range_total"],
        "first_error_seq": parts["errors_by_seq"][0][1]["seq"] if parts["errors_by_seq"] else None,
    }))
    return 0


# ---------------------------------------------------------------- main


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = p.add_subparsers(dest="cmd", required=True)

    g = sp.add_parser("gen")
    g.add_argument("--count", type=int, default=200000)
    g.add_argument("--seed", type=int, default=4)
    g.add_argument("--chunk", type=int, default=5000)
    g.add_argument("--out", required=True)
    g.set_defaults(fn=cmd_gen)

    b = sp.add_parser("bulk")
    b.add_argument("--url", required=True)
    b.add_argument("--index", required=True)
    b.add_argument("--dir", required=True)
    b.add_argument("--timeout", type=float, default=120)
    b.add_argument("--item-attempts", type=int, default=5)
    b.set_defaults(fn=cmd_bulk)

    q = sp.add_parser("qloop")
    q.add_argument("--url", required=True)
    q.add_argument("--index", required=True)
    q.add_argument("--rate", type=float, default=5.0)
    q.add_argument("--timeout", type=float, default=3.0)
    q.add_argument("--out", required=True)
    q.add_argument("--stop-file", required=True)
    q.add_argument("--max-seconds", type=float, default=1800)
    q.set_defaults(fn=cmd_qloop)

    h = sp.add_parser("hwatch")
    h.add_argument("--url", required=True)
    h.add_argument("--interval", type=float, default=0.5)
    h.add_argument("--timeout", type=float, default=3.0)
    h.add_argument("--cm-timeout", default="2s")
    h.add_argument("--out", required=True)
    h.add_argument("--stop-file", required=True)
    h.add_argument("--max-seconds", type=float, default=1800)
    h.set_defaults(fn=cmd_hwatch)

    qs = sp.add_parser("qsum")
    qs.add_argument("--csv", required=True)
    qs.add_argument("--from", dest="t_from", type=float)
    qs.add_argument("--to", dest="t_to", type=float)
    qs.set_defaults(fn=cmd_qsum)

    hs = sp.add_parser("hsum")
    hs.add_argument("--csv", required=True)
    hs.add_argument("--t0", type=float)
    hs.add_argument("--full", action="store_true")
    hs.set_defaults(fn=cmd_hsum)

    c = sp.add_parser("checksum")
    c.add_argument("--url", required=True)
    c.add_argument("--index", required=True)
    c.set_defaults(fn=cmd_checksum)

    a = p.parse_args(argv)
    return a.fn(a) or 0


if __name__ == "__main__":
    sys.exit(main())
