# 动机：PdfCraft 官方只发二进制安装包（tar.gz/deb/rpm/…），无源码构建产物，
#       故取预编译 tar.gz，省去自建 Rust 工具链与整套 crate 的源码编译。
# 约束：两二进制都只直接链接 glibc/libgcc_s，窗口/GPU 库（xkbcommon、wayland、vulkan 等）
#       运行时才 dlopen，NixOS 无 FHS 布局，故用 buildFHSEnv 直接构建：一个 FHS 环境跑 GUI 与
#       headless CLI 两个入口（PDFCRAFT_ENTRY 分流，GUI 侧须 unset 防终端里泄漏该变量）。
#       运行时库沿用 appimageTools.defaultFhsEnvArgs 的集合，它覆盖这些二进制 dlopen 的系统库。
# 取舍：tar.gz 是普通 FHS 树（顶层 bin/、share/），没有 AppRun 的桌面集成；
#       launcher/图标改由 extraInstallCommands 装进 $out/share 走系统路径。
{
  appimageTools,
  buildFHSEnv,
  fetchzip,
  lib,
  makeWrapper,
  writeShellScript,
}:
let
  pname = "pdfcraft";
  version = "0.23.2";

  # fetchzip 默认剥掉唯一的顶层目录 pdfcraft-<version>-linux-x86_64/，解包后即 bin/ 与 share/
  contents = fetchzip {
    url = "https://github.com/storytold/pdfcraft/releases/download/v${version}/pdfcraft-${version}-linux-x86_64.tar.gz";
    hash = "sha256-HkvI1ob8kVdjf2ggghX9jRZQwBYqilI1GbQeJPXXUaY=";
  };
in
buildFHSEnv {
  inherit pname version;
  inherit (appimageTools.defaultFhsEnvArgs) targetPkgs multiPkgs;
  # FHS 入口：按 PDFCRAFT_ENTRY 分流 CLI/GUI，默认 GUI。两分支都 env -u 清掉该变量，
  # 确保最终进程不残留（防父 shell 泄漏劫持 GUI 的防御在下方 wrapper）。
  runScript = writeShellScript "pdfcraft-entry" ''
    if [ "''${PDFCRAFT_ENTRY:-}" = "cli" ]; then
      exec env -u PDFCRAFT_ENTRY ${contents}/bin/pdfcraft-cli "$@"
    fi
    exec env -u PDFCRAFT_ENTRY ${contents}/bin/pdfcraft "$@"
  '';
  executableName = "pdfcraft";
  nativeBuildInputs = [ makeWrapper ];
  extraInstallCommands = ''
    # bwrap launcher 藏成隐藏名，两个入口各包一层：GUI 侧 --unset PDFCRAFT_ENTRY 清掉可能从父
    # shell 泄漏来的值（否则终端里 export 过再跑 pdfcraft 会静默跑成 CLI），CLI 侧 --set 显式设
    # 上；CLI 直连 bwrap、不经过 GUI 的 unset 层，故互不干扰。
    mv $out/bin/pdfcraft $out/bin/.pdfcraft-bwrap
    makeWrapper $out/bin/.pdfcraft-bwrap $out/bin/pdfcraft --unset PDFCRAFT_ENTRY
    makeWrapper $out/bin/.pdfcraft-bwrap $out/bin/pdfcraft-cli --set PDFCRAFT_ENTRY cli

    install -Dm444 ${contents}/share/applications/ai.storyteller.pdfcraft.desktop \
      $out/share/applications/ai.storyteller.pdfcraft.desktop

    cp -r --no-preserve=mode ${contents}/share/icons $out/share
  '';

  meta = {
    description = "Open-source, native PDF workbench: read, comment, fill and sign forms, organize, combine, split, edit, redact, protect and export PDFs";
    homepage = "https://github.com/storytold/pdfcraft";
    changelog = "https://github.com/storytold/pdfcraft/releases/tag/v${version}";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "pdfcraft";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
