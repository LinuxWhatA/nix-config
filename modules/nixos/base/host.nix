# 主机公共身份属性：所有主机一致的样板，差异项在主机内直接覆盖即可
# （普通赋值优先级高于 mkDefault，无需 mkForce）
{ flake, lib, ... }:

{
  # 蓝牙模块是否启用不能反推硬件存在（无硬件主机同样是 enable = false），
  # 故由主机显式声明硬件事实，供 checks 区分「无蓝牙硬件」与「漏装蓝牙栈」。
  options.hardware.bluetoothPresent = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "本机存在蓝牙硬件；仅作 flake checks 的前提，不参与系统配置";
  };

  config = {
    # /etc/nixos 指向仓库本身：nh/nixos-rebuild 的就地入口
    environment.etc."nixos".source = flake.inputs.self.outPath;

    # 记录构建时仓库 commit，nixos-version --configuration-revision 可查
    system.configurationRevision = flake.inputs.self.rev or flake.inputs.self.dirtyRev or null;

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
    system.stateVersion = lib.mkDefault "26.11";
    home-manager.users.${flake.config.me.username}.home.stateVersion = lib.mkDefault "26.11";
  };
}
