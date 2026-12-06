# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 저장소 접근: S3 호환 서버(클러스터 안) 또는 로컬 디렉터리(자체 시험용).
# STORE 환경변수: 비어 있거나 "s3" → S3(S3_ENDPOINT · S3_ACCESS_KEY · S3_SECRET_KEY · S3_BUCKET), "dir:/경로" → 디렉터리.
# 키 형식: runs/<RUN_ID>/<파일> · models/current.json(승격 포인터).
import hashlib
import io
import os
import pathlib

BUCKET_DEFAULT = "ml-artifacts"
POINTER_KEY = "models/current.json"


def sha256_bytes(b):
    return hashlib.sha256(b).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class DirStore:
    """디렉터리를 버킷처럼 쓴다(자체 시험 전용). 쓰기는 임시 파일 → 이름 바꾸기."""

    def __init__(self, root):
        self.root = pathlib.Path(root)
        self.where = f"dir:{self.root}"

    def _p(self, key):
        return self.root.joinpath(*key.split("/"))

    def ensure_bucket(self):
        self.root.mkdir(parents=True, exist_ok=True)
        return False

    def put_bytes(self, key, data, content_type="application/octet-stream"):
        p = self._p(key)
        p.parent.mkdir(parents=True, exist_ok=True)
        tmp = p.with_name(p.name + ".tmp")
        tmp.write_bytes(data)
        os.replace(tmp, p)

    def put_file(self, key, path):
        self.put_bytes(key, pathlib.Path(path).read_bytes())

    def get_bytes(self, key):
        p = self._p(key)
        return p.read_bytes() if p.is_file() else None

    def list(self, prefix):
        out = []
        for p in sorted(self.root.rglob("*")):
            if p.is_file() and not p.name.endswith(".tmp"):
                k = p.relative_to(self.root).as_posix()
                if k.startswith(prefix):
                    out.append((k, p.stat().st_size))
        return out


class S3Store:
    """S3 호환 서버. 경로 방식 주소 · 평문 HTTP(클러스터 안 서비스) · 리전 고정(위치 조회 생략)."""

    def __init__(self):
        from minio import Minio  # S3 일반 SDK(서버 종류와 무관)

        self.bucket = os.environ.get("S3_BUCKET", BUCKET_DEFAULT)
        endpoint = os.environ["S3_ENDPOINT"]
        self.where = f"s3://{endpoint}/{self.bucket}"
        self.c = Minio(
            endpoint,
            access_key=os.environ["S3_ACCESS_KEY"],
            secret_key=os.environ["S3_SECRET_KEY"],
            secure=False,
            region=os.environ.get("S3_REGION", "us-east-1"),
        )

    def ensure_bucket(self):
        if self.c.bucket_exists(self.bucket):
            return False
        self.c.make_bucket(self.bucket)
        return True

    def put_bytes(self, key, data, content_type="application/octet-stream"):
        self.c.put_object(self.bucket, key, io.BytesIO(data), len(data), content_type=content_type)

    def put_file(self, key, path):
        self.put_bytes(key, pathlib.Path(path).read_bytes())

    def get_bytes(self, key):
        from minio.error import S3Error

        try:
            r = self.c.get_object(self.bucket, key)
        except S3Error as e:
            if e.code in ("NoSuchKey", "NoSuchObject", "NotFound"):
                return None
            raise
        try:
            return r.read()
        finally:
            r.close()
            r.release_conn()

    def list(self, prefix):
        return sorted(
            (o.object_name, o.size) for o in self.c.list_objects(self.bucket, prefix=prefix, recursive=True)
        )


def open_store():
    spec = os.environ.get("STORE", "s3")
    if spec.startswith("dir:"):
        return DirStore(spec[4:])
    if spec == "s3":
        return S3Store()
    raise SystemExit(f"STORE 값을 모름: {spec!r} (s3 또는 dir:/경로)")


def write_manifest(run_dir, names, out_path):
    """sha256sum 형식(해시 · 공백 두 칸 · 경로) 매니페스트. 경로는 run_dir 기준. 매니페스트 바이트를 돌려준다."""
    lines = [f"{sha256_file(pathlib.Path(run_dir) / n)}  {n}\n" for n in sorted(names)]
    data = "".join(lines).encode()
    pathlib.Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    pathlib.Path(out_path).write_bytes(data)
    return data


def artifactcheck(root, run_id, manifest_path):
    """저장소의 Go CLI artifactcheck를 부른다(0 OK · 2 MISSING · 3 MISMATCH · 64/65/66/70). (종료코드, 출력)을 돌려준다."""
    import subprocess

    exe = os.environ.get("ARTIFACTCHECK", "artifactcheck")
    p = subprocess.run(
        [exe, "-root", str(root), "-run", run_id, "-expect", str(manifest_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    return p.returncode, (p.stdout + p.stderr).strip()


def read_manifest_paths(data):
    paths = []
    for line in data.decode().splitlines():
        if line.strip() and not line.startswith("#"):
            paths.append(line.split(" ", 1)[1].lstrip(" *"))
    return paths
