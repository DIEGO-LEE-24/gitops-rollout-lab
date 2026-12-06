# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 CI 보조: nix build 로그의 "P3RESULT 단계.항목=값" 줄 → GitHub annotations.
# - 단계(boot · A · B · A2 · result)마다 notice 1개(한 단계 안 항목은 " · "로 이음) → 단계 수만큼만 냄(한 단계 10개 제한 안)
# - 시험 단계가 실패하면 로그 끝 30줄과 오류 낱말 줄 30개를 error 2개로 냄(로그는 인증 없이 못 보므로)
# 사용: python3 ci_notices.py <빌드 로그> <시험 단계 outcome>
import re
import sys

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
KEY = re.compile(r"^([A-Za-z0-9]+)\.([A-Za-z0-9_]+)$")
ERR = re.compile(r"error|traceback|assert|failed|exception|timed out", re.IGNORECASE)


def esc_msg(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def esc_prop(text: str) -> str:
    return esc_msg(text).replace(":", "%3A").replace(",", "%2C")


def main() -> int:
    log_path, outcome = sys.argv[1], sys.argv[2]
    try:
        with open(log_path, encoding="utf-8", errors="replace") as fh:
            lines = [ANSI.sub("", ln.rstrip("\n")) for ln in fh]
    except FileNotFoundError:
        lines = []

    groups: dict[str, dict[str, str]] = {}
    for ln in lines:
        pos = ln.find("P3RESULT ")
        if pos < 0:
            continue
        key, sep, value = ln[pos + len("P3RESULT "):].partition("=")
        m = KEY.match(key)
        if not sep or not m:
            continue
        groups.setdefault(m.group(1), {})[m.group(2)] = value.strip()

    for stage, items in list(groups.items())[:7]:
        msg = " · ".join(f"{k}={v}" for k, v in items.items())
        print(f"::notice title={esc_prop('P3 ' + stage)}::{esc_msg(msg[:3800])}")
    if not groups:
        print("::warning title=P3 results::P3RESULT 줄 없음")

    if outcome == "failure":
        tail = "\n".join(ln[:240] for ln in lines[-30:])
        hits = "\n".join(ln[:240] for ln in [x for x in lines if ERR.search(x)][-30:])
        print(f"::error title=P3 log tail::{esc_msg(tail or '(로그 없음)')}")
        print(f"::error title=P3 error lines::{esc_msg(hits or '(오류 낱말 줄 없음)')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
