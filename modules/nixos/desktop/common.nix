# 桌面会话公共栈：keyring（Secret 服务）、upower（电源/亮度）、polkit（认证弹窗）、
# xdg.portal 总开关。导入本文件的合成器只声明自己的 extraPortals/config，不重复这四项；
# 现由 labwc/niri/denial/plasma6 导入。gnome/cosmic/xfce 未导入——上游桌面模块已各自启用
# 这四项（desktop-managers 里的 gnome/cosmic、x11 的 xfce，均为 mkDefault 或直接赋值），
# 故它们接进本仓时不需要 import；新合成器若上游没有这些默认，必须 import 本文件。
{
  services.gnome.gnome-keyring.enable = true;
  services.upower.enable = true;
  security.polkit.enable = true;
  xdg.portal.enable = true;
}
