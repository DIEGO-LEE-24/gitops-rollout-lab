# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 생산자(Job): 작은 CPU 모델 학습 → runs/<RUN_ID>/ 올림
# → 저장소에 올라간 사본을 artifactcheck로 확인 → 통과했을 때만 포인터(models/current.json)를 맨 마지막에 쓴다.
# 자료: scikit-learn 패키지에 들어 있는 digits(1,797장 · 8x8) — 실행 중 내려받기 없음.
# 환경변수: RUN_ID(필수) · SEED(분할 · 기본 1) · UPLOAD_SLEEP(파일 사이 대기 초 · 중단 실험용)
#          · FAIL_AFTER_UPLOADS(N개 올린 뒤 강제 종료 · 자체 시험용) · WORK_DIR(기본 /work) · STORE(store.py 참고)
import datetime
import hashlib
import json
import os
import pathlib
import platform
import socket
import sys
import time

import joblib
import numpy as np
import scipy
import sklearn
from sklearn.datasets import load_digits
from sklearn.linear_model import LogisticRegression
from sklearn.model_selection import train_test_split
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

import store

# 올리는 순서. 매니페스트는 그 뒤, 포인터는 확인을 통과한 뒤 맨 끝.
FILES = ["model.joblib", "metrics.json", "data_version.json", "run.json"]


def utcnow():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def data_hash(X, y):
    """학습 자료 버전 = X(float64 little-endian) 바이트 + y(int64 little-endian) 바이트의 SHA-256."""
    h = hashlib.sha256()
    h.update(np.ascontiguousarray(X, dtype="<f8").tobytes())
    h.update(np.ascontiguousarray(y, dtype="<i8").tobytes())
    return h.hexdigest()


