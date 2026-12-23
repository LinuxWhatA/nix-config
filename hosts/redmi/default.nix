# redmi 主机
{ flake, ... }:
let
  inherit (flake) inputs;
in
{
  imports = [
    inputs.hardware.nixosModules.common-pc-laptop
    inputs.hardware.nixosModules.common-pc-laptop-ssd
    inputs.hardware.nixosModules.common-gpu-amd
    inputs.hardware.nixosModules.common-cpu-amd
    inputs.hardware.nixosModules.common-cpu-amd-pstate

    flake.config.nixosModules.profiles.desktop-host
    flake.config.nixosModules.virtualization.rdp-windows

    ./configuration.nix
  ];

  # winapps 是 redmi 专属（RDPWindows 虚拟机与 /mnt/Data 挂载都在本机），不进
  # home/gui 的共享 bundle：naix/wsl 导入会指向不存在的虚拟机与路径
  home-manager.users.${flake.config.me.username}.imports = [
    flake.config.homeModules.gui.winapps
  ];
}
