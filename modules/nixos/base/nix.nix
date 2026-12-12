{
  flake,
  lib,
  ...
}:

{
  # pkgs 的构造参数来自 flake.config.pkgsArgs（与 flake 侧共用同一份，勿在此另写）
  nixpkgs = flake.config.pkgsArgs;

  nix = {
    channel.enable = false;

    # 只靠手动 nh clean 时，store 会一直涨到人想起来清理为止；口径与 home/cli/nh.nix 的
    # --keep-since 14d 保持一致，避免自动与手动两条清理策略各删各的。
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };

    settings = {
      trusted-users = [
        "root"
        "@wheel"
      ];
      allowed-users = [
        "root"
        "@users"
      ];
      auto-optimise-store = lib.mkDefault true;
      experimental-features = [
        "flakes"
        "nix-command"
        "configurable-impure-env"
      ];
      impure-env = [
        "http_proxy"
        "https_proxy"
      ];

      # GC 时保留当前系统构建闭包（drv 及其所有输入输出，含 FOD 与编译器），
      # 防止 gnulib/gcc 等被回收后从网络重新下载。
      keep-outputs = true;

      # mkDefault 赢不过 nixpkgs 的 mkAfter 默认值，故 mkForce
      # 列表与 flake.nix 的 nixConfig 共用同一份（数据在 config.nix），避免两处漂移
      substituters = lib.mkForce flake.config.nixSubstituters;
    };
  };
}
