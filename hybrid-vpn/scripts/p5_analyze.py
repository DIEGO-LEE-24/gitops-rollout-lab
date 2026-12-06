"""P5 장애 구간 계산(표준 라이브러리만). 결과는 키=값 줄로 표준출력에 낸다.

outage  1초 확인 기록(p5probe.py 출력)에서 한 장애 구간을 센다.
  --probe 파일 --break 끊은_ms --restore 되살린_ms [--until 구간_끝_ms] --prefix 접두사
  정의(모든 시각은 epoch ms · 같은 러너의 같은 시계):
    대상 확인     시작 시각이 [break, until) 안인 확인
    첫 실패       대상 가운데 첫 FAIL
    복구 첫 성공  시작 시각이 restore 이상인 첫 OK
    detect_s      첫 실패 시작 − break
    outage_s      복구 첫 성공 시작 − 첫 실패 시작
    recover_s     복구 첫 성공 시작 − restore
    fails         [break, 복구 첫 성공 시작) 안의 FAIL 수
    ok_before_first_fail  [break, 첫 실패) 안의 OK 수(장애가 퍼지기 전에 시작한 확인)
    ok_during     (첫 실패, restore) 안의 OK 수(실패가 시작된 뒤 되살리기 전에 성공한 확인 · 기대 0)
    last_ok_before break 직전 마지막 OK의 시작 − break(음수)
ready   준비 상태 관찰 기록(러너 루프 · 줄마다 「ms 상태 lastTransitionTime」)에서 전환을 찾는다.
  --watch 파일 --break ms --restore ms [--until ms] --prefix 접두사
    notready_seen_s   break 뒤 처음 False로 보인 시각 − break
    ready_seen_s      restore 뒤 처음 True로 보인 시각 − restore
    notready_ltt / ready_ltt  그때 파드 Ready 조건의 lastTransitionTime(초 단위 · API 값)
"""

import argparse
import sys
from datetime import datetime, timezone


def iso(ms):
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (ms % 1000)


def sec(x):
    return "%.3f" % (x / 1000.0)


def read_probe(path):
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            p = line.split()
            if len(p) >= 4 and p[0].isdigit() and p[1].isdigit():
                rows.append((int(p[0]), int(p[1]), int(p[2]), p[3], " ".join(p[4:])))
    return rows


def outage(a):
    rows = read_probe(a.probe)
    until = a.until or (rows[-1][0] + 1 if rows else a.restore)
    out = {"break_utc": iso(a.brk), "restore_utc": iso(a.restore), "hold_s": sec(a.restore - a.brk)}
    win = [r for r in rows if a.brk <= r[0] < until]
    before = [r for r in rows if r[0] < a.brk and r[3] == "OK"]
    if before:
        out["last_ok_before_s"] = sec(before[-1][0] - a.brk)
    out["probes_in_window"] = str(len(win))
    first_fail = next((r for r in win if r[3] == "FAIL"), None)
    first_ok = next((r for r in win if r[0] >= a.restore and r[3] == "OK"), None)
    if first_fail:
        ff = first_fail[0]
        out["ok_before_first_fail"] = str(sum(1 for r in win if r[0] < ff and r[3] == "OK"))
        out["ok_during"] = str(sum(1 for r in win if ff < r[0] < a.restore and r[3] == "OK"))
    else:
        out["ok_before_first_fail"] = str(sum(1 for r in win if r[0] < a.restore and r[3] == "OK"))
        out["ok_during"] = "0"
    if first_fail:
        out["first_fail_utc"] = iso(first_fail[0])
        out["detect_s"] = sec(first_fail[0] - a.brk)
        out["first_fail_detail"] = first_fail[4]
    else:
        out["detect_s"] = "none"
    if first_ok:
        out["first_ok_utc"] = iso(first_ok[0])
        out["recover_s"] = sec(first_ok[0] - a.restore)
        end = first_ok[0]
    else:
        out["recover_s"] = "none"
        end = until
    if first_fail and first_ok:
        out["outage_s"] = sec(first_ok[0] - first_fail[0])
    else:
        out["outage_s"] = "none"
    fails = [r for r in win if r[0] < end and r[3] == "FAIL"]
    out["fails"] = str(len(fails))
    kinds = {}
    for r in fails:
        k = r[4].split(":")[0]
        kinds[k] = kinds.get(k, 0) + 1
    out["fail_kinds"] = ",".join("%s x%d" % kv for kv in sorted(kinds.items())) or "-"
    return out


def ready(a):
    rows = []
    with open(a.watch, encoding="utf-8", errors="replace") as f:
        for line in f:
            p = line.split()
            if len(p) >= 2 and p[0].isdigit():
                rows.append((int(p[0]), p[1], p[2] if len(p) > 2 else "-"))
    until = a.until or (rows[-1][0] + 1 if rows else a.restore)
    win = [r for r in rows if a.brk <= r[0] < until]
    out = {}
    nr = next((r for r in win if r[1] != "True"), None)
    rd = next((r for r in win if r[0] >= a.restore and r[1] == "True"), None)
    if nr:
        out["notready_seen_utc"] = iso(nr[0])
        out["notready_seen_s"] = sec(nr[0] - a.brk)
        out["notready_ltt"] = nr[2]
    else:
        out["notready_seen_s"] = "none"
    if rd:
        out["ready_seen_utc"] = iso(rd[0])
        out["ready_seen_s"] = sec(rd[0] - a.restore)
        out["ready_ltt"] = rd[2]
    else:
        out["ready_seen_s"] = "none"
    out["watch_samples"] = str(len(win))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["outage", "ready"])
    ap.add_argument("--probe")
    ap.add_argument("--watch")
    ap.add_argument("--break", dest="brk", type=int, required=True)
    ap.add_argument("--restore", type=int, required=True)
    ap.add_argument("--until", type=int, default=0)
    ap.add_argument("--prefix", required=True)
    a = ap.parse_args()
    res = outage(a) if a.mode == "outage" else ready(a)
    for k, v in res.items():
        sys.stdout.write("%s%s=%s\n" % (a.prefix, k, v))


if __name__ == "__main__":
    main()
