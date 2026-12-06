# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 시험 스크립트(NixOS test driver · Python).
# 순서: A(선언한 설정으로 새 VM 부팅) → B(상태 파일 경로 오타 설정으로 전환 · 서비스 실패) → A(이전 세대로 롤백 · 복구)
# 전환 = nixos-rebuild switch와 같은 두 단계: nix-env -p 시스템 프로필 --set(세대 추가) → switch-to-configuration switch
# 롤백 = nixos-rebuild switch --rollback과 같은 두 단계: nix-env --rollback → switch-to-configuration switch
# 결과 줄 "P3RESULT 단계.항목=값" → 워크플로가 annotations로 바꿈 · 같은 줄을 $out/p3_results.txt에도 남김

PROFILE = "/nix/var/nix/profiles/system"
UNIT = "verifier-http.service"
CHECK = "curl -fsS --max-time 5 http://127.0.0.1:8080/status.json | jq -r .status"
RESULTS = driver.out_dir / "p3_results.txt"


def record(key: str, value: str) -> None:
    line = f"P3RESULT {key}={value}"
    print(line, flush=True)
    with RESULTS.open("a", encoding="utf-8") as fh:
        fh.write(line + "\n")


def one_line(text: str, limit: int = 400) -> str:
    rows = [" ".join(row.split()) for row in text.splitlines() if row.strip()]
    return " | ".join(rows)[:limit]


def observe(stage: str) -> tuple[str, str, int, str]:
    system = machine.succeed("readlink -f /run/current-system").strip()
    link = machine.succeed(f"readlink {PROFILE}").strip()
    gens = machine.succeed(f"nix-env -p {PROFILE} --list-generations")
    _, state = machine.execute(f"systemctl is-active {UNIT}")
    show = machine.succeed(f"systemctl show -p ActiveState -p SubState -p Result {UNIT}")
    rc, body = machine.execute(CHECK)
    state = state.strip()
    body = body.strip()
    record(f"{stage}.system", system)
    record(f"{stage}.profile", f"{link} · generations {one_line(gens)}")
    record(f"{stage}.service", f"{state} ({one_line(show)})")
    record(f"{stage}.check", f"rc={rc} status={body or '-'}")
    return system, state, rc, body


start_all()

with subtest("A: 선언한 설정으로 새 VM 부팅"):
    machine.wait_for_unit("multi-user.target", timeout=300)
    machine.wait_for_unit(UNIT, timeout=120)
    machine.wait_for_open_port(8080, addr="127.0.0.1", timeout=120)
    gen_a = machine.succeed("readlink -f /run/current-system").strip()
    gen_b = machine.succeed("readlink -f /run/current-system/specialisation/broken").strip()
    # 설치 단계처럼, 부팅한 시스템을 시스템 프로필 1세대로 등록
    machine.succeed(f"nix-env -p {PROFILE} --set {gen_a}")
    record("boot.fresh", f"new VM booted declared config A = {gen_a}")
    record("boot.declaredB", f"specialisation broken = {gen_b}")
    record("boot.account", machine.succeed("getent passwd verifier").strip())
    packages = machine.succeed("readlink -f $(command -v curl) $(command -v jq)")
    record("boot.packages", one_line(packages))
    system, state, rc, body = observe("A")
    assert system == gen_a, system
    assert state == "active", state
    assert rc == 0 and body == "ok", (rc, body)

with subtest("B: 상태 파일 경로 오타 설정으로 전환(서비스 실패)"):
    machine.succeed(f"nix-env -p {PROFILE} --set {gen_b}")
    switch_rc, switch_out = machine.execute(
        f"{PROFILE}/bin/switch-to-configuration switch 2>&1", timeout=300
    )
    failed_lines = [row for row in switch_out.splitlines() if "failed" in row]
    record("B.switch", f"rc={switch_rc} · {one_line(chr(10).join(failed_lines[:2]), 300)}")
    system, state, rc, body = observe("B")
    journal = machine.succeed(f"journalctl -u {UNIT} -n 4 --no-pager -o cat")
    record("B.journal", one_line(journal, 400))
    assert system == gen_b, system
    assert switch_rc != 0, switch_out
    assert state == "failed", state
    assert rc != 0, (rc, body)

with subtest("A 복구: 이전 세대로 롤백"):
    rollback_out = machine.succeed(f"nix-env -p {PROFILE} --rollback 2>&1")
    record("A2.rollback", one_line(rollback_out, 200))
    switch_rc, switch_out = machine.execute(
        f"{PROFILE}/bin/switch-to-configuration switch 2>&1", timeout=300
    )
    record("A2.switch", f"rc={switch_rc}")
    machine.wait_for_unit(UNIT, timeout=120)
    machine.wait_for_open_port(8080, addr="127.0.0.1", timeout=120)
    system, state, rc, body = observe("A2")
    record("A2.sameAsA", "yes" if system == gen_a else "no")
    assert switch_rc == 0, switch_out
    assert system == gen_a, system
    assert state == "active", state
    assert rc == 0 and body == "ok", (rc, body)

record("result.final", "A -> B -> A passed")
