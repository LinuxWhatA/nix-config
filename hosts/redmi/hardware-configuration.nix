# redmi 硬件差异（内核、参数、数据盘）；公共 btrfs+tmpfs 布局在 hardware.btrfsRoot
{
  flake,
  lib,
  config,
  ...
}:
let
  me = flake.config.me.username;
  uid = toString config.users.users.${me}.uid;
  gid = toString config.users.groups.${config.users.users.${me}.group}.gid;
in
{
  imports = [ flake.config.nixosModules.hardware.btrfs-root ];

  hardware.btrfsRoot = {
    enable = true;
    device = "/dev/nvme0n1";
    swapSize = "16G";
  };

  boot = {
    initrd.availableKernelModules = [
      "nvme"
      "xhci_pci"
      "usb_storage"
      "sd_mod"
    ];
    initrd.kernelModules = [ "ntfs" ];
    kernelModules = [ "kvm-amd" ];
    kernelParams = [
      "amdgpu.abmlevel=0"
      "acpi.ec_no_wakeup=1"
      "no_console_suspend"
    ];
  };

  fileSystems."/mnt/Data" = {
    device = "/dev/disk/by-label/Data";
    fsType = "ntfs";
    options = [
      "rw" # 显式读写；defaults 会展开出 dev/suid，与下面的 nodev/nosuid 语义打架
      "noatime" # 数据盘不更新访问时间，减少元数据写入
      "nofail" # 挂载失败不卡启动
      "x-systemd.device-timeout=10s" # 设备迟迟不出现时 10s 放弃，不等满默认 90s
      "nodev" # 禁止设备文件
      "nosuid" # 禁止 suid 位
      "uid=${uid}" # 映射所有者为你的用户
      "gid=${gid}" # 映射组为 users 组
      "dmask=022" # 目录权限: 755
      "fmask=133" # 文件权限: 644
      "windows_names" # 拒绝创建 Windows 不接受的名称
      "nocase" # 大小写不敏感查找，与 Windows 行为一致
      "x-gvfs-show" # 在文件管理器中显示盘符
    ];
  };

  networking.useDHCP = lib.mkDefault true;
}
