# 订阅由机场控制且每次更新重写，mihomo 1.19 的两项要求只能在应用自管的订阅增强里满足，
# nix 侧无处可插：脚本扩展（profiles/<uid>.js，uid 随机生成）删掉已被移除的
# global-client-fingerprint，并把 fallback-filter.geosite 的 gfw 换成 geosite.dat 里
# 实际存在的 geolocation-!cn（v2fly 数据集 2022 年后不再产出 gfw）。
{
  config,
  ...
}:
{
  programs.clash-verge = {
    enable = true;
    tunMode = true;
    serviceMode = true;
  };
  # 7890 只给局域网设备当代理，不对全局放行。extraInputRules 只在 nftables 后端生效
  # （base/nftables.nix 已启用）；下面断言切回 iptables 时求值失败而非静默忽略。
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/16 tcp dport 7890 accept
  '';

  assertions = [
    {
      assertion = config.networking.firewall.backend == "nftables";
      message = "gui/clash.nix 的 7890 局域网放行依赖 nftables 防火墙后端（见 base/nftables.nix）";
    }
  ];
}
