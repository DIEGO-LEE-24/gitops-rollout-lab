"""[Claude 준비] 채점 도구 — 무엇이 확인됐고 무엇이 아직인지 한 장으로 보여 준다.

A  Go 시험(go test -json)을 돌려 빨강 · 초록을 사용자 몫 · Claude 몫으로 나눠 센다.
B  정적 확인: Terraform · Argo CD 파일의 소유 범위와 사용자 TODO가 채워졌는지(글자 확인일 뿐 동작 증거가 아님).
B  관찰 증거: 기록/b2 · b3 · b4 로그에서 plan 재실행 「변경 없음」, Synced · Healthy, 0 → 1 복구와 최종 판정을 찾는다.

실행: python tools/grade.py   (결과는 기록/채점_<시각>.md 에도 저장)
"""
from __future__ import annotations

import csv
import datetime as dt
import glob
import json
import os
import re
import shutil
import subprocess
import sys

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REC = os.path.join(LAB, "기록")
GO_DIR = os.path.join(LAB, "rolloutjudge")

USER_CLI = {"TestCLIExitCodes", "TestCLIBadInputMessage", "TestCLIUTF8BOM"}


def owner(test: str) -> str:
    top = test.split("/")[0]
    if top.startswith("TestJudge"):
        return "Judge(Claude Code 구현 · 사용자 검토 예정)"
    if top.startswith("TestDecode"):
        return "Decode(Claude Code 구현 · 사용자 검토 예정)"
    if top in USER_CLI:
        return "CLI · Judge/Decode에 걸린 시험"
    return "Claude 몫(CLI 입출력)"


