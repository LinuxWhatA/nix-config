# 动机：图片原地按 quality=85 重编码压缩，直接复用 mogrify 原生语义，不维护包装脚本；
#       经 XDG「打开方式」列表直接执行它。
# 取舍：MIME 列出常用图片类型（image/* 通配符在 GAppInfo 注册里不生效）；mogrify 原地覆盖并
#       保持各文件原格式，PNG 的 -quality 只改编码参数不降画质，JPEG 等格式则按 85 有损重压，
#       低质量原图重编码体积可能反而增大。
{ pkgs, ... }:

let
  # 「打开方式」按 MIME 精确匹配并列出 GAppInfo，image/* 通配符不生效。
  imageMimeTypes = [
    "image/gif"
    "image/jpeg"
    "image/png"
  ];
in
{
  home.packages = [ pkgs.imagemagick ];

  # XDG「打开方式」只列按 MimeType 注册的 desktop entry；NoDisplay 避免动作出现在应用启动器。
  xdg.desktopEntries.img-compress = {
    name = "压缩图片";
    icon = "image-x-generic";
    exec = "${pkgs.imagemagick}/bin/mogrify -quality 85 -- %F";
    mimeType = imageMimeTypes;
    noDisplay = true;
    startupNotify = false;
  };
}
