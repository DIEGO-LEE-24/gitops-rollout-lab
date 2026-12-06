"""정해진 간격의 HTTP 확인(표준 라이브러리만).

사용: p5probe.py URL 간격초 제한초
줄마다: <시작 epoch ms> <끝 epoch ms> <순번> OK <상태코드> | FAIL <오류 종류:내용>
간격은 단조 시계 기준으로 맞춘다(요청이 늦어지면 다음 확인을 바로 시작하고 일정을 다시 잡음).
매 요청은 새 TCP 연결이다(연결 재사용 없음).
"""

import sys
import time
import urllib.request


def main():
    url, interval, timeout = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    seq = 0
    nxt = time.monotonic()
    while True:
        seq += 1
        t0 = time.time()
        try:
            with opener.open(url, timeout=timeout) as r:
                r.read(256)
                res = "OK %d" % r.status
        except Exception as e:  # 시간 초과 · 연결 거부 · 경로 없음 모두 실패로 센다
            detail = str(getattr(e, "reason", e)).replace(" ", "_")[:80]
            res = "FAIL %s:%s" % (type(e).__name__, detail)
        t1 = time.time()
        print("%d %d %d %s" % (int(t0 * 1000), int(t1 * 1000), seq, res), flush=True)
        nxt += interval
        d = nxt - time.monotonic()
        if d > 0:
            time.sleep(d)
        else:
            nxt = time.monotonic()


if __name__ == "__main__":
    main()
