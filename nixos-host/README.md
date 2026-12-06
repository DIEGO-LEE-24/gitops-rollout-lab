<!-- [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 안내 -->
# P3 · NixOS 검증 호스트를 선언으로 관리 · 세대 복구

| 역할 | 내용 |
|---|---|
| 성격 | 개인 실습 |
| 설계 · 구현 · 실행 | 지원자 지시로 Claude Code가 설계 · 구현 · 실행 |
| 사용자 검토 | 사용자 검토 전(검토 일시 빈칸) |

## 목적
- 개발 셸이 아니라 **호스트 설정 자체**(패키지 · 서비스 계정 · systemd 서비스)를 선언 파일로 관리
- 잘못된 설정 변경 → 서비스 실패 → 이전 세대로 롤백 → 복구를 실제 세대 번호 · 시스템 경로로 기록
- 같은 선언으로 새 VM이 설정 A 그대로 부팅되는지 확인

## 구성
| 파일 | 내용 |
|---|---|
| `flake.nix` · `flake.lock` | nixpkgs `nixos-26.05` 커밋 하나로 고정(rev · narHash) · `checks.x86_64-linux.p3-generations` |
| `host.nix` | 설정 A: 서비스 계정 `verifier`(시스템 사용자 · nologin) · 패키지 curl · jq · `/etc/verifier/status.json`(environment.etc) · `verifier-http.service`(127.0.0.1:8080 · 시작 전 상태 파일 점검) |
| `bad-change.nix` | 설정 B: A 위에 변경 하나(상태 파일 경로 `status.json` → `status.jsn` 오타) |
| `test.nix` | NixOS VM 시험 정의(`pkgs.testers.runNixOSTest`) · B는 specialisation `broken`으로 미리 빌드 |
| `test_script.py` | 시험 순서 · 단계별 기록(`P3RESULT` 줄) |
| `ci_notices.py` | 빌드 로그의 `P3RESULT` 줄 → GitHub annotations |
| `../.github/workflows/p3-nixos.yml` | GitHub Actions(ubuntu-24.04 · KVM · Nix 2.36.0) · actions는 커밋 SHA 고정 |

- `flake.lock`은 Nix 없는 PC에서 작성: GitHub 원본 묶음의 NAR 해시 · 마지막 수정 시각을 계산해 기록 → CI에서 `nix flake prefetch` 결과와 대조(일치) · 빌드는 `--no-update-lock-file`
- `flake.lock`은 JSON이라 머리 주석 없음

## 장애 시나리오(A → B → A)
1. A: 선언한 설정으로 새 VM 부팅 → 부팅한 시스템을 시스템 프로필 1세대로 등록(`nix-env -p /nix/var/nix/profiles/system --set`)
2. B: 2세대로 B 등록 → `switch-to-configuration switch` → 시작 전 점검이 오타 경로를 못 읽어 서비스 실패
3. 롤백: `nix-env --rollback`(2 → 1세대) → `switch-to-configuration switch` → 서비스 복구
- 전환 · 롤백 = `nixos-rebuild switch` · `nixos-rebuild switch --rollback`이 하는 두 단계를 그대로 직접 실행
- 각 단계 기록: `/run/current-system` 경로 · 프로필 링크 · 세대 목록 · `systemctl is-active` · 상태 점검(`curl | jq -r .status`)

## 결과(run 47665348883 · 커밋 9ad5ca6 · 2026-12-06 15:11:09Z ~ 15:12:14Z · success)
| 단계 | 시스템 경로 | 프로필 | verifier-http | 상태 점검 |
|---|---|---|---|---|
| A | `/nix/store/i5dg0pvdyra37rxjmgsjd9nzapqw9kgl-nixos-system-machine-test` | system-1-link | active | rc=0 · ok |
| B | `/nix/store/bf33w0r9drhrbs07nlyr7ppbhk82yqh5-nixos-system-machine-test` | system-2-link | failed(exit-code) | rc=7 · 응답 없음 |
| A(롤백) | A와 같음 | system-1-link | active | rc=0 · ok |

- B 전환 종료코드 4(`the following units failed: verifier-http.service`) · 서비스 로그 `verifier: status file not readable: /etc/verifier/status.jsn`
- 롤백 `switching profile from version 2 to 1` · 전환 종료코드 0
- nixpkgs rev `64ac961a07ffd23b52f06ae9f6e6fc84dad7906e`
- 전체 값: `../기록/p3_nixos_ci_20261207.txt`

## 한계
- CI 안의 일회용 VM(QEMU/KVM) · 실제 서버 아님 · 서비스는 127.0.0.1에서만 들음
- 새 VM 부팅 확인은 시험의 첫 부팅 1회(두 번째 VM 따로 없음)
- B는 VM 안에서 빌드하지 않고 specialisation으로 미리 빌드해 같은 저장소에 넣음
- 부트로더 없음(커널 직접 부팅 · GRUB 끔) → switch의 부트로더 설치 단계는 경고만 · 재부팅 뒤 부트 메뉴 세대 선택은 확인 안 함
- 실패 감지 · 롤백 결정은 시험 스크립트에 고정(자동 롤백 장치 아님) · 1회 실행

## 실행
- GitHub Actions: `nixos-host/**` 또는 워크플로 파일이 바뀐 push(`lab/p3-nixos-host` · `main`) · 수동 실행
- Nix + KVM이 있는 Linux: `nix build -L ./nixos-host#checks.x86_64-linux.p3-generations`
