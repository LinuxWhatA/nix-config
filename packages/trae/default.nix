# Trae CN（字节跳动 AI IDE）：官方只发 x86_64 的 deb，包内只有 usr/share/trae-cn
# （没有 usr/bin / opt），启动器、desktop、MIME、补全都得自己接。
#
# 启动器不自己写：上游 bin/trae-cn 是 CLI 代理，用 readlink -f "$0" 自定位 APP 目录
# （store 下可重定位），并在 DISPLAY 存在时补 --ozone-platform=x11——窗口定位与键盘焦点
# 依赖这条；自写脚本直接 exec 裸 Electron 会把这些行为一起丢掉。故 payload 原样搬到
# $out/share/trae，再把上游脚本 symlink 成 bin/trae。
#
# 沙箱不禁用：store 里 chrome-sandbox 只能是 0555，但内核开了 unprivileged userns，
# namespace sandbox 可用（裸二进制不带 --no-sandbox 也能完成主进程初始化）。
#
# dlopen 的库必须走 runtimeDependencies：autoPatchelfHook 只重写 NEEDED，buildInputs 里
# 的库不会进 RUNPATH，托盘/通知/音频/Wayland 这些运行时才 dlopen 的依赖得显式追加。
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  shared-mime-info,
  alsa-lib,
  atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gnutls,
  gtk3,
  libappindicator-gtk3,
  libdrm,
  libgbm,
  libgcrypt,
  libglvnd,
  libnotify,
  libpulseaudio,
  libsecret,
  libsoup_3,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxkbfile,
  libxrandr,
  nss,
  pango,
  systemdLibs,
  wayland,
  webkitgtk_4_1,
}:
let
  version = "2.3.115364";

  # 上游资产名是全大写 TRAE_CN；CDN 大小写敏感，写成 Trae_CN 即 404
  src = fetchurl {
    name = "TRAE_CN-linux-x64.deb";
    url = "https://lf-cdn.trae.com.cn/obj/trae-com-cn/pkg/app/releases/stable/${version}/linux/TRAE_CN-linux-x64.deb";
    hash = "sha256-AeUhN3CaWbfGnbISptamBuA3j0KB7iZC727c3dhXHFk=";
  };
in
stdenv.mkDerivation {
  pname = "trae";
  inherit version src;

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    shared-mime-info
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    alsa-lib
    atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gnutls
    gtk3
    libgbm
    libgcrypt
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxkbfile
    libxrandr
    nss
    pango
    systemdLibs
    # microsoft-authentication 扩展的 libmsalruntime.so 动态链 libwebkit2gtk-4.1 / libsoup-3
    libsoup_3
    webkitgtk_4_1
  ];

  # @aha-kit/ipc、koffi、byted-icube skia 随包带 musl 变体（glibc 上不会被加载），
  # musl 的 libc 在 nixpkgs 里没有对应实现，只能显式忽略
  autoPatchelfIgnoreMissingDeps = [ "libc.musl-x86_64.so.1" ];

  runtimeDependencies = [
    libappindicator-gtk3
    libdrm
    libglvnd
    libnotify
    libpulseaudio
    libsecret
    wayland
  ];

  # deb 里 chrome-sandbox 记的是 4755，dpkg-deb --extract 会试图恢复 setuid 而失败，
  # 故走 fsys-tarfile 并显式让 tar 忽略属主与权限
  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile $src | tar -x --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/share
    cp -a usr/share/trae-cn $out/share/trae
    cp -a usr/share/applications usr/share/pixmaps usr/share/mime usr/share/appdata \
      usr/share/bash-completion $out/share/
    install -Dm644 usr/share/zsh/vendor-completions/_trae-cn \
      $out/share/zsh/site-functions/_trae-cn

    # 补全按对外命令名 trae 再装一份：上游这两份把命令名写死成 trae-cn（bash 的 complete 行、
    # zsh 的 #compdef 行），而本包只暴露 bin/trae。bash-completion 源入补全文件后要求
    # complete -p trae 成立，zsh 只按 #compdef 里列的名字注册，故只改名不改这两行同样不生效。
    cp $out/share/bash-completion/completions/trae-cn $out/share/bash-completion/completions/trae
    substituteInPlace $out/share/bash-completion/completions/trae \
      --replace-fail 'complete -F _trae-cn trae-cn' 'complete -F _trae-cn trae'
    cp $out/share/zsh/site-functions/_trae-cn $out/share/zsh/site-functions/_trae
    substituteInPlace $out/share/zsh/site-functions/_trae \
      --replace-fail '#compdef trae-cn' '#compdef trae'

    # desktop 的 Exec 是 deb 里写死的 /usr/share/trae-cn/bin/trae-cn；只换这段路径，
    # %F/%U 与 [Desktop Action new-empty-window] 的 --new-window 才保得住
    for f in trae-cn.desktop trae-cn-url-handler.desktop; do
      substituteInPlace "$out/share/applications/$f" \
        --replace-fail /usr/share/trae-cn/bin/trae-cn "$out/bin/trae"
    done

    # shared-mime-info 没有 setup hook，MIME 库得自己建，否则 desktop 的
    # MimeType=application/x-trae-cn-workspace 指向未注册类型。
    # desktop 侧的 mimeinfo.cache 不在这里建：desktop-file-utils 的 hook 会在 fixup 前
    # 删掉它，缓存由 NixOS 在系统层统一生成。
    update-mime-database $out/share/mime

    ln -s ../share/trae/bin/trae-cn $out/bin/trae
    patchShebangs $out/share/trae/bin/trae-cn

    runHook postInstall
  '';

  meta = with lib; {
    description = "AI-powered IDE by ByteDance (Trae CN)";
    homepage = "https://www.trae.cn";
    license = licenses.unfree;
    mainProgram = "trae";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
