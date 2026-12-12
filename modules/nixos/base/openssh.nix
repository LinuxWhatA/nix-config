{
  lib,
  flake,
  config,
  ...
}:

let
  me = flake.config.me.username;

  # 持久化根（tmpfs 根 + impermanence）下，主机密钥必须落在 /persist，
  # 否则每次重启重生成、客户端 known_hosts 全部报变更。
  # 未导入 impermanence 时 persistence 选项不存在，需先探测：这是本模块唯一
  # 的跨模块隐式依赖，其余配置与持久化无关。
  hasOptinPersistence =
    (config.environment ? persistence) && (config.environment.persistence ? "/persist");

  persistDir = lib.optionalString hasOptinPersistence "/persist";
in
{
  # 本模块只放 sshd 的共享策略，不开服务：sshd 是面向特定主机的入口，
  # 由 profile（desktop-host）或主机自己打开。默认关闭能让没有远程登录需求的主机
  # （如 wsl）不开这个攻击面。
  services.openssh = {
    settings = {
      # Harden
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      # keyboard-interactive 走 PAM：nixpkgs 在 PasswordAuthentication = false 时已关掉
      # sshd 的 unixAuth，此处是纵深防御——日后改回密码认证或加 PAM 规则时不会静默开口子
      KbdInteractiveAuthentication = false;

      # 自动移除过期 socket
      StreamLocalBindUnlink = "yes";
      # 允许转发 WAYLAND_DISPLAY 环境变量
      AcceptEnv = [ "WAYLAND_DISPLAY" ];
      X11Forwarding = true;
    };

    # 与上游默认同形（rsa/4096 + ed25519 + mldsa44-ed25519），只把路径挪到
    # 持久化目录：只写 ed25519 一项会静默丢掉 RSA 兼容与后量子混合密钥。
    # 条件不成立时不定义，保留上游默认的 /etc/ssh 三项。
    hostKeys = lib.mkIf hasOptinPersistence [
      {
        type = "rsa";
        bits = 4096;
        path = "${persistDir}/etc/ssh/ssh_host_rsa_key";
      }
      {
        type = "ed25519";
        path = "${persistDir}/etc/ssh/ssh_host_ed25519_key";
      }
      {
        type = "mldsa44-ed25519";
        path = "${persistDir}/etc/ssh/ssh_host_mldsa44_ed25519_key";
      }
    ];
  };

  # root 禁止 SSH 登录（含密钥）：authorizedKeys 仅授给普通用户
  users.users.${me}.openssh.authorizedKeys.keys = [
    flake.config.me.sshKey
  ];
}
