# WorkBuddy（腾讯 AI Agent 桌面应用）：官方只发 x86_64 的 deb，载荷整个在 opt/WorkBuddy。
#
# deb 没有 launcher 脚本，只有裸 Electron 二进制；二进制按 $ORIGIN 找同目录的
# resources/ 与 libffmpeg.so，所以 payload 整体搬到 $out/share/workbuddy，再在 bin 下写
# wrapper。deb 的 postinst 把命令装成 /usr/bin/workbuddy，本包对外命令同名。
#
# xdg-utils 是 deb 声明的依赖，Electron 运行时靠 PATH 调 xdg-open，不能只靠构建环境。
# 某些 Electron 宿主（如 DSH 桌面）会导出 ELECTRON_RUN_AS_NODE=1，那会让二进制退化成
# node 并立即退出；桌面应用不需要这个模式，wrapper 里清掉。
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
  # 版本号取官网更新接口的 version 字段；下载文件名还带一段不可从版本号推导的
  # hash 后缀，只能整段记录，更新脚本会一起改写。
  version = "5.11.8.45417984";
  asset = "WorkBuddy-linux-x64-deb-5.11.8.45417984-2cb2a2cb.deb";

  src = fetchurl {
    name = asset;
    url = "https://download.codebuddy.cn/workbuddy/saas/linux-x64-deb/${asset}";
    hash = "sha256-kW0ajgjzOwtjdtb+mdMP4+FbpoCgP36+UCN+6NdXaiI=";
  };
in
stdenv.mkDerivation {
  pname = "workbuddy";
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
    dbus
    expat
    glib
    gtk3
    libdrm
    libgbm
    libglvnd # 内置编辑器 editor_sdk 直接 NEEDED libGL.so.1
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

  # koffi 随包带 musl 变体（glibc 上不会被加载），musl 的 libc 在 nixpkgs 里没有对应实现；
  # 其余 bundled 的 libImSDK / libtcl / libpython 会先按本包输出树里的同名库解析。
  autoPatchelfIgnoreMissingDeps = [ "libc.musl-x86_64.so.1" ];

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
    cp -a opt/WorkBuddy $out/share/workbuddy
    cp -a usr/share/applications usr/share/icons $out/share/

    # desktop 的 Exec 是 deb 里写死的 /opt/WorkBuddy/workbuddy；只换这段路径，%U 与
    # x-scheme-handler/workbuddy 都得原样保住。
    substituteInPlace $out/share/applications/workbuddy.desktop \
      --replace-fail "Exec=/opt/WorkBuddy/workbuddy" "Exec=$out/bin/workbuddy"

    makeWrapper $out/share/workbuddy/workbuddy $out/bin/workbuddy \
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --unset ELECTRON_RUN_AS_NODE

    runHook postInstall
  '';

  meta = with lib; {
    description = "WorkBuddy Desktop - AI Agent Desktop Application";
    homepage = "https://www.workbuddy.cn";
    license = licenses.unfree;
    mainProgram = "workbuddy";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
