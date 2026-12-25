{
  flake,
  pkgs,
  lib,
  ...
}:

{
  virtualisation.libvirtd = {
    enable = true;
    # qemu.swtpm.enable = true;
    qemu.vhostUserPackages = with pkgs; [ virtiofsd ];
    # 按需启动虚拟机，不在开机时自动启动，避免阻塞
    onBoot = "ignore";
  };

  # libvirtd 默认 WantedBy multi-user.target 会阻塞 critical-chain ~1.6s（onBoot=ignore 下开机无需拉起）
  systemd.services.libvirtd.wantedBy = lib.mkForce [ ];
  # libvirt-guests 仅在 libvirtd 启完后恢复 VM 状态，但 onBoot="ignore" 下开机无 VM 可恢复
  # 其 After=libvirtd.service 把整条关键链拉长 ~1.6s，禁掉；
  # 因此 onShutdown 无执行者（上游默认 "suspend" 也不会生效），关机时由 libvirtd 直接终止 VM。
  systemd.services.libvirt-guests.wantedBy = lib.mkForce [ ];
  programs.virt-manager.enable = true;
  virtualisation.spiceUSBRedirection.enable = true;
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

  environment.systemPackages = with pkgs; [
    bridge-utils
    # 用户脚本本应归 HM；NixOS 模块不写 home-manager.users，且本机单用户，故放系统包
    # ——代价是进所有用户 PATH 与系统闭包
    (writeShellScriptBin "qemu-win11" ''
      exec ${pkgs.qemu}/bin/qemu-kvm -cpu host -smp 12 -m 16384 -usb -device usb-tablet \
        -bios ${pkgs.OVMF.fd}/FV/OVMF.fd $@
    '')
  ];

  networking.firewall.trustedInterfaces = [ "virbr0" ];

  users.users.${flake.config.me.username}.extraGroups = [
    "kvm"
    "libvirtd"
  ];
}
