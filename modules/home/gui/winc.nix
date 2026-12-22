# Winc 编辑器：用户级 GUI 应用，随 home-manager 装用户 profile，不进系统 environment.systemPackages；
# 包内 desktop/MIME/文件管理器动作经 XDG_DATA_DIRS 对 KDE 可见（与 tracedraw 同法）。
# 不占通用类型（text/plain 等）：只登记 winc 自己的项目类型与 URL 协议，避免抢走别家默认应用。
{ pkgs, ... }:

{
  home.packages = [ pkgs.winc ];

  # mimeApps 模块默认 enable=false，只设 defaultApplications 不会生成 ~/.config/mimeapps.list，
  # 双击 .winc-project 与点击 winc:// 链接就不会落到 winc 上。
  xdg.mimeApps.enable = true;
  xdg.mimeApps.defaultApplications = {
    # 类型由包内 share/mime/packages/winc.xml 注册（见 packages/winc）
    "application/x-winc-project" = [ "winc.desktop" ];
    "x-scheme-handler/winc" = [ "winc-url-handler.desktop" ];
  };
}