def part_a(lines: list[str]) -> dict:
    go = shutil.which("go") or (r"C:\DevRestore\_tools\go\bin\go.exe" if os.path.exists(r"C:\DevRestore\_tools\go\bin\go.exe") else None)
    if not go:
        lines.append("- Go 미설치 — 시험을 돌릴 수 없음(내려받기_필요목록.md)")
        return {"ran": False}
    p = subprocess.run([go, "test", "-json", "-count=1", "./..."], cwd=GO_DIR,
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    results: dict[str, str] = {}
    build_err = []
    for raw in p.stdout.splitlines():
        try:
            ev = json.loads(raw)
        except json.JSONDecodeError:
            build_err.append(raw)
            continue
        if ev.get("Test") and ev.get("Action") in ("pass", "fail", "skip"):
            results[ev["Test"]] = ev["Action"]
    if not results:
        lines.append("- 시험이 돌지 않음(컴파일 오류일 수 있음):")
        lines += ["  " + s for s in (build_err + p.stderr.splitlines())[:20]]
        return {"ran": False}
    names = sorted(results)
    leaves = [n for n in names if not any(m.startswith(n + "/") for m in names)]
    table: dict[str, list[int]] = {}
    reds = []
    for n in leaves:
        g = table.setdefault(owner(n), [0, 0])
        if results[n] == "pass":
            g[1] += 1
        else:
            g[0] += 1
            reds.append(n)
    total_red = sum(v[0] for v in table.values())
    total_green = sum(v[1] for v in table.values())
    lines.append(f"- 시험 {len(leaves)}개 · 빨강 {total_red} · 초록 {total_green}")
    lines.append("")
    lines.append("| 몫 | 빨강 | 초록 |")
    lines.append("|---|---:|---:|")
    for k in sorted(table):
        lines.append(f"| {k} | {table[k][0]} | {table[k][1]} |")
    if reds:
        lines.append("")
        lines.append("빨강 목록: " + " · ".join(reds))
    return {"ran": True, "red": total_red, "green": total_green, "n": len(leaves)}


def read(path: str) -> str:
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return ""


def strip_comments(text: str, mark: str) -> str:
    return "\n".join(l for l in text.splitlines() if not l.lstrip().startswith(mark))


def part_b_static(lines: list[str]) -> None:
    tf = strip_comments(read(os.path.join(LAB, "gitops", "terraform", "main.tf")), "#")
    app = strip_comments(read(os.path.join(LAB, "gitops", "argocd", "application.yaml")), "#")
    manifests = "\n".join(read(p) for p in glob.glob(os.path.join(LAB, "gitops", "app", "*.yaml")))
    checks = [
        ("Terraform이 네임스페이스 자원을 정의(main.tf)",
         bool(re.search(r'^\s*resource\s+"kubernetes_namespace(_v1)?"', tf, re.M))),
        ("Terraform이 Deployment · Service를 만들지 않음(소유 범위)",
         not re.search(r'resource\s+"kubernetes_(deployment|service)', tf)),
        ("Application에 자동 동기화(automated)", bool(re.search(r"^\s*automated\s*:", app, re.M))),
        ("Application에 selfHeal: true", bool(re.search(r"selfHeal\s*:\s*true", app))),
        ("Argo CD가 네임스페이스를 만들지 않음(CreateNamespace 켜지 않음)",
         "CreateNamespace=true" not in app and bool(re.search(r"syncPolicy\s*:", app))),
        ("앱 매니페스트에 Namespace 자원 없음(소유 범위)", not re.search(r"^kind:\s*Namespace", manifests, re.M)),
    ]
    for name, ok in checks:
        lines.append(f"- {'예' if ok else '아니오'} — {name}")
    lines.append("- (글자 확인일 뿐이다. 실제 동작은 아래 관찰 증거로만 인정)")


def latest(pattern: str) -> str | None:
    files = sorted(glob.glob(os.path.join(REC, pattern)))
    return files[-1] if files else None


def part_b_evidence(lines: list[str]) -> None:
    b2 = latest("b2_terraform_*.log")
    if b2:
        m = re.search(r"plan 재실행 종료코드 = (\d+)", read(b2))
        ok = bool(m and m.group(1) == "0")
        lines.append(f"- {'확인됨' if ok else '미확인'} — Terraform plan 재실행 「변경 없음」({os.path.basename(b2)} · 종료코드 {m.group(1) if m else '없음'})")
    else:
        lines.append("- 미실행 — B2 Terraform 로그 없음")
    b3 = latest("b3_argocd_*.log")
    if b3:
        ok = "Synced Healthy" in read(b3)
        lines.append(f"- {'확인됨' if ok else '미확인'} — Argo CD Synced · Healthy({os.path.basename(b3)})")
    else:
        lines.append("- 미실행 — B3 Argo CD 로그 없음")
    c = latest("b4_selfheal_*.csv")
    if not c:
        lines.append("- 미실행 — B4 복구 관찰 CSV 없음")
        return
    with open(c, encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    zero = next((r for r in rows if r["phase"] in ("after_change", "watch") and r["spec_replicas"] == "0"), None)
    back = next((r for r in rows if r["phase"] in ("watch", "final") and r["spec_replicas"] == "1" and r["ready_replicas"] == "1"), None)
    fin = rows[-1] if rows else {}
    base = c[: -len(".csv")]
    jt = read(base + ".after.judge.txt").strip().splitlines()
    judge_code = jt[-1] if jt else "없음"
    lines.append(f"- {'확인됨' if zero else '미확인'} — 변경 직후 spec 0 관찰" + (f"(경과 {zero['elapsed_s']}초)" if zero else "(복구가 1초보다 빨랐거나 변경 실패 — summary 확인)"))
    lines.append(f"- {'확인됨' if back else '미확인'} — Git 값 1로 복구 · 준비 1" + (f"(경과 {back['elapsed_s']}초)" if back else ""))
    lines.append(f"- {'확인됨' if judge_code == '0' else '미확인'} — 최종 rolloutjudge 판정 종료코드 {judge_code} ({jt[0] if jt else ''})")
    lines.append(f"- {'확인됨' if fin.get('argo_sync') == 'Synced' and fin.get('argo_health') == 'Healthy' else '미확인'} — 마지막 줄 Argo CD {fin.get('argo_sync')} · {fin.get('argo_health')} (파드 준비와 따로 봄)")
    lines.append(f"- 근거 파일: {os.path.relpath(c, LAB)}")


def main() -> int:
    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    lines = [f"# 채점 {stamp}", "", "## A. Go 시험(rolloutjudge)"]
    a = part_a(lines)
    lines += ["", "## B. 정적 확인(소유 범위 · TODO)"]
    part_b_static(lines)
    lines += ["", "## B. 관찰 증거(기록/)"]
    part_b_evidence(lines)
    text = "\n".join(lines) + "\n"
    sys.stdout.write(text)
    os.makedirs(REC, exist_ok=True)
    with open(os.path.join(REC, f"채점_{stamp}.md"), "w", encoding="utf-8") as f:
        f.write(text)
    return 0 if a.get("ran") and a.get("red") == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