def dump_json(path, obj):
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def main():
    run_id = os.environ["RUN_ID"]
    seed = int(os.environ.get("SEED", "1"))
    sleep_s = float(os.environ.get("UPLOAD_SLEEP", "0") or 0)
    fail_after = int(os.environ.get("FAIL_AFTER_UPLOADS", "0") or 0)
    work = pathlib.Path(os.environ.get("WORK_DIR", "/work"))
    run_root = work / "runs"
    run_dir = run_root / run_id
    run_dir.mkdir(parents=True)  # 이미 있으면 실패(같은 RUN_ID 재사용 금지)
    manifest_path = work / "manifest" / f"{run_id}.sha256"  # 실행 디렉터리 밖(artifactcheck가 EXTRA로 보지 않게)
    st = store.open_store()
    print(f"START run_id={run_id} seed={seed} store={st.where}", flush=True)

    # 1. 학습 · 평가
    ds = load_digits()
    X, y = ds.data, ds.target
    Xtr, Xte, ytr, yte = train_test_split(X, y, test_size=0.25, random_state=seed, stratify=y)
    model = make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000))
    t0 = time.perf_counter()
    model.fit(Xtr, ytr)
    fit_s = round(time.perf_counter() - t0, 3)
    acc = round(float(model.score(Xte, yte)), 6)

    joblib.dump(model, run_dir / "model.joblib")
    dump_json(run_dir / "metrics.json", {
        "accuracy": acc,
        "n_train": int(len(ytr)),
        "n_test": int(len(yte)),
        "split": {"test_size": 0.25, "random_state": seed, "stratify": True},
    })
    dump_json(run_dir / "data_version.json", {
        "dataset": "sklearn.datasets.load_digits (패키지 내장 · 내려받기 없음)",
        "n_samples": int(X.shape[0]),
        "n_features": int(X.shape[1]),
        "hash_bytes": "X float64 LE + y int64 LE",
        "dataset_sha256": data_hash(X, y),
        "train_sha256": data_hash(Xtr, ytr),
        "test_sha256": data_hash(Xte, yte),
    })
    dump_json(run_dir / "run.json", {
        "run_id": run_id,
        "created_at": utcnow(),
        "seed": seed,
        "model": "StandardScaler + LogisticRegression(max_iter=2000)",
        "fit_seconds": fit_s,
        "python": platform.python_version(),
        "sklearn": sklearn.__version__,
        "numpy": np.__version__,
        "scipy": scipy.__version__,
        "joblib": joblib.__version__,
        "host": socket.gethostname(),
        "git_sha": os.environ.get("GIT_SHA", ""),
        "image": os.environ.get("IMAGE", ""),
    })
    manifest = store.write_manifest(run_dir, FILES, manifest_path)
    manifest_sha = store.sha256_bytes(manifest)
    model_sha = store.sha256_file(run_dir / "model.joblib")
    dv = json.loads((run_dir / "data_version.json").read_text(encoding="utf-8"))
    print(f"TRAIN accuracy={acc} fit_s={fit_s} model_sha256={model_sha} train_sha256={dv['train_sha256']}", flush=True)

    # 2. 올리기 전 로컬 확인
    code, out = store.artifactcheck(run_root, run_id, manifest_path)
    print(out)
    print(f"CHECK-LOCAL exit={code}", flush=True)
    if code != 0:
        sys.exit(code or 1)

    # 3. 올리기: 결과 파일 → 매니페스트. 포인터는 아직 안 건드림.
    prefix = f"runs/{run_id}/"
    uploads = [(prefix + n, run_dir / n) for n in FILES] + [(prefix + "manifest.sha256", manifest_path)]
    for i, (key, path) in enumerate(uploads, 1):
        st.put_file(key, path)
        print(f"UPLOADED {i}/{len(uploads)} {key}", flush=True)
        if fail_after and i >= fail_after:
            print(f"FAULT 업로드 {i}개 뒤 강제 종료(FAIL_AFTER_UPLOADS={fail_after})", flush=True)
            os._exit(137)
        if sleep_s and i < len(uploads):
            time.sleep(sleep_s)

    # 4. 저장소 사본을 새 디렉터리로 받아 artifactcheck — 통과해야 승격
    vroot = work / "verify" / "runs"
    vdir = vroot / run_id
    vdir.mkdir(parents=True)
    vman = work / "verify" / "manifest" / f"{run_id}.sha256"
    vman.parent.mkdir(parents=True)
    mbytes = st.get_bytes(prefix + "manifest.sha256")
    if mbytes is None or store.sha256_bytes(mbytes) != manifest_sha:
        print("NOT-PROMOTED 저장소의 매니페스트가 없거나 올린 것과 다름", flush=True)
        sys.exit(4)
    vman.write_bytes(mbytes)
    for n in store.read_manifest_paths(mbytes):
        b = st.get_bytes(prefix + n)
        if b is not None:
            (vdir / n).write_bytes(b)
    code, out = store.artifactcheck(vroot, run_id, vman)
    print(out)
    print(f"VERIFY exit={code}", flush=True)
    if code != 0:
        print(f"NOT-PROMOTED artifactcheck exit={code} — 포인터를 바꾸지 않음", flush=True)
        sys.exit(code)

    # 5. 포인터는 맨 마지막(한 객체 PUT — 읽는 쪽은 이전 값 아니면 새 값만 본다)
    prev = st.get_bytes(store.POINTER_KEY)
    prev_id = json.loads(prev)["run_id"] if prev else None
    pointer = {
        "run_id": run_id,
        "manifest_key": prefix + "manifest.sha256",
        "manifest_sha256": manifest_sha,
        "accuracy": acc,
        "promoted_at": utcnow(),
        "previous_run_id": prev_id,
    }
    st.put_bytes(store.POINTER_KEY, json.dumps(pointer, sort_keys=True).encode(), "application/json")
    print(f"PROMOTED {store.POINTER_KEY} run_id={run_id} previous={prev_id}", flush=True)
    print("RESULT " + json.dumps({
        "run_id": run_id,
        "accuracy": acc,
        "model_sha256": model_sha,
        "manifest_sha256": manifest_sha,
        "dataset_sha256": dv["dataset_sha256"],
        "train_sha256": dv["train_sha256"],
        "previous_run_id": prev_id,
    }, sort_keys=True), flush=True)


if __name__ == "__main__":
    main()
