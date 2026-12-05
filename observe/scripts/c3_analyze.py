#!/usr/bin/env python3
# [Claude Code 구현 · 12-06] C3: C2가 남긴 원자료(감시 로그 · 웹훅 수신 · Prometheus 원표본)만으로 회차별 시간과 통계를 낸다.
# 입력: <base>.trials.csv · .watch_deploy.log · .watch_app.log · .webhook.jsonl · .prom_alerts.json · .final.judge.txt
# 출력: <base>.result.csv · .summary.md · .summary.json   (값을 만들거나 고치지 않음 — 원자료에 없으면 빈칸)
import csv
import json
import re
import statistics
import sys
from datetime import datetime, timezone

base = sys.argv[1]
INF = float("inf")


def num(x):
    try:
        return int(x)
    except (TypeError, ValueError):
        return 0


def iso(s):
    """RFC3339(나노초 포함 가능) → 유닉스 초. 빈 값이면 None."""
    if not s:
        return None
    m = re.match(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)$", s.strip())
    if not m:
        return None
    frac = (m.group(2) or ".0")[:7]
    tz = "+00:00" if m.group(3) == "Z" else m.group(3)
    return datetime.fromisoformat(m.group(1) + frac + tz).timestamp()


def read_lines(path):
    try:
        with open(path, encoding="utf-8") as f:
            return [l.rstrip("\n") for l in f if l.strip()]
    except FileNotFoundError:
        return []


def rel(t, ref):
    return None if t is None or ref is None else round(t - ref, 2)


trials = []
with open(base + ".trials.csv", encoding="utf-8") as f:
    for r in csv.DictReader(f):
        trials.append({"phase": r["phase"], "i": int(r["i"]), "t_req": float(r["t_req"]),
                       "t_done": float(r["t_done"]), "ok": r["ok"] == "1"})
for k, t in enumerate(trials):
    t["t_end"] = trials[k + 1]["t_req"] if k + 1 < len(trials) else INF

dep = []  # (ts, gen, ogen, spec, replicas, ready, avail)
for l in read_lines(base + ".watch_deploy.log"):
    p = l.split(",")
    if len(p) >= 7:
        dep.append((float(p[0]),) + tuple(num(x) for x in p[1:7]))
app = []  # (ts, sync, health, phase, count, started, finished)
for l in read_lines(base + ".watch_app.log"):
    p = l.split(",")
    if len(p) >= 7:
        app.append((float(p[0]), p[1], p[2], p[3], num(p[4]), iso(p[5]), iso(p[6])))

hooks = []  # (recv, group_status, alertname, alert_status, startsAt, endsAt)
for l in read_lines(base + ".webhook.jsonl"):
    try:
        d = json.loads(l)
    except ValueError:
        continue
    b = d.get("body", {})
    for a in b.get("alerts", []):
        hooks.append((d.get("recv_unix"), b.get("status"), a.get("labels", {}).get("alertname"),
                      a.get("status"), iso(a.get("startsAt")), iso(a.get("endsAt"))))

prom = {"pending": [], "firing": []}
try:
    pj = json.load(open(base + ".prom_alerts.json", encoding="utf-8"))
    for s in pj.get("data", {}).get("result", []):
        st = s.get("metric", {}).get("alertstate")
        if st in prom:
            prom[st] += [float(v[0]) for v in s.get("values", [])]
except (FileNotFoundError, ValueError):
    pass
for k in prom:
    prom[k].sort()


def expected_delay(count_before, factor):
    """Argo CD selfHealRemainingBackoff: 시도 횟수 n이면 2초에서 시작해 factor배씩 n번째 값(최대 300초) · n = 0이면 0."""
    if count_before <= 0:
        return 0.0
    d = 2.0
    for _ in range(count_before - 1):
        d = min(d * factor, 300.0)
    return d


rows = []
for t in trials:
    a, b, ref = t["t_req"], t["t_end"], t["t_done"]
    w = [e for e in dep if a <= e[0] < b]
    t_spec0 = next((e[0] for e in w if e[3] == 0), None)
    t_spec1 = next((e[0] for e in w if t_spec0 is not None and e[0] > t_spec0 and e[3] == 1), None)
    t_ready = next((e[0] for e in w if t_spec1 is not None and e[0] >= t_spec1 and e[3] == 1 and e[5] >= 1), None)
    t_avail = next((e[0] for e in w if t_spec1 is not None and e[0] >= t_spec1 and e[6] >= 1), None)
    before = [e for e in app if e[0] < ref]
    prev = before[-1] if before else None
    # 복구 작업 = 이 회차 안에서 처음 보이는 새 작업(startedAt이 초 단위라 floor(기준 시각) 이상 · 직전 작업과 다름)
    newop = next((e for e in app if a <= e[0] < b and e[5] is not None and e[5] >= int(ref) and (prev is None or e[5] != prev[5])), None)
    count_before = prev[4] if prev else 0
    since_prev = rel(ref, prev[6]) if prev and prev[6] else None
    factor = 3 if t["phase"] == "p1" else 1
    exp_delay = expected_delay(count_before, factor)
    exp_wait = None if since_prev is None else round(max(0.0, exp_delay - since_prev), 1)
    # 경보는 받은 시각이 아니라 startsAt(같은 경보의 firing · resolved가 같은 값)으로 회차에 묶는다 — resolved가 다음 회차 시작 뒤에 와도 섞이지 않게
    h = [x for x in hooks if x[2] == "WebUnavailable" and x[0] is not None and x[4] is not None and a <= x[4] < b]
    fire = next((x for x in h if x[3] == "firing"), None)
    reso = next((x for x in h if x[3] == "resolved"), None)
    pend = next((x for x in prom["pending"] if a <= x < b), None)
    firing = next((x for x in prom["firing"] if a <= x < b), None)
    rows.append({
        "phase": t["phase"], "i": t["i"], "ok": t["ok"] and t_ready is not None,
        "seen_s": rel(t_spec0, ref), "heal_s": rel(t_spec1, ref), "ready_s": rel(t_ready, ref), "avail_s": rel(t_avail, ref),
        "count_before": count_before, "count_after": newop[4] if newop else None,
        "since_prev_finish_s": since_prev, "backoff_s": exp_delay, "expected_wait_s": exp_wait,
        "op_start_s": rel(newop[5], ref) if newop else None,
        "alert_pending_s": rel(pend, ref), "alert_firing_eval_s": rel(firing, ref),
        "hook_firing_s": rel(fire[0], ref) if fire else None,
        "hook_firing_startsAt_s": rel(fire[4], ref) if fire else None,
        "hook_resolved_s": rel(reso[0], ref) if reso else None,
        "hook_resolved_endsAt_s": rel(reso[5], ref) if reso else None,
    })

