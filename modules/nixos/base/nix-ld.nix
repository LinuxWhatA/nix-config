{ lib, pkgs, ... }:

{
  # 注：envfs 是独立的 /usr/bin 兜底（shebang 硬编码）方案，与 nix-ld 作用不同，
  # 不要把它误当作 nix-ld 的替代/继承者而合并。
  #
  # libraries 与上游默认集按 union 合并（默认已含 zlib / stdenv.cc.cc / curl /
  # openssl / libssh 等），此处只追加默认集没有、但黑盒二进制实测常缺的库，
  # 勿从零维护大清单，也不要塞 webkitgtk 这类重包（会拖累系统 buildEnv）。
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      icu # 版本敏感，预编译二进制最常缺之一
      libepoxy # GL/EGL dispatch，图形类黑盒会要
    ];
  };

  services.envfs.enable = lib.mkDefault true;
}
