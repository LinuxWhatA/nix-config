# 动机：uniscrcpy 是三端（Android / iOS / 鸿蒙 NEXT）投屏远控桌面工具，官方只发预编译产物
#       （deb / tar.gz 免安装包），无 NixOS 打包源，故直接取 v* tag 的 linux-x64.tar.gz。
# 约束：产物是 tar.gz 外层（LICENSE/README/THIRD-PARTY-NOTICES 文档）+ 内层 jpackage app-image——
#       bin/uniscrcpy（原生 launcher）+ lib/app（jar）+ lib/runtime（内置 JRE），故 sourceRoot 要下探一层。
#       launcher 用 /proc/self/exe 相对路径找 lib/app、lib/runtime、lib/libapplauncher.so，
#       故解包后原样保留 bin/ 与 lib/ 的兄弟关系即可，无需重定位。
#       运行时要求标准 FHS 根：launcher 的 ELF interpreter 是 /lib64/ld-linux-x86-64.so.2；
#       内置 adb / hdc / go-ios / iphone-control 二进制同样是 glibc 动态链接的预编译产物；
#       JavaFX(GTK3) + JRE AWT(X11) + JavaCPP/FFmpeg 原生库链了 X11/GL/Wayland/PulseAudio 等
#       一堆系统库。NixOS 无 FHS 布局 → 用 buildFHSEnv 供齐（同 tracedraw/pdfcraft 的 FHS
#       处理思路）。设备侧工具链（adb/hdc/go-ios/iphone-control/scrcpy-server）压在内置 jar 里，
#       首次启动时解到 ~/.uniscrcpy/ 再执行，故 store 只读不影响它们。
# 取舍：不重编译——源码是 Maven+JavaFX21+JavaCPP(FFmpeg)，用 Nix 重建要拖 Java/Maven/JavaCPP
#       平台原生下载，收益低且易腐化；预编译包即官方"零外部依赖"承诺，直接信任。
# 许可注意：上游自有代码为 Apache-2.0，但内置华为 hosScrcpy jar 与 hdc 二进制版权归华为、
#       不在 Apache-2.0 授权内，仅供个人学习研究、禁止商用（见上游 README「开源许可」）。
#       该许可要求再分发时保留 LICENSE 与 THIRD-PARTY-NOTICES 原文及署名，故一并装进 share/doc。
{
  appimageTools,
  buildFHSEnv,
  fetchurl,
  lib,
  makeDesktopItem,
  stdenv,
}:
let
  pname = "uniscrcpy";
  version = "1.0.1";

  src = fetchurl {
    url = "https://github.com/taxiao213/uniscrcpy/releases/download/v${version}/uniscrcpy-v${version}-linux-x64.tar.gz";
    hash = "sha256-ADOwiVrVs59WGk2FRJKMYxcFD2yjSYmBqnkcIqKY4ZA=";
  };

  # 解包 jpackage app-image：只搬 bin/ 与 lib/（launcher 靠相对路径找其余文件），图标与许可文档放 share。
  unpacked = stdenv.mkDerivation {
    pname = "${pname}-unpacked";
    inherit version src;
    # tar.gz 顶层 uniscrcpy-v<版本>-linux-x64/ 只放文档，app-image 在其 uniscrcpy/ 子目录里
    sourceRoot = "uniscrcpy-v${version}-linux-x64/uniscrcpy";
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r bin lib "$out/"
      install -Dm444 lib/uniscrcpy.png "$out/share/pixmaps/uniscrcpy.png"
      install -Dm444 ../LICENSE ../THIRD-PARTY-NOTICES.md -t "$out/share/doc/${pname}"
      runHook postInstall
    '';
  };

  desktopItem = makeDesktopItem {
    name = "uniscrcpy";
    exec = "uniscrcpy";
    icon = "uniscrcpy";
    desktopName = "uniscrcpy";
    comment = "安卓 / iOS / 鸿蒙 NEXT 投屏远控桌面工具（类似 scrcpy 体验）";
    categories = [
      "Utility"
      "RemoteAccess"
    ];
  };
in
buildFHSEnv {
  inherit pname version;
  # appimageTools.defaultFhsEnvArgs 的库集合已覆盖 JavaFX/JRE/FFmpeg 所需的
  # X11/GTK3/GL/Wayland/音频/字体栈
  inherit (appimageTools.defaultFhsEnvArgs) targetPkgs multiPkgs;
  # 用绝对 store 路径作入口：bwrap 以 --ro-bind /nix/store 挂载，launcher 的 /proc/self/exe
  # 相对解析仍落在同一 store 树内，lib/app 与 lib/runtime 均能找到。
  runScript = "${unpacked}/bin/uniscrcpy";
  executableName = "uniscrcpy";
  extraInstallCommands = ''
    install -Dm444 ${desktopItem}/share/applications/uniscrcpy.desktop \
      "$out/share/applications/uniscrcpy.desktop"
    install -Dm444 ${unpacked}/share/pixmaps/uniscrcpy.png "$out/share/pixmaps/uniscrcpy.png"
    install -Dm444 ${unpacked}/share/doc/${pname}/* -t "$out/share/doc/${pname}"
  '';

  meta = with lib; {
    description = "安卓 / iOS / 鸿蒙 NEXT 投屏远控桌面工具（类似 scrcpy 体验），JavaFX + FFmpeg + 内置设备工具链";
    homepage = "https://github.com/taxiao213/uniscrcpy";
    changelog = "https://github.com/taxiao213/uniscrcpy/releases/tag/v${version}";
    license = licenses.unfree;
    mainProgram = "uniscrcpy";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
