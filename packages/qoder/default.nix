# Qoder CN（阿里 AI 编程工作台）：官方只发 x86_64 的 deb，载荷整个在 opt/Qoder-CN。
#
# deb 没有 launcher 脚本，只有裸 Electron 二进制；二进制按 $ORIGIN 找同目录的
# resources/ 与 libffmpeg.so，所以 payload 整体搬到 $out/share/qoder，再在 bin 下写
# wrapper。deb 的 postinst 把命令装成 /usr/bin/qoder-cn，这里只保留 qoder-cn：
# DSH 的 agents-anywhere 连接器会把 PATH 里的 `qoder` 当成 Qoder CLI，用
# `qoder --version` 探测它，结果拉起桌面应用窗口；CLI 的入口名是 qodercli。
#
# xdg-utils 是 deb 声明的依赖，Electron 运行时靠 PATH 调 xdg-open，不能只靠构建环境。
#
# 沙箱不禁用：store 里 chrome-sandbox 只能是 0555，但内核开了 unprivileged userns，
# namespace sandbox 可用。
#
# dlopen 的库必须走 runtimeDependencies：autoPatchelfHook 只重写 NEEDED，buildInputs 里
# 的库不会进 RUNPATH，托盘/通知/音频/Wayland 这些运行时才 dlopen 的依赖得显式追加。
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  atk,
  at-spi2-core,
  cairo,
  cups,
  curl,
  dbus,
  expat,
  glib,
  gtk3,
  libappindicator-gtk3,
  libdrm,
  libgbm,
  libglvnd,
  libnotify,
  libpulseaudio,
  libsecret,
  libuuid,
  libx11,
  libxcb,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  libXScrnSaver,
  libXtst,
  nspr,
  nss,
  pango,
  systemdLibs,
  wayland,
  xdg-utils,
}:
let
  version = "0.6.12";

  src = fetchurl {
    name = "Qoder-CN-linux-amd64.deb";
    url = "https://static.qoder.com.cn/qoder-app/releases/${version}/Qoder-CN-linux-amd64.deb";
    hash = "sha256-ydTOKfyjr18t+UuD7xSbR5JUqGVPp4AQBDNOC22hZo8=";
  };
in
stdenv.mkDerivation {
  pname = "qoder";
  inherit version src;

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeWrapper
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    alsa-lib
    atk
    at-spi2-core
    cairo
    cups
    curl
    dbus
    expat
    glib
    gtk3
    libdrm
    libgbm
    libsecret
    libuuid
    libx11
    libxcb
    libxcomposite
    libxcursor
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    systemdLibs
  ];

  # @napi-rs/canvas 与 sharp 都随包带 musl 变体（glibc 上不会被加载），
  # musl 的 libc 在 nixpkgs 里没有对应实现，只能显式忽略。
  autoPatchelfIgnoreMissingDeps = [
    "libc.musl-x86_64.so.1"
    "libc.so"
  ];

  runtimeDependencies = [
    libappindicator-gtk3
    libdrm
    libglvnd
    libnotify
    libpulseaudio
    libsecret
    libXScrnSaver
    libXtst
    wayland
  ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile $src | tar -x --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/share
    cp -a opt/Qoder-CN $out/share/qoder
    cp -a usr/share/applications usr/share/icons $out/share/

    # desktop 的 Exec 是 deb 里写死的 /opt/Qoder-CN/qoder-cn；只换这段路径，
    # --open-file %U 与 MimeType/x-scheme-handler 都得原样保住。
    substituteInPlace $out/share/applications/qoder-cn.desktop \
      --replace-fail "Exec=/opt/Qoder-CN/qoder-cn" "Exec=$out/bin/qoder-cn"

    # 某些 Electron 宿主（如 DSH 桌面）会把 ELECTRON_RUN_AS_NODE=1 传给子进程，
    # 那会让 qoder-cn 退化成 node 并立即退出；桌面应用不需要这个模式，wrapper 里清掉。
    makeWrapper $out/share/qoder/qoder-cn $out/bin/qoder-cn \
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --unset ELECTRON_RUN_AS_NODE

    runHook postInstall
  '';

  meta = with lib; {
    description = "Qoder CN desktop agent workbench";
    homepage = "https://qoder.cn";
    changelog = "https://changelog.qoder.cn/ide";
    license = licenses.unfree;
    mainProgram = "qoder-cn";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
