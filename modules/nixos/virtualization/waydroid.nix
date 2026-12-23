# WayDroid
{ pkgs, ... }:

{
  virtualisation.waydroid.enable = true;
  environment.systemPackages = [ pkgs.wl-clipboard ];

  # 运行时初始化（libhoudini、多窗口、剪贴板挂载）不是声明式配置，见 docs/waydroid.md
}
