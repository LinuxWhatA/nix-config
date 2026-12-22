# Winc（DEEIX-AI 的 Rust 原生桌面编辑器）：只封 x86_64 的 deb（上游另有 arm64 的 deb/rpm/AppImage，
# 本仓主机都是 x86_64），载荷是两枚 ELF（winc 与终端辅助进程 winc-pty）加 desktop/MIME/文件管理器动作。
#
# 两个二进制只 NEEDED glibc 与 libgcc_s，X11/Wayland/fontconfig 全是运行时 dlopen，
# 故走 autoPatchelfHook + runtimeDependencies 把库路径写进 RUNPATH，不建 FHS：启动路径
# 里没有 bwrap，程序按 current_exe 找同目录的 winc-pty，也不受 FHS 重定位影响。
#
# 外部命令（git、ssh、curl/wget、poppler-utils、xdg-open、gio）由 wrapper 追加到 PATH：
# 从桌面启动时未必继承用户 shell 的完整 PATH，缺了会静默丢功能（Git、远程、更新、PDF 预览、
# 在浏览器打开本地网页——上游先用 gio launch 走 https 默认浏览器的 desktop 条目，没有 gio 才退回
# xdg-open，而 xdg-open 打的是 .html 的默认应用，可能正是 winc 自己）。
# winc 不写 /usr/bin/winc 就按「其他安装方式」只提醒更新，不会尝试自替换，正合 Nix 包。
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  shared-mime-info,
  curl,
  fontconfig,
  git,
  glib,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  libxkbcommon,
  libxrandr,
  openssh,
  poppler-utils,
  wayland,
  wget,
  xdg-utils,
}:
let
  version = "0.3.1030";

  src = fetchurl {
    name = "Winc-${version}-linux-x64.deb";
    url = "https://github.com/DEEIX-AI/Winc/releases/download/v${version}/Winc-${version}-linux-x64.deb";
    hash = "sha256-071xUvAqCVmR6C9MLl006e6ah+T3Leqix1vZLuk+bv0=";
  };
in
stdenv.mkDerivation {
  pname = "winc";
  inherit version src;

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeWrapper
    shared-mime-info
  ];

  buildInputs = [ stdenv.cc.cc.lib ];

  # 上面那些库都不在 NEEDED 里，不显式放进 runtimeDependencies 就不会进 RUNPATH。
  # fontconfig 是多输出包，默认输出 bin 没有 lib/，必须取 lib 输出。
  runtimeDependencies = [
    (lib.getLib fontconfig)
    libx11
    libxcb
    libxcursor
    libxi
    libxkbcommon
    libxrandr
    wayland
  ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile $src | tar -x --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/libexec/winc $out/share
    cp -a usr/bin/winc usr/bin/winc-pty $out/libexec/winc/
    # 整个 usr/share 一起搬：按目录写死清单时，上游新增（如 metainfo）不会让构建失败，功能会静默缺失
    cp -a usr/share/. $out/share/

    # .winc-project 的 MIME 注册不建库就是死项，desktop 与文件管理器动作都指着它
    update-mime-database $out/share/mime

    makeWrapper $out/libexec/winc/winc $out/bin/winc \
      --suffix PATH : ${
        lib.makeBinPath [
          curl
          git
          glib
          openssh
          poppler-utils
          wget
          xdg-utils
        ]
      }

    runHook postInstall
  '';

  meta = with lib; {
    description = "A lighter, faster desktop code editor";
    homepage = "https://winc.si";
    changelog = "https://github.com/DEEIX-AI/Winc/releases/tag/v${version}";
    license = licenses.gpl3Plus;
    mainProgram = "winc";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
