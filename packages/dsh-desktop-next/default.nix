# 动机：DSH Desktop 官方只发预编译产物（tar.gz/deb/…），无源码构建产物，
#       故取 tar.gz，省去自建 Electron 应用树与依赖。
# 约束：Electron 运行时依赖 FHS 布局与系统库，故用 buildFHSEnv 供齐；运行时库沿用
#       appimageTools.defaultFhsEnvArgs。store 里的 chrome-sandbox 无法 setuid，沿用上游 AppRun
#       的用户命名空间探测，不可用时退回 --no-sandbox。
# 取舍：tar.gz 不含 desktop 与 hicolor 图标，desktop 用 makeDesktopItem 生成，
#       图标取上游同 tag 源码的 512px PNG；二者装进 $out/share 走系统路径。
{
  appimageTools,
  buildFHSEnv,
  fetchurl,
  fetchzip,
  lib,
  makeDesktopItem,
  writeShellScript,
}:
let
  pname = "dsh-desktop-next";
  version = "2.0.29";

  # fetchzip 默认剥掉唯一的顶层目录 DSH-NEXT-<version>-next-linux-x64/，解包后即应用树根
  contents = fetchzip {
    url = "https://github.com/anywhere-labs/dsh-desktop/releases/download/v${version}-next/DSH-NEXT-${version}-next-linux-x64.tar.gz";
    hash = "sha256-o+hkyprcqJRlY2+hiLj4uYlcnSsAPrtsUi/LMktAl9c=";
  };

  icon = fetchurl {
    url = "https://raw.githubusercontent.com/anywhere-labs/dsh-desktop/v${version}-next/dsh-desktop-next/build/icons/512x512.png";
    hash = "sha256-sJdZWdw6304tE/u3quDVRSwZjnEnCtbJC9Dghau5bMw=";
  };

  desktopItem = makeDesktopItem {
    name = pname;
    desktopName = "DSH NEXT";
    comment = "Experimental upstream-inspired DSH Desktop with Profiles, recovery, remote control and Community Market";
    exec = "${pname} %U";
    icon = pname;
    mimeTypes = [ "x-scheme-handler/dsh" ];
    categories = [ "Development" ];
    startupWMClass = pname;
  };
in
buildFHSEnv {
  inherit pname version;
  inherit (appimageTools.defaultFhsEnvArgs) targetPkgs multiPkgs;
  # 与上游 AppRun 相同：用户命名空间可用时不加 --no-sandbox，不可用时才退回。
  runScript = writeShellScript "dsh-desktop-next-entry" ''
    if ! unshare -Ur true 2>/dev/null; then
      set -- --no-sandbox "$@"
    fi
    exec ${contents}/${pname} "$@"
  '';
  executableName = pname;
  extraInstallCommands = ''
    install -Dm444 ${desktopItem}/share/applications/${pname}.desktop \
      $out/share/applications/${pname}.desktop
    install -Dm444 ${icon} $out/share/icons/hicolor/512x512/apps/${pname}.png
  '';

  meta = {
    description = "An open-source desktop client, built on DeepSeek Harness";
    homepage = "https://github.com/anywhere-labs/dsh-desktop";
    changelog = "https://github.com/anywhere-labs/dsh-desktop/releases/tag/v${version}-next";
    license = lib.licenses.mit;
    mainProgram = "dsh-desktop-next";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
