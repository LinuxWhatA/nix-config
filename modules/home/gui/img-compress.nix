# 动机：图片原地按 quality=85 重编码压缩，直接复用 mogrify 原生语义，不维护包装脚本。
# 取舍：MIME 用 image/* 让任意图片类型都出现该菜单；mogrify 原地覆盖并保持各文件原格式，
#       PNG 的 -quality 只改编码参数不降画质，JPEG 等格式则按 85 有损重压，
#       低质量原图重编码体积可能反而增大。
{ pkgs, ... }:

{
  home.packages = [ pkgs.imagemagick ];
  
  xdg.dataFile."kio/servicemenus/img-compress.desktop" = {
    # KDE 只直接运行已授权的本地动作；Store 文件不能在点击时再补执行位。
    executable = true;
    text = ''
      [Desktop Entry]
      Type=Service
      MimeType=image/*;
      Actions=imgCompress;
      X-KDE-ServiceTypes=KonqPopupMenu/Plugin
      X-KDE-Priority=TopLevel

      [Desktop Action imgCompress]
      Name=压缩图片
      Icon=image-x-generic
      Exec=mogrify -quality 85 -- %F
    '';
  };
}
