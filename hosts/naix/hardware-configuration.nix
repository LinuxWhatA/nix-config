# naix 硬件差异（内核、数据盘、VM 变体）；公共 btrfs+tmpfs 布局在 hardware.btrfsRoot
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

  # NTFS 数据盘共用同一组选项：属主/权限引用 users.nix 的固定 UID。
  # 选型依据：内核 7.1+ 的新 ntfs 驱动支持这整套选项；nofail/x-systemd.device-timeout
  # 属 systemd 层，避免慢盘或坏盘拖住启动。SSD 的 TRIM 交给 services.fstrim（默认 weekly），
  # 不在这里常驻 discard。
  ntfsOptions = [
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
in
{
  imports = [ flake.config.nixosModules.hardware.btrfs-root ];

  hardware.btrfsRoot = {
    enable = true;
    device = "/dev/nvme0n1";
    swapSize = "8G";
  };

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci"
    "usbhid"
    "sd_mod"
  ];
  boot.kernelModules = [
    "kvm-amd"
    "nct6775"
  ];

  # nix build .#nixosConfigurations.naix.config.system.build.vmWithDisko
  virtualisation.vmVariantWithDisko = {
    virtualisation = {
      fileSystems."/persist".neededForBoot = true;
      memorySize = 8192;
      cores = 6;
    };
  };

  fileSystems."/mnt/Files" = {
    device = "/dev/disk/by-label/Files";
    fsType = "ntfs";
    options = ntfsOptions;
  };

  fileSystems."/mnt/TiPlus5000" = {
    device = "/dev/disk/by-label/TiPlus5000";
    fsType = "ntfs";
    options = ntfsOptions;
  };

  networking.useDHCP = lib.mkDefault true;
}
