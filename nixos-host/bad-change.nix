# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 설정 B(잘못된 변경): 상태 파일 경로 오타 하나(status.json → status.jsn).
# A 선언(host.nix) 위에 이 모듈만 더함 → verifier-http 시작 전 점검이 실패 → 서비스 failed · 상태 점검 실패.
{ lib, ... }:
{
  p3.verifier.statusFile = lib.mkForce "/etc/verifier/status.jsn";
}
