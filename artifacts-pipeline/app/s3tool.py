# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 점검 · 장애 주입 도구(클러스터 안 toolbox 파드에서 kubectl exec로 부름).
# 사용법: s3tool.py mkbucket | ls PREFIX | cat KEY | sha KEY | corrupt KEY
#   corrupt: 객체를 받아 가운데 16바이트를 뒤집어(XOR 0xFF) 같은 키 · 같은 크기로 덮어쓴다. 앞뒤 SHA-256을 JSON 한 줄로 출력.
import json
import sys

import store


def main(argv):
    st = store.open_store()
    cmd = argv[0] if argv else ""
    if cmd == "mkbucket":
        created = st.ensure_bucket()
        print(f"BUCKET {'created' if created else 'exists'} {st.where}")
    elif cmd == "ls":
        items = st.list(argv[1])
        for k, size in items:
            print(f"{size} {k}")
        print(f"COUNT {len(items)}")
    elif cmd == "cat":
        b = st.get_bytes(argv[1])
        if b is None:
            print(f"NOT-FOUND {argv[1]}", file=sys.stderr)
            return 1
        sys.stdout.write(b.decode())
    elif cmd == "sha":
        b = st.get_bytes(argv[1])
        print(store.sha256_bytes(b) if b is not None else "NOT-FOUND")
    elif cmd == "corrupt":
        key = argv[1]
        b = st.get_bytes(key)
        if b is None:
            print(f"NOT-FOUND {key}", file=sys.stderr)
            return 1
        off, n = len(b) // 2, 16
        bad = bytearray(b)
        for i in range(off, min(off + n, len(bad))):
            bad[i] ^= 0xFF
        st.put_bytes(key, bytes(bad))
        after = st.get_bytes(key)
        print(json.dumps({
            "key": key,
            "size_before": len(b),
            "size_after": len(after),
            "offset": off,
            "nbytes": n,
            "sha256_before": store.sha256_bytes(b),
            "sha256_after": store.sha256_bytes(after),
        }, sort_keys=True))
    else:
        print(__doc__ or "사용법: s3tool.py mkbucket | ls PREFIX | cat KEY | sha KEY | corrupt KEY", file=sys.stderr)
        return 64
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
