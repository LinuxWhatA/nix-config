# 动机：PNG 透明边缘裁边直接复用 mogrify 原生 -trim，不另维护自写裁边脚本；Dolphin 服务菜单
#       直接执行它，同时把 imagemagick 放进 home.packages 供终端直接调用 mogrify。
# 取舍：接受 mogrify 原生语义——原地覆盖、全透明或纯色图会写成 1×1、无桌面完成通知；
#       -define png:color-type=6 用于避免低色数 RGBA 被自动改存为调色板格式。
{ pkgs, ... }:

{
  home.packages = [ pkgs.imagemagick ];

  xdg.dataFile."kio/servicemenus/png-trim.desktop" = {
    # KDE 只直接运行已授权的本地动作；Store 文件不能在点击时再补执行位。
    executable = true;
    text = ''
      [Desktop Entry]
      Type=Service
      MimeType=image/png;
      Actions=pngTrim;
      X-KDE-ServiceTypes=KonqPopupMenu/Plugin
      X-KDE-Priority=TopLevel

      [Desktop Action pngTrim]
      Name=裁剪透明边
      Icon=image-png
      Exec=mogrify -define png:color-type=6 -trim +repage -- %F
    '';
  };
}
