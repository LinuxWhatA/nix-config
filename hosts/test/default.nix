# test 模块测试机
{ flake, ... }:
{
  imports = [
    # 公共 grub 已覆盖本箱想验证的 boot/loader 求值面；redmi 专属 GRUB 差异
    # （a1ive 编译链、Windows/PE 启动项）不该经主机互相引用进测试箱
    flake.config.nixosModules.hardware.grub
    ./configuration.nix
    flake.config.nixosModules.base.host
    flake.config.nixosModules.base.nix
    flake.config.nixosModules.base.zsh
    flake.config.nixosModules.base.users
    flake.config.nixosModules.base.openssh
    # test 未经 base/default.nix 整体导入，显式补 nftables 以与实机保持同一防火墙后端
    flake.config.nixosModules.base.nftables
  ];

  home-manager.users.${flake.config.me.username}.imports = [
    flake.config.homeModules.cli.default
  ];

  # base.openssh 只提供 sshd 策略、不开服务；test 专门验证 hardening 承诺（拒 root/密码登录），
  # 故显式打开，否则 checks 的 sshd 断言在 test 上退化为空转。
  services.openssh.enable = true;
}
