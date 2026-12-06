# P4 OpenSearch 이미지: 공식 이미지(태그 + 목록 다이제스트 고정)에 S3 스냅숏 플러그인만 더한다.
# 3.10.1 목록 다이제스트는 2026-12-07 레지스트리 docker-content-digest로 확인한 값.
# repository-s3는 공식 배포처에서 이름으로 설치(설치 도구가 같은 판을 골라 체크섬을 확인).
FROM docker.io/opensearchproject/opensearch:3.10.1@sha256:02358b2be62b268a404a54581184d027ac0dfa8f875be15fe4c4fa3f8884f464
RUN /usr/share/opensearch/bin/opensearch-plugin install --batch repository-s3
COPY --chown=1000:1000 --chmod=0755 p4-start.sh /usr/share/opensearch/p4-start.sh
ENTRYPOINT ["/usr/share/opensearch/p4-start.sh"]
CMD ["opensearch"]
