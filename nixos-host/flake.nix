# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 · NixOS 검증 호스트를 선언으로 관리 · 세대 복구.
# - nixpkgs는 nixos-26.05 가지의 커밋 하나로 고정(flake.lock에 rev · narHash 기록 · CI는 잠금 파일을 바꾸지 않고 실행)
# - nixosModules.verifier-host = 설정 A(host.nix) · 설정 B는 A 위에 변경 모듈 하나(bad-change.nix)
# - checks.x86_64-linux.p3-generations = NixOS VM 시험(test.nix · test_script.py): A 부팅 → B 전환(실패) → A 롤백(복구)
{
  description = "P3 · NixOS 검증 호스트 선언 관리 · 세대 복구(A → B → A)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      nixosModules.verifier-host = ./host.nix;
      nixosModules.bad-change = ./bad-change.nix;

      checks.${system}.p3-generations = pkgs.testers.runNixOSTest ./test.nix;
    };
}
