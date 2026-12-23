{ config, ... }:

{
  programs.nh = {
    enable = true;
    clean.enable = true;
    clean.extraArgs = "--keep-since 14d --keep 10";
    # 家目录取 HM 的 config.home.homeDirectory，而不是拼 /home/<用户>：
    # 用户名由 flake.config.me 决定，家目录位置却由 HM 决定，两处不能互相假设
    flake = "${config.home.homeDirectory}/nix-config";
  };
}
