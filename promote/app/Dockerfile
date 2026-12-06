# [Claude Code 구현 · 12-06 · 사용자 검토 전] verify 이미지 — 러너에서 미리 빌드한 정적 Go 실행 파일 하나만 담는다.
# 기반 이미지를 내려받지 않으려고 scratch를 쓴다(셸 · curl 없음 · 확인은 같은 실행 파일의 -get 모드로).
# 빌드 맥락 폴더에 verify 실행 파일과 이 파일을 함께 둔다(scripts/p1_images.sh가 v1 · v2 폴더를 따로 만든다).
FROM scratch
COPY verify /verify
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/verify"]