cols = list(rows[0].keys()) if rows else []
with open(base + ".result.csv", "w", encoding="utf-8", newline="") as f:
    wr = csv.DictWriter(f, fieldnames=cols)
    wr.writeheader()
    wr.writerows(rows)


def stats(vals):
    vals = [v for v in vals if v is not None]
    if not vals:
        return None
    return {"n": len(vals), "min": round(min(vals), 2), "median": round(statistics.median(vals), 2),
            "max": round(max(vals), 2), "mean": round(statistics.fmean(vals), 2)}


p1 = [r for r in rows if r["phase"] == "p1"]
p2 = [r for r in rows if r["phase"] == "p2"]
pc = [x for x in hooks if x[2] == "PathCheck"]
pc_f = next((x for x in pc if x[3] == "firing"), None)
pc_r = next((x for x in pc if x[3] == "resolved"), None)
judge = read_lines(base + ".final.judge.txt")
summary = {
    "p1": p1,
    "p2": {"n": len(p2), "ok": sum(r["ok"] for r in p2), "fail": sum(not r["ok"] for r in p2),
           "ready_s": stats([r["ready_s"] for r in p2 if r["ok"]]),
           "heal_s": stats([r["heal_s"] for r in p2 if r["ok"]]),
           "hook_firing_count": sum(r["hook_firing_s"] is not None for r in p2)},
    "pathcheck": {"startsAt_to_firing_recv_s": rel(pc_f[0], pc_f[4]) if pc_f else None,
                  "endsAt_to_resolved_recv_s": rel(pc_r[0], pc_r[5]) if pc_r else None},
    "webhook_total": len(hooks),
    "final_judge": {"line": judge[0] if judge else None, "exit": judge[-1] if judge else None},
}
json.dump(summary, open(base + ".summary.json", "w", encoding="utf-8"), ensure_ascii=False, indent=1)


def f(v, unit="초"):
    return "-" if v is None else f"{v}{unit}"


md = ["### C2 결과(원자료에서 계산 · 기준 시각 = kubectl scale 명령이 돌아온 때)", "",
      "**1단계 — Argo CD 기본 self-heal backoff(2초 시작 · 3배 · 최대 300초)**", "",
      "| 회차 | 복구 | 감지(복제 0 보임) | 복제 1 복원 | 파드 준비 | 직전 시도 횟수 | 직전 작업 끝난 뒤 | 계산상 대기 | 실제 작업 시작 | 경보 firing 평가 | 웹훅 firing | 웹훅 resolved |",
      "|---|---|---|---|---|---|---|---|---|---|---|---|"]
for r in p1:
    md.append(f"| {r['i']} | {'예' if r['ok'] else '아니오'} | {f(r['seen_s'])} | {f(r['heal_s'])} | {f(r['ready_s'])} | {r['count_before']} | "
              f"{f(r['since_prev_finish_s'])} | {f(r['expected_wait_s'])} | {f(r['op_start_s'])} | {f(r['alert_firing_eval_s'])} | "
              f"{f(r['hook_firing_s'])} | {f(r['hook_resolved_s'])} |")
s2 = summary["p2"]
rs, hs = s2["ready_s"] or {}, s2["heal_s"] or {}
md += ["", f"**2단계 — backoff 배수 1(2초 고정) · {s2['n']}회 반복**", "",
       f"- 복구 {s2['ok']}회 · 실패 {s2['fail']}회",
       f"- 파드 준비까지: 최소 {f(rs.get('min'))} · 중앙값 {f(rs.get('median'))} · 최대 {f(rs.get('max'))} · 평균 {f(rs.get('mean'))}",
       f"- 복제 1 복원까지: 최소 {f(hs.get('min'))} · 중앙값 {f(hs.get('median'))} · 최대 {f(hs.get('max'))}",
       f"- 이 단계에서 웹훅 firing 도착: {s2['hook_firing_count']}회(10초 미만 장애라 0이어야 함)", "",
       f"**전달 경로 점검(PathCheck · 규칙과 무관)**: startsAt → 웹훅 firing {f(summary['pathcheck']['startsAt_to_firing_recv_s'])} · endsAt → 웹훅 resolved {f(summary['pathcheck']['endsAt_to_resolved_recv_s'])}",
       f"**웹훅 수신 경보 합계**: {summary['webhook_total']}건 · **최종 판정**: {summary['final_judge']['line']} (종료 {summary['final_judge']['exit']})"]
open(base + ".summary.md", "w", encoding="utf-8").write("\n".join(md) + "\n")
print("\n".join(md))
