#!/bin/bash
# 시작 전 S3 자격 증명을 키스토어(보안 설정)에 넣고 공식 진입점으로 넘긴다.
# 값은 파드 환경 변수(Secret s3-cred 참조)에서만 읽고 출력하지 않는다. 키스토어는 컨테이너 안에만 남는다.
set -euo pipefail
cd /usr/share/opensearch
if [ -n "${S3_ACCESS_KEY:-}" ] && [ -n "${S3_SECRET_KEY:-}" ]; then
	printf '%s' "$S3_ACCESS_KEY" | bin/opensearch-keystore add --stdin --force s3.client.default.access_key
	printf '%s' "$S3_SECRET_KEY" | bin/opensearch-keystore add --stdin --force s3.client.default.secret_key
	echo "p4-start: 키스토어에 s3.client.default 자격 증명 넣음"
fi
exec ./opensearch-docker-entrypoint.sh "$@"
