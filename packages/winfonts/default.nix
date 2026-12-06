{
  lib,
  stdenvNoCC,
  installFonts,
}:

stdenvNoCC.mkDerivation {
  pname = "winfonts";
  version = "1.0";

  # 这里只存 nixpkgs 现成字体包给不了的文件，反复收录同名同字重会让 fontconfig
  # 看到两个 face，粗斜体取哪一个取决于扫描顺序：
  # - Arial、Tahoma(Regular)、Webdings 由 corefonts 提供，故不收录；
  # - tahomabd、segoeuii/segoeuiz、trebucit 反过来正是它们缺的：wd97vwr32.exe 只有
  #   Tahoma Regular；Segoe UI 在 nixpkgs 里根本没有；Trebuchet MS 的正体斜体被
  #   corefonts 的 rename 和 trebucbi 撞名覆盖掉了。这几档取 Windows 里的 5.x/7.x 版，
  #   与 corefonts 的 1.0 混在一族里——和 Tahoma Bold 的情况一样，字面按家族设计一致。
  src = ./fonts;

  nativeBuildInputs = [ installFonts ];

  dontBuild = true;

  meta = {
    description = "Microsoft Windows 11 fonts that nixpkgs does not package (zh-CN text fonts, additional Segoe UI weights and missing italic cuts)";
    homepage = "https://learn.microsoft.com/zh-cn/typography/font-list";
    license = lib.licenses.unfree;
    platforms = lib.platforms.all;
  };
}
