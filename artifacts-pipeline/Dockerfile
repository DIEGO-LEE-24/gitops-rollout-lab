# [Claude Code 구현 · 12-06 · 사용자 검토 전] P2 생산자 · 소비자 · 점검 도구 이미지.
# artifactcheck는 CI 러너에서 정적 빌드(CGO_ENABLED=0)해 build/에 둔 것을 복사한다(저장소 artifactcheck/ 그대로).
# 기반 이미지는 태그 + 다이제스트로 고정(12-06 Docker Hub에서 확인한 3.12.16-slim-trixie 목록 다이제스트).
FROM python:3.12.16-slim-trixie@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1 HOME=/tmp
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt && rm /tmp/requirements.txt
COPY build/artifactcheck /usr/local/bin/artifactcheck
COPY app/ /app/
USER 10001:10001
WORKDIR /tmp
CMD ["python", "/app/consume.py"]
