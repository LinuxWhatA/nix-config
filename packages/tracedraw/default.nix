# 动机：官方只发预编译二进制（tar.gz/deb/…），无现成 Nix 包与构建产物，故取 tar.gz，
#       省去自建 Rust 工具链与整套依赖的源码编译。
# 约束：两个二进制都只直接链 glibc，窗口/GPU 库（wayland、xkbcommon、vulkan 等）运行时才 dlopen，
#       NixOS 无 FHS 布局 → 用 buildFHSEnv 供齐；FHS 内 fontconfig 可见含 CJK 的系统字体，
#       缩略图中文文字不变豆腐块。
# 取舍：入口分流——TRACEDRAW_ENTRY=cli 走 headless 渲染（缩略图用），否则 GUI；两入口都经 bwrap
#       进同一 FHS。release tar.gz 只含两个二进制，desktop/图标取上游同 tag 的源码资产；
#       desktop/图标/缩略图由 extraInstallCommands 装 $out/share。
{
  appimageTools,
  buildFHSEnv,
  fetchurl,
  lib,
  makeWrapper,
  stdenvNoCC,
  writeShellScript,
  writeText,
}:
let
  pname = "tracedraw";
  version = "0.64.0";

  # 用 fetchurl 而非 fetchzip：GitHub Release API 直接给出压缩包的 asset digest，
  # 更新脚本可只读接口、不必下载 65MB 的 tar.gz 去算解包后的 NAR 哈希；代价是构建时
  # 多一层解包。这里锁定的正是压缩包本身的哈希，与接口 digest 一一对应。
  tarball = fetchurl {
    url = "https://github.com/tracedraw/tracedraw/releases/download/v${version}/tracedraw-${version}-linux-x86_64.tar.gz";
    hash = "sha256-+5v1mcCDy2DwVIyRjfZtlOJCDbHfu4Kqvz4RCz5rx+k=";
  };

  # tar 顶层直接放两个二进制（无外层目录），故不能剥根；fetchurl 只得到压缩包，
  # 这里解包成与原 fetchzip 相同的目录布局，供 FHS runScript 直接 exec 两个二进制。
  contents = stdenvNoCC.mkDerivation {
    pname = "tracedraw-unpacked";
    inherit version;
    src = tarball;

    # tar 顶层直接是文件而没有目录，默认 unpackPhase 要求解出单一顶层目录，故手工解包。
    unpackPhase = ''
      runHook preUnpack
      mkdir source
      tar -xzf "$src" -C source
      runHook postUnpack
    '';
    sourceRoot = "source";
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -a ./. $out/
      runHook postInstall
    '';
  };

  # release tar.gz 不含桌面集成；desktop 与图标取上游源码 tag，避免为桌面集成再下载整套 AppImage。
  desktopFile = fetchurl {
    url = "https://raw.githubusercontent.com/tracedraw/tracedraw/v${version}/packaging/linux/tracedraw.desktop";
    hash = "sha256-St4rc/M1bpWFdspcMPQ91Fi8yGOEKoQGSJ1GCsh+xxY=";
  };

  icon = fetchurl {
    url = "https://raw.githubusercontent.com/tracedraw/tracedraw/v${version}/assets/icon/tracedraw-256.png";
    hash = "sha256-m0PzcetlmxkWcN1T4A/lM+b/E57PGSf0WkZQdUSzCa0=";
  };

  # .cdr 缩略图（freedesktop .thumbnailer，KIO 以 QProcess 起 Exec；%i=输入、%o=输出、%s=尺寸）。
  # .cdr 的真实 MIME 是 application/vnd.corel-draw，application/x-cdr 是上游仍保留的历史别名，
  # 两个都列上 KDE 才稳定匹配到 .cdr；.tdraw 没有已注册 MIME，写进来是死项，故不列。
  thumbnailer = writeText "tracedraw.thumbnailer" ''
    [Thumbnailer Entry]
    TryExec=tracedraw-cli
    Exec=tracedraw-cli thumbnail %i %o %s
    MimeType=application/x-cdr;application/vnd.corel-draw;
  '';
in
buildFHSEnv {
  inherit pname version;
  inherit (appimageTools.defaultFhsEnvArgs) targetPkgs multiPkgs;
  # FHS 入口：TRACEDRAW_ENTRY=cli 走 headless CLI，否则 GUI；两分支都清掉该变量，防终端 export 泄漏。
  runScript = writeShellScript "tracedraw-entry" ''
    if [ "''${TRACEDRAW_ENTRY:-}" = "cli" ]; then
      exec env -u TRACEDRAW_ENTRY ${contents}/tracedraw-cli "$@"
    fi
    exec env -u TRACEDRAW_ENTRY ${contents}/tracedraw "$@"
  '';
  executableName = "tracedraw";
  nativeBuildInputs = [ makeWrapper ];
  extraInstallCommands = ''
    # tar 布局若变化（多了外层目录），解包与安装仍会成功；这里提前失败，避免运行期 exec 不到。
    test -x ${contents}/tracedraw && test -x ${contents}/tracedraw-cli
    # bwrap launcher 藏成隐藏名，两个入口各包一层：GUI 侧 --unset 清掉可能从父 shell 泄漏来的
    # TRACEDRAW_ENTRY，CLI 侧 --set 显式设上；CLI 直连 bwrap、不经过 GUI 的 unset 层，互不干扰。
    mv $out/bin/tracedraw $out/bin/.tracedraw-bwrap
    makeWrapper $out/bin/.tracedraw-bwrap $out/bin/tracedraw --unset TRACEDRAW_ENTRY
    makeWrapper $out/bin/.tracedraw-bwrap $out/bin/tracedraw-cli --set TRACEDRAW_ENTRY cli

    install -Dm444 ${desktopFile} \
      $out/share/applications/tracedraw.desktop
    install -Dm444 ${icon} $out/share/icons/hicolor/256x256/apps/tracedraw.png
    install -Dm444 ${thumbnailer} $out/share/thumbnailers/tracedraw.thumbnailer
  '';

  meta = {
    description = "TraceDraw - open-source vector illustration editor";
    homepage = "https://github.com/tracedraw/tracedraw";
    changelog = "https://github.com/tracedraw/tracedraw/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = "tracedraw";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
