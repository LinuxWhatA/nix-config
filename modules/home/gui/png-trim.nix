# 动机：PNG 透明边缘裁边直接复用 mogrify 原生 -trim，不另维护自写裁边脚本；经 XDG「打开方式」
#       列表直接执行它，同时把 imagemagick 放进 home.packages 供终端直接调用 mogrify。
# 取舍：接受 mogrify 原生语义——原地覆盖、全透明或纯色图会写成 1×1、无桌面完成通知；
#       -define png:color-type=6 用于避免低色数 RGBA 被自动改存为调色板格式。
{ pkgs, ... }:

{
  home.packages = [ pkgs.imagemagick ];

  # XDG「打开方式」只列按 MimeType 注册的 desktop entry；NoDisplay 避免动作出现在应用启动器。
  xdg.desktopEntries.png-trim = {
    name = "裁剪透明边";
    icon = "image-png";
    exec = "${pkgs.imagemagick}/bin/mogrify -define png:color-type=6 -trim +repage -- %F";
    mimeType = [ "image/png" ];
    noDisplay = true;
    startupNotify = false;
  };
}
