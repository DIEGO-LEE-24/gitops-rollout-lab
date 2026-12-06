# [Claude Code 구현 · 12-07 · 사용자 검토 전] P3 설정 A(정상): 검증 호스트의 서비스 계정 · 패키지 · systemd 서비스를 선언.
# - 서비스 계정 verifier(시스템 사용자 · 로그인 셸 없음)
# - 패키지 curl · jq(상태 점검 명령에 씀)
# - /etc/verifier/status.json(environment.etc로 선언) → verifier-http.service가 127.0.0.1:8080에서 제공
# - 시작 전 점검: 선언한 상태 파일을 읽을 수 없으면 서비스가 시작하지 않고 실패(설정 B가 이 경로를 잘못 바꿈)
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.p3.verifier;

  precheck = pkgs.writeShellScript "verifier-precheck" ''
    if [ ! -r "$1" ]; then
      echo "verifier: status file not readable: $1" >&2
      exit 1
    fi
    echo "verifier: status file ok: $1"
  '';
in
{
  options.p3.verifier = {
    statusFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/verifier/status.json";
      description = "서비스가 제공할 상태 파일 경로(이 파일이 있는 디렉터리를 HTTP로 제공).";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "127.0.0.1에서 듣는 포트.";
    };
  };

  config = {
    users.groups.verifier = { };
    users.users.verifier = {
      isSystemUser = true;
      group = "verifier";
      description = "P3 verifier service account";
    };

    environment.systemPackages = [
      pkgs.curl
      pkgs.jq
    ];

    environment.etc."verifier/status.json".text = builtins.toJSON {
      service = "verifier";
      status = "ok";
    };

    systemd.services.verifier-http = {
      description = "P3 verifier HTTP (serves declared status file)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig = {
        User = "verifier";
        Group = "verifier";
        ExecStartPre = "${precheck} ${cfg.statusFile}";
        ExecStart = "${pkgs.python3}/bin/python3 -m http.server ${toString cfg.port} --bind 127.0.0.1 --directory ${dirOf cfg.statusFile}";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
      };
    };
  };
}
