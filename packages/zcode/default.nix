# ZCode（智谱 AI 编程桌面应用）：官方只发 x86_64 的 deb，载荷整个在 opt/ZCode。
#
# deb 没有 launcher 脚本，只有裸 Electron 二进制；二进制按 $ORIGIN 找同目录的
# resources/ 与 libffmpeg.so，所以 payload 整体搬到 $out/share/zcode，再在 bin 下写
# wrapper。deb 的 postinst 把命令装成 /usr/bin/zcode，本包对外命令同名。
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
  version = "4.2.1";

  src = fetchurl {
    name = "ZCode-${version}-linux-x64.deb";
    url = "https://cdn-zcode.z.ai/zcode/electron/releases/${version}/linux-x64/ZCode-${version}-linux-x64.deb";
    hash = "sha256-BFmrjTIa/6bfMCsoOZdjfAl6NDoX/43pvdjQCB5fsIc=";
  };
in
stdenv.mkDerivation {
  pname = "zcode";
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
    libglvnd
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
    cp -a opt/ZCode $out/share/zcode
    cp -a usr/share/applications usr/share/icons $out/share/

    # desktop 的 Exec 是 deb 里写死的 /opt/ZCode/zcode；只换这段路径，
    # %U 与 MimeType/x-scheme-handler/zcode 都得原样保住。
    substituteInPlace $out/share/applications/zcode.desktop \
      --replace-fail "Exec=/opt/ZCode/zcode" "Exec=$out/bin/zcode"

    # KDE 会把系统缩放写进 GTK 的 gtk-xft-dpi，Chromium 在 Wayland 下把它再乘一遍
    # （1.75 × 1.75 = 3.06），整页被放大；显式把该因子钉成 1，只保留合成器给的输出缩放。
    # 仅 Wayland 后端需要：X11 下 Xft DPI 是唯一的缩放来源，钉成 1 会让 HiDPI 过小，
    # 所以 Wayland 会话里显式切到 X11（环境变量或命令行）时不注入该参数。
    makeWrapper $out/share/zcode/zcode $out/bin/zcode \
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --unset ELECTRON_RUN_AS_NODE \
      --run '
        platform="''${ELECTRON_OZONE_PLATFORM_HINT:-}"
        ozone_value=
        for arg in "$@"; do
          case "$arg" in
            --ozone-platform=*) platform="''${arg#*=}" ;;
            --ozone-platform-hint=*) platform="''${arg#*=}" ;;
            --ozone-platform | --ozone-platform-hint) ozone_value=1 ;;
            *)
              if [ -n "$ozone_value" ]; then
                platform="$arg"
              fi
              ozone_value=
              ;;
          esac
        done
        if [ -n "''${WAYLAND_DISPLAY:-}" ] && [ "''${platform,,}" != x11 ]; then
          set -- --force-device-scale-factor=1 "$@"
        fi
      '

    runHook postInstall
  '';

  meta = with lib; {
    description = "ZCode Desktop - AI coding agent desktop application";
    homepage = "https://zcode.z.ai";
    license = licenses.unfree;
    mainProgram = "zcode";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
