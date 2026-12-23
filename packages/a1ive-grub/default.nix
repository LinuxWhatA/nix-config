{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchgit,
  flex,
  bison,
  python3,
  autoconf,
  automake,
  libtool,
  bash,
  gettext,
  ncurses,
  libusb-compat-0_1,
  freetype,
  lvm2,
  unifont,
  pkg-config,
  help2man,
}:

let
  # bootstrap.conf 中固定的 gnulib 版本（GRUB 2.11 时代）
  gnulibRev = "d271f868a8df9bbec29049d01e056481b7a1a263";
  # bootmgfw.efi 是微软专有二进制；换文件时同步本摘要与 postInstall 中的版本注释
  bootmgfwHash = "b947f569ae201e1f2e420f4da4996848bd656c5cc293366791bfa239cbfe1d61";
  gnulib = fetchgit {
    url = "https://github.com/coreutils/gnulib.git";
    rev = gnulibRev;
    hash = "sha256-AON1MEfEbSTZMeDDwawRDUD22/4+jIiWYnk35xg7ZSk=";
  };
in

stdenv.mkDerivation {
  pname = "a1ive-grub";
  version = "2.11";

  # a1ive/grub 上游已归档并停在 GRUB 2.11；redmi 依赖其 ntboot 的 Windows/VHD
  # 引导扩展，nixpkgs grub 2.14 没有对应能力，故暂不能直接切回上游。迁移前需先
  # 确认 ntboot 替代方案，并同步这里固定的 gnulib 版本与 bootstrap.conf。
  src = fetchFromGitHub {
    owner = "a1ive";
    repo = "grub";
    rev = "77322411ddd574b461ca7c2b666c881bae51d8bd";
    hash = "sha256-YH3569EqFna4cY5I+YXct+mcRECFvTVeVbOJUdl5oVA=";
  };

  nativeBuildInputs = [
    bison
    flex
    python3
    pkg-config
    gettext
    autoconf
    automake
    libtool
    help2man
  ];
  buildInputs = [
    ncurses
    libusb-compat-0_1
    freetype
    lvm2
    bash
  ];

  # GRUB 自己管栈布局与地址空间（生成 EFI 映像时做绝对地址假设），默认加固的
  # PIE/stackprotector/fortify 会直接让构建或产物失效
  hardeningDisable = [ "all" ];

  # 上游代码依赖 GNU 扩展；nixpkgs 默认 std 更严，编译期会挂在一批隐式声明上
  NIX_CFLAGS_COMPILE = [ "-std=gnu11" ];

  preConfigure = ''
    patchShebangs .

    grep -Fqx "GNULIB_REVISION=${gnulibRev}" bootstrap.conf || {
      echo "bootstrap.conf 的 GNULIB_REVISION 与 gnulib pin 不一致，需同步更新" >&2
      exit 1
    }

    cp -r ${gnulib} $NIX_BUILD_TOP/gnulib-writable
    chmod -R u+w $NIX_BUILD_TOP/gnulib-writable

    ./bootstrap --no-git --gnulib-srcdir=$NIX_BUILD_TOP/gnulib-writable

    # 与 nixpkgs grub2 一致：GRUB 在 /usr/share/fonts 各子目录（含 X11/misc）搜索
    # unifont.{pcf,pcf.gz,bdf,bdf.gz,ttf,ttf.gz} 作为 FONT_SOURCE 生成 .pf2
    substituteInPlace ./configure --replace-fail /usr/share/fonts ${unifont}/share/fonts
  '';

  configureFlags = [
    "--disable-werror"
    "--with-platform=efi"
    "--target=x86_64"
  ];

  postInstall = ''
    sed -i -e "/grub_target_cppflags=/ s|'.*'|' '|" $out/lib/grub/*/modinfo.sh
    # configure 用 $SHELL（stdenv.shell，bash 而非 bash-interactive）写 modinfo.sh
    # 的 shebang，这里显式换成运行期依赖的 bash；--replace-fail 防止目标漂移时静默失效
    substituteInPlace $out/lib/grub/*/modinfo.sh \
      --replace-fail "#!${stdenv.shell}" "#!${bash}/bin/bash"

    cp -f $src/makepkg/arch/x64/builtin.txt $out/builtin.txt
    # Windows Boot Manager（2,759,624 字节），PE 版本资源为
    # FileVersion 10.0.26100.1041 (WinBuild.160101.0800)、FileDescription Boot Manager、
    # OriginalFilename bootmgr.exe，即 Windows 11 24H2/26100 的 Boot Manager；供
    # ntboot --efi 引导 Windows VHD。它是微软专有二进制，不能沿用 GRUB 的 GPL 许可
    echo "${bootmgfwHash}  ${./bootmgfw.efi}" | sha256sum -c -
    cp -f ${./bootmgfw.efi} $out/bootmgfw.efi

    # 生成 core image
    $out/bin/grub-mkimage -d $out/lib/grub/x86_64-efi -p "/grub" -o $out/grubx64.efi -O x86_64-efi $(cat $out/builtin.txt)
  '';

  meta = {
    description = "Fork of GRUB 2 (a1ive) to add various features, built from source";
    homepage = "https://github.com/a1ive/grub";
    # GRUB 本体是 GPL；随包的 bootmgfw.efi 为微软专有二进制（详见 postInstall）
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    platforms = [ "x86_64-linux" ];
  };
}
