# P5 실습 이미지 하나를 게이트웨이 · 온프레미스 서비스 · 온프레미스 클라이언트 · kind 파드가 같이 쓴다.
# 베이스는 태그 + 다이제스트 고정, 패키지는 판 고정(Alpine 3.24 main · 2026-12-07 APKINDEX 기준).
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk add --no-cache \
      wireguard-tools-wg=1.0.20260223-r0 \
      iproute2-minimal=7.0.0-r0 \
      nftables=1.1.6-r1 \
      tcpdump=4.99.6-r1 \
      curl=8.23.0-r0 \
      iputils-ping=20250605-r2 \
      iputils-tracepath=20250605-r2 \
      python3=3.14.10-r2

COPY p5svc.py p5probe.py /opt/p5/
COPY p5gw.sh /usr/local/bin/p5gw
RUN chmod 0755 /usr/local/bin/p5gw \
 && python3 -m py_compile /opt/p5/p5svc.py /opt/p5/p5probe.py

CMD ["sh", "-c", "trap 'exit 0' TERM INT; while :; do sleep 3600 & wait $!; done"]
