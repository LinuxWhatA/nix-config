# VType Linux：微信输入法 fcitx5 插件。包来自上游 flake，这里补五处：
# - check 要跑 X11 剪贴板图片测试，但 Nix 包的 python 环境没有 python3-gi/GTK3；
# - fcitx5 的 locateAll 不认绝对 Library 路径，改回相对库名（依赖 fcitx5-with-addons
#   设置的 FCITX_ADDON_DIRS；单独 nix profile 安装时需自行把包的 lib/fcitx5 加进去）；
# - 剪贴板服务直接以包内 python 运行、PATH 取用户会话，所以把 xclip 一并放进包 bin
#   （代价是包会对外提供一个通用 xclip 命令）；
# - 图片同步的 GTK 探针要 import Gtk，而 nixpkgs 的 typelib 只在构建期由 setup hook 注入
#   GI_TYPELIB_PATH，会话与 systemd 单元里都没有；守护进程又由 systemd 直接拉起 python、
#   绕过 wetype-python，所以把搜索路径加在包内 python 解释器的 wrapper 上（typelib 内的
#   shlib 是绝对 store 路径，运行时不必再管 LD_LIBRARY_PATH）；
# - 上游固定用 NDK 29，而 nixpkgs 给 aarch64-android 的默认目标 API 是 37，NDK 29 的 sysroot
#   只到 35，nixpkgs 的 NDK 工具链会因缺 sysroot/usr/lib/<triple>/37 而失败；故按 NDK 29 的
#   上限单独导入一份 api 35 的 cross 包集重建 harness（插件与 bionic 载荷不受影响）。
{
  lib,
  pkgs,
  python3,
  gtk3,
  gdk-pixbuf,
  pango,
  gobject-introspection,
  harfbuzz,
  graphene,
  at-spi2-core,
  glib,
  cairo,
  libepoxy,
  xclip,
  vtypeLinux,
}:

let
  upstream = vtypeLinux.packages.x86_64-linux.vtype-linux;

  # 只改 NDK 工具链打包时链入的 sysroot 库目录：harness 自身仍用上游写死的
  # aarch64-linux-android28-clang 编译，与 bionic（Android 9 / API 28）载荷一致。
  androidPkgs = import pkgs.path {
    localSystem = pkgs.stdenv.hostPlatform.system;
    crossSystem = pkgs.lib.systems.examples.aarch64-android // {
      androidSdkVersion = "35";
      androidNdkVersion = "29";
    };
    config.allowUnfree = true;
  };
  harness = pkgs.callPackage "${vtypeLinux.outPath}/nix/harness.nix" {
    androidNdk = androidPkgs.buildPackages.androidndkPkgs_29;
    inherit (upstream) version src;
  };

  # check 与包内 python 共用：GTK3 及其 typelib 依赖（gobject-introspection 提供 cairo 等基础 typelib；
  # pango 的 typelib 在 out 输出，默认输出只是 bin）
  typelibPath = lib.makeSearchPath "lib/girepository-1.0" [
    gtk3.out
    gdk-pixbuf.out
    pango.out
    gobject-introspection
    glib.out
    harfbuzz
    graphene
    at-spi2-core
  ];

  pythonEnv = python3.withPackages (ps: [
    ps.cryptography
    ps.pygobject3
  ]);
  # 守护进程由 systemd 直接拉起 python（单元只转发 WETYPE_WXC/PATH/WETYPE_SNAPPY_LIBRARY）、
  # 绕过 wetype-python，所以 typelib 搜索路径要落在解释器自己的 wrapper 上
  python = pythonEnv.override {
    makeWrapperArgs = [ "--prefix GI_TYPELIB_PATH : ${typelibPath}" ];
  };
in
upstream.overrideAttrs (old: {
  passthru = old.passthru // {
    inherit harness python;
  };
  nativeCheckInputs = old.nativeCheckInputs ++ [
    gtk3
    gdk-pixbuf
    pango
    gobject-introspection
    harfbuzz
    graphene
    at-spi2-core
  ];
  preCheck = (old.preCheck or "") + ''
    export GI_TYPELIB_PATH=${typelibPath}
    export LD_LIBRARY_PATH=${
      lib.makeLibraryPath [
        gtk3.out
        gdk-pixbuf.out
        pango.out
        glib.out
        harfbuzz
        cairo
        graphene
        at-spi2-core
        libepoxy
      ]
    }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
  '';
  postInstall = old.postInstall + ''
    substituteInPlace "$out/share/fcitx5/addon/wetype.conf" \
      --replace-fail "Library=$out/lib/fcitx5/libfcitx5-wetype" "Library=libfcitx5-wetype"

    ln -s ${xclip}/bin/xclip "$out/bin/xclip"
  '';
})
