# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 자체 시험: 클러스터 없이 디렉터리 저장소(STORE=dir:)로
# 생산 → 소비 → 업로드 중단(FAIL_AFTER_UPLOADS) → 손상(corrupt) → 재생산 흐름을 한 번 돌린다.
# CI에서는 이미지 빌드 직후 `docker run ... python /app/selftest.py`로, 로컬에서는 ARTIFACTCHECK에 실행 파일 경로를 주고 돌린다.
import json
import os
import pathlib
import subprocess
import sys
import tempfile

APP = pathlib.Path(__file__).resolve().parent


def run(script, env, *args):
    p = subprocess.run([sys.executable, str(APP / script), *args], env=env, capture_output=True, text=True, encoding="utf-8", errors="replace")
    return p.returncode, p.stdout + p.stderr


def result(out):
    lines = [l[len("RESULT "):] for l in out.splitlines() if l.startswith("RESULT ")]
    return json.loads(lines[-1]) if lines else None


def expect(cond, what, out=""):
    if not cond:
        print(f"SELFTEST FAIL {what}\n{out}")
        sys.exit(1)
    print(f"ok  {what}")


def main():
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="p2self-"))
    # SELFTEST_STORE로 다른 저장소(예: s3)를 줄 수 있다. 기본은 임시 디렉터리.
    base = dict(os.environ, STORE=os.environ.get("SELFTEST_STORE", f"dir:{tmp / 'bucket'}"), PYTHONUNBUFFERED="1")

    def env(work, **kw):
        return dict(base, WORK_DIR=str(tmp / work), **kw)

    rc, out = run("s3tool.py", base, "mkbucket")
    expect(rc == 0, f"버킷 준비({out.strip()})", out)

    rc, out = run("produce.py", env("pa", RUN_ID="self-a", SEED="1"))
    a = result(out)
    expect(rc == 0 and a is not None, f"생산 A 승격(rc={rc})", out)

    rc, out = run("consume.py", env("c1"))
    c1 = result(out)
    expect(rc == 0 and c1 and c1["run_id"] == "self-a" and c1["model_sha256"] == a["model_sha256"], "소비 1 = A", out)

    rc, out = run("produce.py", env("pb", RUN_ID="self-b", SEED="2", FAIL_AFTER_UPLOADS="2"))
    expect(rc == 137 and "PROMOTED" not in out, f"생산 B 업로드 2개 뒤 중단(rc={rc})", out)
    rc, ls = run("s3tool.py", base, "ls", "runs/self-b/")
    expect("COUNT 2" in ls, "B 객체 2개만 남음", ls)
    rc, ptr = run("s3tool.py", base, "cat", "models/current.json")
    expect(json.loads(ptr)["run_id"] == "self-a", "포인터 = A 그대로", ptr)
    rc, out = run("consume.py", env("c2"))
    c2 = result(out)
    expect(rc == 0 and c2 and c2["run_id"] == "self-a" and c2["predictions"] == c1["predictions"], "소비 2 = A · 예측 같음", out)

    rc, cor = run("s3tool.py", base, "corrupt", "runs/self-a/model.joblib")
    expect(rc == 0, "A 모델 손상 주입", cor)
    rc, out = run("consume.py", env("c3"))
    expect(rc == 3 and result(out) is None and "REFUSE" in out, f"소비 3 거부(rc={rc})", out)

    rc, out = run("produce.py", env("pc", RUN_ID="self-c", SEED="3"))
    c = result(out)
    expect(rc == 0 and c and c["previous_run_id"] == "self-a", "생산 C 승격(이전 = A)", out)
    rc, out = run("consume.py", env("c4"))
    c4 = result(out)
    expect(rc == 0 and c4 and c4["run_id"] == "self-c" and c4["model_sha256"] == c["model_sha256"], "소비 4 = C", out)
    print(f"SELFTEST OK accA={a['accuracy']} accC={c['accuracy']} predsA={c1['pred_sha256'][:12]} predsC={c4['pred_sha256'][:12]}")


if __name__ == "__main__":
    main()
