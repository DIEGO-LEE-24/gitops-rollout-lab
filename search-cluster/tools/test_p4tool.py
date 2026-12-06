"""p4tool 단위 시험(클러스터 없이). CI에서 이미지 빌드 전에 돈다: python3 -m unittest discover -s search-cluster/tools"""
import csv
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import p4tool  # noqa: E402


class GenTest(unittest.TestCase):
    def test_deterministic_and_shape(self):
        a = b"".join(d for _, d in p4tool.gen_chunks(1234, 4, 500))
        b = b"".join(d for _, d in p4tool.gen_chunks(1234, 4, 500))
        c = b"".join(d for _, d in p4tool.gen_chunks(1234, 5, 500))
        self.assertEqual(a, b)
        self.assertNotEqual(a, c)
        lines = a.decode().splitlines()
        self.assertEqual(len(lines), 2 * 1234)
        self.assertEqual(json.loads(lines[0]), {"index": {"_id": "0"}})
        doc = json.loads(lines[1])
        self.assertEqual(doc["seq"], 0)
        self.assertEqual(doc["@timestamp"], "2026-11-01T00:00:00Z")
        self.assertIn(doc["level"], ("INFO", "WARN", "ERROR"))
        last = json.loads(lines[-1])
        self.assertEqual(last["seq"], 1233)

    def test_chunks(self):
        ks = [k for k, _ in p4tool.gen_chunks(1001, 1, 500)]
        self.assertEqual(ks, [0, 1, 2])

    def test_gen_cmd_writes_files(self):
        with tempfile.TemporaryDirectory() as d:
            out = io.StringIO()
            old, sys.stdout = sys.stdout, out
            try:
                p4tool.main(["gen", "--count", "10", "--chunk", "4", "--out", d])
            finally:
                sys.stdout = old
            r = json.loads(out.getvalue())
            self.assertEqual(r["chunks"], 3)
            self.assertEqual(sorted(os.listdir(d)), ["bulk_00000.ndjson", "bulk_00001.ndjson", "bulk_00002.ndjson"])


def q_rows(spec):
    """spec: [(epoch, result, ms, err)]"""
    rows = []
    for i, (e, res, ms, err) in enumerate(spec):
        rows.append({"t": p4tool.iso_ms(e), "epoch": f"{e:.3f}", "n": str(i), "kind": "x", "http": "200" if res != "fail" else "0",
                     "result": res, "took_ms": "1", "client_ms": str(ms), "hits": "1", "shards_total": "3",
                     "shards_failed": "0", "error": err})
    return rows


class SummaryTest(unittest.TestCase):
    def test_qsummary(self):
        rows = q_rows([(100.0, "ok", 10, ""), (100.2, "fail", 3000, "URLError: refused"), (100.4, "fail", 5, "URLError: refused"),
                       (100.6, "partial", 20, "x"), (100.8, "ok", 30, ""), (101.0, "ok", 20, "")])
        s = p4tool.qsummary(rows)
        self.assertEqual((s["requests"], s["ok"], s["failed"], s["partial"]), (6, 3, 2, 1))
        self.assertEqual(s["longest_bad_streak"], 3)
        self.assertAlmostEqual(s["longest_bad_streak_s"], 0.4)
        self.assertEqual(s["errors"], {"URLError": 2, "x": 1})
        self.assertEqual(s["ok_p50_ms"], 20.0)
        w = p4tool.qsummary(rows, 100.5, 101.0)
        self.assertEqual(w["requests"], 3)

    def test_hsummary(self):
        st = ["green", "green", "yellow", "error", "yellow", "green", "green"]
        rows = [{"t": p4tool.iso_ms(200 + i), "epoch": f"{200 + i:.3f}", "status": s, "nodes": "3" if s == "green" else "2"} for i, s in enumerate(st)]
        s = p4tool.hsummary(rows, t0=201.5)
        self.assertEqual([t["status"] for t in p4tool.transitions(rows)], ["green", "yellow", "error", "yellow", "green"])
        self.assertEqual(s["first_non_green_s"], 0.5)
        self.assertEqual(s["green_again_s"], 3.5)
        self.assertEqual(s["errors"], 1)
        self.assertEqual(s["min_nodes"], 2)

    def test_hsummary_never_bad(self):
        rows = [{"t": p4tool.iso_ms(300), "epoch": "300.000", "status": "green", "nodes": "3"}]
        s = p4tool.hsummary(rows, t0=299)
        self.assertIsNone(s["first_non_green"])
        self.assertIsNone(s["green_again"])


class ChecksumTest(unittest.TestCase):
    def test_normalize_ignores_run_values(self):
        r1 = {"took": 5, "_shards": {"total": 3}, "hits": {"total": {"value": 2}, "max_score": None,
              "hits": [{"_id": "1", "_score": None, "_source": {"seq": 1}, "sort": [1]}]}}
        r2 = {"took": 99, "_shards": {"total": 3}, "hits": {"total": {"value": 2}, "max_score": 1.0,
              "hits": [{"_id": "1", "_score": 2.0, "_source": {"seq": 1}, "sort": [1], "_index": "p4-events"}]}}
        self.assertEqual(p4tool.digest(p4tool.normalize("a", r1)), p4tool.digest(p4tool.normalize("a", r2)))
        agg = {"hits": {"total": {"value": 9}, "hits": []}, "aggregations": {"svc": {"buckets": [{"key": "svc-01", "doc_count": 3, "lat": {"value": 30.0}}]}}}
        self.assertEqual(p4tool.normalize("b", agg), [["svc-01", 3, 30.0]])
        tot = {"hits": {"total": {"value": 7, "relation": "eq"}, "hits": []}}
        self.assertEqual(p4tool.normalize("c", tot), 7)

    def test_queries_cover_kinds(self):
        kinds = {p4tool.query_for(n)[0] for n in range(8)}
        self.assertEqual(kinds, {"filter_sort", "terms_agg", "match", "range_pct"})
        self.assertIn("2026-11-28", json.dumps(p4tool.query_for(4 * 26 + 3)[1]))


class ReadCsvTest(unittest.TestCase):
    def test_skips_truncated_last_line(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "q.csv")
            with open(path, "w", newline="") as f:
                f.write(",".join(p4tool.Q_HEADER) + "\n")
                f.write("2026-12-07T00:00:00.000Z,100.000,0,match,200,ok,1,5.0,1,3,0,\n")
                f.write("2026-12-07T00:00:00.200Z,100.2")
            rows = p4tool.read_csv(path)
            self.assertEqual(len(rows), 1)
            self.assertEqual(p4tool.qsummary(rows)["ok"], 1)


class CsvHeaderTest(unittest.TestCase):
    def test_headers_unique(self):
        for h in (p4tool.Q_HEADER, p4tool.H_HEADER):
            self.assertEqual(len(h), len(set(h)))
        buf = io.StringIO()
        csv.writer(buf).writerow(p4tool.Q_HEADER)
        self.assertTrue(buf.getvalue().startswith("t,epoch,n,"))


if __name__ == "__main__":
    unittest.main()
