# 默认开、主机可关：沿用上游开关。关掉后不装 linyaps / linyaps-box /
# linyaps-web-store-installer，也不留 linglong entries profile、DBus 服务、
# systemd/tmpfiles 包与 deepin-linglong 系统用户（上游 services.linyaps 的全部配置）。
{
  lib,
  ...
}:
{
  services.linyaps.enable = lib.mkDefault true;
}
