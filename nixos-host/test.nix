# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 NixOS VM 시험 정의(pkgs.testers.runNixOSTest).
# - 노드 machine = 설정 A(host.nix)로 새로 부팅하는 VM
# - 설정 B(host.nix + bad-change.nix)는 같은 선언 안의 specialisation "broken"으로 미리 빌드
#   (VM 안에서는 빌드 · 내려받기를 하지 않으므로 B의 시스템 경로를 A의 저장소 안에 함께 넣어 둠)
# - 전환 · 롤백 순서는 test_script.py(nixos-rebuild switch와 같은 두 단계: nix-env --set → switch-to-configuration switch)
{
  name = "p3-verifier-generations";

  nodes.machine =
    { ... }:
    {
      imports = [ ./host.nix ];

      specialisation.broken.configuration = {
        imports = [ ./bad-change.nix ];
      };

      # 시험 VM은 커널을 직접 부팅한다. GRUB을 끄면 switch의 부트로더 단계가 경고만 내고 넘어간다(nixpkgs switch-test와 같은 방식).
      boot.loader.grub.enable = false;
      system.switch.enable = true;
    };

  testScript = builtins.readFile ./test_script.py;
}
