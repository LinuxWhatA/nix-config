# 防火墙统一走 nftables 后端：extraInputRules 只在 nftables 后端参与生成，
# iptables 后端会静默忽略，需改用 extraCommands 往 nixos-fw 链手插规则。
# libvirtd 的 firewallBackend 默认跟随本项，故不必在 qemu.nix 里另设。
{
  networking.nftables.enable = true;
}
