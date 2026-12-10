# 用户接入：任意主机一行导入本文件即可获得
#   - 用户创建（shell、组、密码）
#   - home-manager 系统内托管
#   - 注：用户模块注入必须在各主机各自的 home-manager.users.<name>.imports 中
#     写明（HM 的该选项不接受 mkDefault/mkForce 包装，无法集中设默认值）
{ flake, pkgs, ... }:
{
  users.users.${flake.config.me.username} = {
    isNormalUser = true;
    # 固定 UID：NTFS 挂载选项（hosts/*/hardware-configuration.nix）的 uid= 要引用同一事实，
    # 自动分配虽然当前也是 1000，但换机器/加用户后不再保证。
    uid = 1000;
    shell = pkgs.zsh;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    # 仅首次创建用户时生效，之后可通过 passwd 自行修改
    initialHashedPassword = "$6$6aT0cza7dVGIOdsf$ICgv1WOo255hp41vzsz2c7m1BtI51MFfmR7K7qJdJ4zRR2yFSNS0mKsqSMhMPPSWbShpi5UzgMmOkd/9UMxEg0";
  };

  home-manager.backupFileExtension = "hm-backup";
  # 备份名固定，故第二次 activation 会被上一次留下的 .hm-backup 挡住（HM 直接失败退出，
  # 整个用户环境都激活不了）。允许覆盖旧备份：冲突时用最新的替掉过期的，才叫幂等。
  home-manager.overwriteBackup = true;
}
