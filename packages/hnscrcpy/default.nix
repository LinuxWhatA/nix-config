# 动机：hnscrcpy 是鸿蒙 NEXT 投屏远控桌面工具（类似 scrcpy 体验），官方只发预编译产物
#       （deb / tar.gz 免安装包），无 NixOS 打包源，故直接取 v* tag 的 linux-x64.tar.gz。
# 约束：产物是 jpackage app-image——bin/hnscrcpy（原生 launcher）+ lib/app（jar）+ lib/runtime
#       （内置 JRE）。launcher 用 /proc/self/exe 相对路径找 lib/app、lib/runtime、lib/libapplauncher.so，
#       故解包后原样保留 bin/ 与 lib/ 的兄弟关系即可，无需重定位。
#       运行时 lib 栈：JavaFX(GTK3) + JRE AWT(X11) + JavaCPP/FFmpeg 原生库，链了 X11/GL/Wayland/
#       PulseAudio/gcc 等一堆系统库（已逐一 ldd 核对），NixOS 无 FHS 布局 → 用 buildFHSEnv 供齐
#       （同 tracedraw/pdfcraft 的 AppImage 处理思路）。
# 取舍：不重编译——源码是 Maven+JavaFX21+JavaCPP(FFmpeg)，用 Nix 重建要拖 Java/Maven/JavaCPP
#       平台原生下载，收益低且易腐化；预编译包即官方"零外部依赖"承诺，直接信任。
# 许可注意：上游自有代码为 Apache-2.0，但内置华为 hosScrcpy jar 与 hdc 二进制版权归华为、
#       不在 Apache-2.0 授权内，仅供个人学习研究、禁止商用（见上游 README「开源许可」）。
{
  appimageTools,
  buildFHSEnv,
  fetchurl,
  lib,
  makeDesktopItem,
  stdenv,
}:
let
  pname = "hnscrcpy";
  version = "1.0.3";

  src = fetchurl {
    url = "https://github.com/taxiao213/hnscrcpy/releases/download/v${version}/hnscrcpy-v${version}-linux-x64.tar.gz";
    hash = "sha256-LOCA7n1lnkATdlHk8eiSZ8S7/jsRnwYPChDg0vWAl1k=";
  };

  # 解包 jpackage app-image：只搬 bin/ 与 lib/（launcher 靠相对路径找其余文件），图标也放 share。
  unpacked = stdenv.mkDerivation {
    pname = "${pname}-unpacked";
    inherit version src;
    # tarball 顶层就是 hnscrcpy/，unpackPhase 默认 cd 进去
    sourceRoot = pname;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r bin lib "$out/"
      install -Dm444 lib/hnscrcpy.png "$out/share/pixmaps/hnscrcpy.png"
      runHook postInstall
    '';
  };

  desktopItem = makeDesktopItem {
    name = "hnscrcpy";
    exec = "hnscrcpy";
    icon = "hnscrcpy";
    desktopName = "hnscrcpy";
    comment = "鸿蒙 NEXT 投屏远控桌面工具（类似 scrcpy 体验）";
    categories = [
      "Utility"
      "RemoteAccess"
    ];
  };
in
buildFHSEnv {
  inherit pname version;
  # AppImage 的 FHS 库集合已覆盖 JavaFX/JRE/FFmpeg 所需的 X11/GTK3/GL/Wayland/音频/字体栈
  inherit (appimageTools.defaultFhsEnvArgs) targetPkgs multiPkgs;
  # 用绝对 store 路径作入口：bwrap 以 --ro-bind /nix/store 挂载，launcher 的 /proc/self/exe
  # 相对解析仍落在同一 store 树内，lib/app 与 lib/runtime 均能找到。
  runScript = "${unpacked}/bin/hnscrcpy";
  executableName = "hnscrcpy";
  extraInstallCommands = ''
    install -Dm444 ${desktopItem}/share/applications/hnscrcpy.desktop \
      "$out/share/applications/hnscrcpy.desktop"
    install -Dm444 ${unpacked}/share/pixmaps/hnscrcpy.png "$out/share/pixmaps/hnscrcpy.png"
  '';

  meta = with lib; {
    description = "鸿蒙 NEXT 投屏远控桌面工具（类似 scrcpy 体验），JavaFX + FFmpeg + 内置 HDC";
    homepage = "https://github.com/taxiao213/hnscrcpy";
    changelog = "https://github.com/taxiao213/hnscrcpy/releases/tag/v${version}";
    license = licenses.apache2;
    mainProgram = "hnscrcpy";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
