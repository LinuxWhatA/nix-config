# 桌面主机功能组合（profile）：把桌面共享特性收成一个模块，主机只需一行导入。
# 硬件差异（common-pc-* vs common-pc-laptop-*）、waydroid、grub 仍留在各主机 default.nix。
#
# 放在 modules/nixos/profiles/ 而不是 modules/flake/：它是 NixOS 侧的装配知识，与
# flake outputs 无关。与兄弟模块同处一棵树，故一律用相对路径引用——nixd/statix 能直接
# 解析到目标文件，也不必经 flake.config.nixosModules 的字符串键再跳一层。
{ flake, ... }:
let
  me = flake.config.me.username;
in
{
  imports = [
    ../base/default.nix
    ../desktop/console.nix
    ../desktop/inputmethod.nix
    ../desktop/plasma6.nix
    ../gui/uur.nix
    ../gui/thunar.nix
    ../gui/clash.nix
    ../gui/steam.nix
    ../gui/uudeck.nix
    ../gui/flatpak.nix
    ../hardware/bluetooth.nix
    ../hardware/graphics.nix
    ../hardware/persist.nix
    ../hardware/power.nix
    ../services/fwupd.nix
    ../services/linyaps.nix
    ../services/networking.nix
    ../services/pipewire.nix
    ../virtualization/qemu.nix
  ];

  home-manager.users.${me}.imports = [
    ../../home/cli/default.nix
    ../../home/gui/default.nix
  ];

  # sshd 的策略与 hardening 在 base/openssh.nix，服务本身按主机开：桌面主机要远程登录
  services.openssh.enable = true;
}
