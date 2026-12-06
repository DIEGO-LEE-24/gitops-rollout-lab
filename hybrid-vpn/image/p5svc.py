"""P5 시험용 HTTP 서비스(표준 라이브러리만).

서비스 포트:
  /healthz       → "ok"
  /echo?m=표지   → "<이름> m=<표지> client=<보낸 쪽 주소>"  (표지는 요청 줄과 응답 본문에 같이 실린다)
  /probe         → "<이름> probe"
  /blob?size=N   → 결정적 바이트 N개(최대 8 MiB) · 헤더 X-Sha256
관리 포트(--admin-port, 선택):
  /              → "admin <이름>"  (방화벽이 클라우드 쪽에서 막는지 확인하는 용도)
요청마다 표준오류에 한 줄 남긴다(보낸 쪽 주소 · 경로).
"""

import argparse
import hashlib
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BLOB = 8 * 1024 * 1024
_blob_cache = {}


def blob(n):
    """같은 크기면 늘 같은 바이트(sha256 사슬)."""
    if n not in _blob_cache:
        out = bytearray()
        i = 0
        while len(out) < n:
            out += hashlib.sha256(b"p5-blob" + i.to_bytes(8, "big")).digest()
            i += 1
        data = bytes(out[:n])
        _blob_cache[n] = (data, hashlib.sha256(data).hexdigest())
    return _blob_cache[n]


def make_handler(name, admin):
    class H(BaseHTTPRequestHandler):
        server_version = "p5svc"

        def log_message(self, fmt, *args):
            sys.stderr.write("%s %s %s\n" % (name, self.client_address[0], fmt % args))

        def _send(self, code, body, ctype="text/plain; charset=utf-8", extra=None):
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            for k, v in (extra or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            u = urllib.parse.urlsplit(self.path)
            q = urllib.parse.parse_qs(u.query)
            client = "%s:%s" % self.client_address[:2]
            if admin:
                self._send(200, ("admin %s client=%s\n" % (name, client)).encode())
                return
            if u.path == "/healthz":
                self._send(200, b"ok\n")
            elif u.path == "/echo":
                m = q.get("m", [""])[0]
                self._send(200, ("%s m=%s client=%s\n" % (name, m, client)).encode())
            elif u.path == "/probe":
                self._send(200, ("%s probe\n" % name).encode())
            elif u.path == "/blob":
                try:
                    n = int(q.get("size", ["1048576"])[0])
                except ValueError:
                    n = -1
                if not 0 < n <= MAX_BLOB:
                    self._send(400, b"bad size\n")
                    return
                data, digest = blob(n)
                self._send(200, data, "application/octet-stream", {"X-Sha256": digest})
            else:
                self._send(404, b"not found\n")

    return H


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--admin-port", type=int, default=0)
    a = ap.parse_args()
    servers = [ThreadingHTTPServer(("0.0.0.0", a.port), make_handler(a.name, False))]
    if a.admin_port:
        servers.append(ThreadingHTTPServer(("0.0.0.0", a.admin_port), make_handler(a.name, True)))
    for s in servers[1:]:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    sys.stderr.write("%s listening %s\n" % (a.name, [s.server_address[1] for s in servers]))
    sys.stderr.flush()
    servers[0].serve_forever()


if __name__ == "__main__":
    main()
