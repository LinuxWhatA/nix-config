# MinIME：微信输入法引擎的 Linux 原生 fcitx5 输入法。
# 上游只发布预编译的发行版包；本包从源码构建全部组件，并按 NixOS 的
# 目录布局安装。上游仓库和软件包不含腾讯的引擎、词库与模型——那些由
# 用户在安装后运行 minime-fetch 从腾讯官方地址下载到自己的数据目录。
#
# - netd/asrd/settings 各自有独立 Cargo.lock，分别用 buildRustPackage 构建；
#   主包只构建 C/C++ 部分（engined、PE loader、fcitx5 插件），再把三个 Rust
#   二进制按上游 Makefile 的布局装进同一个输出。
# - asrd 的依赖 git 仓库 upstream 已从 Enter-tainer/wechat-asr-gpu 迁到
#   naivekun/wechat-asr-gpu，固定 commit 仍在；用 cargoPatches 改 URL 后再
#   生成 vendor，避免构建时访问 404 的旧地址。
# - engined 在运行期 dlopen libvulkan.so.1 与 libopencc（都可缺席，缺席时
#   分别退回 CPU 整句和跳过繁体整句）；用 rpath 让 Nix 包的闭包提供它们，
#   不依赖用户会话的 LD_LIBRARY_PATH。
# - minime-fetch/uninstall 需要 python3、7z、systemctl/busctl，asrd 需要 curl
#   与录音工具，settings 需要 systemctl/busctl，netd 需要 wl-clipboard/qrencode；
#   包装这些命令的 PATH，避免依赖桌面/单元 PATH 的偶然性。
# - settings 运行期 dlopen Vulkan/EGL/Wayland，由 wrapper 的 LD_LIBRARY_PATH 提供。
# - NixOS 模块已在 /etc/systemd/user 声明并启用用户单元；补丁让 minime-fetch
#   跳过已启用单元的 systemctl enable，避免在 ~/.config/systemd/user 留下
#   指向当前 store 路径的链接，否则之后重建的单元会被它遮蔽。
{
  lib,
  stdenv,
  fetchFromGitHub,
  rustPlatform,
  cmake,
  pkg-config,
  makeWrapper,
  jemalloc,
  fcitx5,
  shaderc,
  vulkan-headers,
  vulkan-loader,
  opencc,
  python3,
  p7zip,
  curl,
  systemdMinimal,
  pipewire,
  pulseaudio,
  qrencode,
  fontconfig,
  libxkbcommon,
  wayland,
  wl-clipboard,
  libxcb,
  libGL,
  libx11,
  libxext,
}:
let
  pname = "minime";
  version = "0.2.3";

  src = fetchFromGitHub {
    owner = "viewv";
    repo = "minime";
    tag = "v${version}";
    hash = "sha256-yF8UJQE7J+dx4Kb7GQpAOQlC3Z/2tMtzqcXkOfXfvzc=";
  };

  netd = rustPlatform.buildRustPackage {
    pname = "minime-netd";
    inherit version src;
    cargoRoot = "netd";
    buildAndTestSubdir = "netd";
    cargoLock.lockFile = "${src}/netd/Cargo.lock";
    doCheck = false;
    meta.platforms = [ "x86_64-linux" ];
  };

  asrd = rustPlatform.buildRustPackage {
    pname = "minime-asrd";
    inherit version src;
    cargoRoot = "asrd";
    buildAndTestSubdir = "asrd";
    cargoPatches = [ ./patches/wechat-asr-gpu-mirror.patch ];
    cargoHash = "sha256-YcRGVkMoKjN6c096+ML5js1mHxVgUtmnnbHHzFHuLmU=";
    doCheck = false;
    meta.platforms = [ "x86_64-linux" ];
  };

  settings = rustPlatform.buildRustPackage {
    pname = "minime-settings";
    inherit version src;
    cargoRoot = "settings";
    buildAndTestSubdir = "settings";
    cargoLock.lockFile = "${src}/settings/Cargo.lock";
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [
      fontconfig
      libxkbcommon
      wayland
      libxcb
      libGL
      libx11
      libxext
      vulkan-loader
    ];
    doCheck = false;
    meta.platforms = [ "x86_64-linux" ];
  };
in
stdenv.mkDerivation {
  inherit pname version src;

  patches = [ ./patches/minime-fetch-system-units.patch ];

  strictDeps = true;

  nativeBuildInputs = [
    cmake
    pkg-config
    makeWrapper
    python3
    (lib.getBin shaderc)
  ];
  buildInputs = [
    fcitx5
    jemalloc
    vulkan-headers
    vulkan-loader
    opencc
  ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    make engined addon
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p netd/target/release settings/target/release asrd/target/release
    install -Dm755 ${netd}/bin/minime-netd netd/target/release/minime-netd
    install -Dm755 ${settings}/bin/minime-settings settings/target/release/minime-settings
    install -Dm755 ${asrd}/bin/minime-asrd asrd/target/release/minime-asrd

    # Fcitx5 的 pkg-config libdir 在 Nix 里指向 fcitx5 自己的 store 路径；插件必须
    # 装进本包，才能被 fcitx5-with-addons 通过 addons 列表收集。
    make install \
      PREFIX=$out \
      FCITX5LIBDIR=$out/lib/fcitx5 \
      USERUNITDIR=$out/lib/systemd/user

    # 包内自带的单元文件（NixOS 模块另行生成同内容单元）也改成 store 路径，
    # 避免留下指向 /usr/bin 的死路径
    for f in $out/lib/systemd/user/minime-*.service; do
      substituteInPlace "$f" --replace-fail "ExecStart=/usr/bin/" "ExecStart=$out/bin/"
    done
    runHook postInstall
  '';

  postFixup = ''
    # 运行期 dlopen 的两个可选库：放进 rpath，找不到时程序仍按上游回退
    patchelf --add-rpath "${
      lib.makeLibraryPath [
        opencc
        vulkan-loader
      ]
    }" $out/bin/minime-engined

    # 脚本与 daemon 通过 PATH 找外部命令（详见文件头注释）
    wrapProgram $out/bin/minime-fetch \
      --prefix PATH : ${
        lib.makeBinPath [
          python3
          p7zip
          curl
          systemdMinimal
        ]
      } \
      --prefix PATH : "$out/bin"
    wrapProgram $out/bin/minime-uninstall \
      --prefix PATH : ${
        lib.makeBinPath [
          python3
          p7zip
          curl
          systemdMinimal
        ]
      }
    wrapProgram $out/bin/minime-netd \
      --prefix PATH : ${
        lib.makeBinPath [
          wl-clipboard
          qrencode
          systemdMinimal
        ]
      }
    wrapProgram $out/bin/minime-asrd \
      --prefix PATH : ${
        lib.makeBinPath [
          curl
          pipewire
          pulseaudio
        ]
      }
    wrapProgram $out/bin/minime-settings \
      --prefix PATH : ${lib.makeBinPath [ systemdMinimal ]} \
      --prefix PATH : "$out/bin" \
      --prefix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          vulkan-loader
          libGL
          wayland
          fontconfig
          libx11
          libxext
        ]
      }
  '';

  meta = {
    description = "Native Linux fcitx5 input method running the WeType engine without Wine";
    homepage = "https://github.com/viewv/minime";
    license = lib.licenses.mpl20;
    mainProgram = "minime-fetch";
    platforms = [ "x86_64-linux" ];
  };
}
