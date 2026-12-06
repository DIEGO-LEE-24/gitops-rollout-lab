# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 소비자(Job): 로컬 파일 없는 새 파드에서
# 포인터(models/current.json) → 매니페스트(포인터의 해시와 대조) → 실행 파일 내려받기 → artifactcheck
# → 0일 때만 모델을 읽어 고정 입력을 예측한다. 0이 아니면 모델을 읽지 않고 그 종료코드로 끝낸다.
# 종료코드: 0 추론함 · 2/3/64/65/66/70 artifactcheck 그대로 · 4 매니페스트 없음 · 포인터 해시와 다름 · 5 포인터 없음
#          · 65 포인터의 RUN_ID나 매니페스트 경로가 실행 디렉터리 밖을 가리킴(내려받기 전에 막음)
import json
import os
import pathlib
import re
import sys

import store

FIXED_IDX = list(range(0, 1797, 100))  # 패키지 내장 digits의 고정 위치 18개
RUN_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")


def safe_rel(p):
    parts = p.split("/")
    return bool(p) and not p.startswith("/") and "\\" not in p and ".." not in parts and ":" not in parts[0]


def refuse(code, why):
    print(f"REFUSE exit={code} {why} — 모델을 읽지 않고 추론하지 않음", flush=True)
    sys.exit(code)


def main():
    work = pathlib.Path(os.environ.get("WORK_DIR", "/work"))
    st = store.open_store()
    raw = st.get_bytes(store.POINTER_KEY)
    if raw is None:
        refuse(5, f"포인터 없음({store.POINTER_KEY})")
    ptr = json.loads(raw)
    run_id = ptr["run_id"]
    print(f"POINTER run_id={run_id} manifest_sha256={ptr['manifest_sha256']} promoted_at={ptr.get('promoted_at')} store={st.where}", flush=True)
    if not RUN_ID_RE.match(run_id) or run_id in (".", ".."):
        refuse(65, f"RUN_ID 형식 오류 {run_id!r}")

    mbytes = st.get_bytes(ptr["manifest_key"])
    if mbytes is None:
        refuse(4, f"매니페스트 없음({ptr['manifest_key']})")
    got_sha = store.sha256_bytes(mbytes)
    if got_sha != ptr["manifest_sha256"]:
        refuse(4, f"매니페스트 해시가 포인터와 다름(got {got_sha[:12]})")
    names = store.read_manifest_paths(mbytes)
    if not all(safe_rel(n) for n in names):
        refuse(65, "매니페스트 경로가 실행 디렉터리 밖을 가리킴")

    run_root = work / "runs"
    run_dir = run_root / run_id
    run_dir.mkdir(parents=True)
    man_path = work / "manifest" / f"{run_id}.sha256"
    man_path.parent.mkdir(parents=True)
    man_path.write_bytes(mbytes)
    got = 0
    for n in names:
        b = st.get_bytes(f"runs/{run_id}/{n}")
        if b is None:
            continue  # 없는 파일은 artifactcheck가 MISSING(2)으로 잡는다
        dst = run_dir.joinpath(*n.split("/"))
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(b)
        got += 1
    print(f"DOWNLOADED {got}/{len(names)}", flush=True)

    code, out = store.artifactcheck(run_root, run_id, man_path)
    print(out)
    print(f"CHECK exit={code}", flush=True)
    if code != 0:
        refuse(code, f"artifactcheck exit={code}")

    # 확인을 통과한 뒤에만 모델을 읽는다(joblib = pickle — 확인 안 된 파일은 열지 않음).
    import joblib
    from sklearn.datasets import load_digits

    model_path = run_dir / "model.joblib"
    model = joblib.load(model_path)
    X = load_digits().data[FIXED_IDX]
    preds = [int(p) for p in model.predict(X)]
    preds_json = json.dumps(preds, separators=(",", ":"))
    print("RESULT " + json.dumps({
        "run_id": run_id,
        "model_sha256": store.sha256_file(model_path),
        "predictions": preds,
        "pred_sha256": store.sha256_bytes(preds_json.encode()),
        "fixed_idx": "range(0,1797,100)",
    }, sort_keys=True), flush=True)


if __name__ == "__main__":
    main()
