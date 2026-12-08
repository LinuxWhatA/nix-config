{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  makeWrapper,
  wineWow64Packages,
  dxvk,
  curl,
  python3,
  bash,
  xdg-utils,
  shared-mime-info,
  desktop-file-utils,
  coreutils,
  gnused,
  gnugrep,
  gnumake,
  pkgsCross,
  ...
}:
let
  # 随包附带，新建 prefix 时离线装配，省去运行时再下载。
  monoMsi = fetchurl {
    url = "https://dl.winehq.org/wine/wine-mono/11.3.0/wine-mono-11.3.0-x86.msi";
    hash = "sha256-3y38FmXCURiC58q9Vur9DAo9lOWn6G+Wknf2wYnUGNM=";
  };

  repo = fetchFromGitHub {
    owner = "cl0nazepamm";
    repo = "3dsmax-wine";
    rev = "a6f9583142657ce59d59bb0028e53ec897e8bd6c";
    hash = "sha256-z2YxYkEC+dLS7RqYZQN5EuQjQTaVKrmHe8WnesU4PYo=";
  };

  # 上游在运行时把重编译模块盖到 Gentoo 的 /usr/lib/wine-vanilla-11.0 私有副本上；NixOS 没有这个
  # 可写系统树，改为构建期把同一补丁序列打到 wine 11.0 源码，产物就是私有 wine 树。
  # 补丁按 11.0 源码行号生成，版本漂移会被 patch 模糊匹配掩盖，故锁死版本让升级显式失败。
  patchedWine =
    let
      wine = wineWow64Packages.stable;
    in
    assert lib.assertMsg (
      wine.version == "11.0"
    ) "3dsmax-wine 补丁仅适用于 wine 11.0，当前 ${wine.version}；升级 nixpkgs 后须同步更新 rev";
    wine.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        for p in ${repo}/patches/wine-11.0/*.patch; do
          patch -p1 --batch -i "$p" || exit 1
        done
        # Wine ≤11.8 的 drag_drop_drop 把 OLE 被拒后的 WM_DROPFILES 回退发到顶层窗口
        # 而非 WS_EX_ACCEPTFILES 子窗口，3ds Max 材质编辑器（预览球是 DragDropWindow）
        # 因此永远收不到拖入文件；上游 11.9 修复（e0d2ddb4 / Wine-Bug #59425）。
        # 行号按 11.0 源码生成，patch 模糊匹配容差可掩盖上游补丁引起的漂移。
        patch -p1 --batch -i ${./wine-11.0-dropfiles-target.patch} || exit 1
        # 从 dolphin/thunar 拖 .max 到主窗口，3ds Max 会在 IDropTarget::Drop 里同步弹
        # "打开/合并"菜单；handle_xdnd_drop_event 是跑在 X 事件处理栈里的，current_event
        # 非空时 X11DRV_ProcessEvents 把 mask 清成 0，菜单的嵌套消息循环因此读不到任何
        # 鼠标/键盘事件——菜单画出来点不动、主线程空转，看起来就是"置顶死菜单"。
        # Windows 上 drop 由目标自己的消息循环送达，嵌套模态循环正常，故进应用前摘掉
        # 事件上下文、回来再恢复。上游至今未修（wine master 仍是 mask = 0），本地携带；
        # 上游若给了等价修法（见 wine-devel 2020-12 的 winex11 补丁），这条要删。
        patch -p1 --batch -i ${./wine-11.0-xdnd-drop-modal.patch} || exit 1
        # wine 11.0 的 dlls/magnification 只有 21 个导出、全是空桩（spec 里 20 个 @stub，
        # MagUninitialize 也只是 FIXME+TRUE），而 wine 的未实现桩一被调用就 abort 整个进程。
        # 3ds Max 2026 点材质编辑器漫反射色块弹 Color Selector 就是这条路：core.dll 导入
        # MAGNIFICATION.dll（反汇编里 MagGetFullscreenTransform/MagUninitialize 各一处 call，
        # 配合 CreateDCW(L"DISPLAY") 按放大镜倍率修正取色坐标），实测首崩在 MagInitialize、
        # core.dll 却无它的直接 call 站点，触发方疑似随包 Chromium 的 WebRTC 桌面捕获
        # （webrtc::ScreenCapturerWinMagnifier / EyeDropper 控件）——无论谁调，未实现桩
        # 都会让进程 exit 255 闪退。上游 11.6 才补 MagInitialize（MR10385），本机还额外需要
        # MagGetFullscreenTransform，故一并补。返回 FALSE + ERROR_CALL_NOT_IMPLEMENTED
        # 而非假装成功：调用方据此走"没有放大镜/捕获不可用"的分支，不谎报能力。
        patch -p1 --batch -i ${./wine-11.0-magnification.patch} || exit 1
        # 补完 magnification 之后，Color Selector 同一路径立刻撞上下一个空实现：user32 的
        # CalculatePopupWindowPosition 在 11.0 里是注释掉的 " # @ stub "（连导出都没有），
        # 应用一调就被 wine 绑到未实现桩、abort（实测日志：USER32.dll.CalculatePopupWindowPosition）。
        # 这是 Qt/WPS 等大量用于下拉框、菜单弹出定位的公开 API，wine 至今未实现；补丁取自
        # spark-wine 的 office365 系列（原作者 jiwangyihao，为 WPS 同款缺失所写），只保留
        # menu.c/spec/头文件三处、去掉其 tests 段；另为本地加的 ?: 与 || 优先级加了一对括号
        # （不改语义，纯消除歧义）。上游若自己实现，这条要删。
        patch -p1 --batch -i ${./wine-11.0-calc-popup-position.patch} || exit 1
      '';
    });

  # FIXME: 上游 Wine 11 下 QtWebEngine 面板空白/黑（根因见 docs/wine-3dsmax-qtwebengine.md），
  # dcomp 每帧刷屏；
  # 上游修好后删掉 err-dcomp 恢复完整错误输出；其余错误仍保留以便响亮失败。
  defaultWineDebug = "-all,err+all,err-dcomp";

  # why 见 buildPhase 里那条注释。
  mingwLib = "${pkgsCross.mingw-msvcrt-x86_64.windows.mcfgthreads}/lib";

  runtimeTools = [
    patchedWine
    curl
    python3
    xdg-utils
    shared-mime-info
    desktop-file-utils
    coreutils
    gnused
    gnugrep
  ];
in
stdenvNoCC.mkDerivation {
  pname = "wine-3dsmax";
  version = "0-unstable-2026-10-14";

  src = repo;

  nativeBuildInputs = [
    makeWrapper
    gnumake
    bash
    python3
    pkgsCross.mingw-msvcrt-x86_64.stdenv.cc
  ];

  dontConfigure = true;

  # patchShebangs 修掉 #!/bin/bash 与 #!/usr/bin/env python3；store 只读，日志/下载改落 XDG 目录。
  postPatch = ''
    patchShebangs scripts
    substituteInPlace scripts/env.sh \
      --replace-fail 'export WINEPREFIX="$HOME/.wine-3dsmax"' \
                     'export WINEPREFIX="''${WINEPREFIX:-$HOME/.wine-3dsmax}"' \
      --replace-fail 'export WINEROOT="$HOME/opt/wine-11.0-patched/usr/lib/wine-vanilla-11.0"' \
                     'export WINEROOT="${patchedWine}"' \
      --replace-fail 'export LOGS="$REPO/logs"' \
                     'export LOGS="''${XDG_STATE_HOME:-$HOME/.local/state}/wine-3dsmax/logs"' \
      --replace-fail 'export WINEDEBUG="''${WINEDEBUG:--all,err+all}"' \
                     'export WINEDEBUG="''${WINEDEBUG:-${defaultWineDebug}}"'
    substituteInPlace scripts/install-identity-manager.sh \
      --replace-fail 'D="$REPO/downloads/idmgr-1.12.0.7"' \
                     'D="''${XDG_CACHE_HOME:-$HOME/.cache}/wine-3dsmax/idmgr-1.12.0.7"' \
      --replace-fail '[ -f "$REPO/tools/sigcheck.exe" ] || make -C "$REPO/tools" sigcheck.exe' \
                     '[ -f "$REPO/tools/sigcheck.exe" ] || { echo "缺 $REPO/tools/sigcheck.exe：包不完整" >&2; exit 1; }'
    # 桌面项落在 $HOME，硬编码 $REPO 会在 GC 后悬空；统一走 PATH 上的包装入口
    substituteInPlace scripts/install-launcher.sh \
      --replace-fail 'Exec="$REPO/scripts/run-3dsmax.sh" %f' \
                     'Exec=wine-3dsmax run %f' \
      --replace-fail 'Comment=Autodesk 3ds Max 2027 (patched Wine, $REPO)' \
                     'Comment=Autodesk 3ds Max 2027 (patched Wine)'
    substituteInPlace scripts/install-url-handler.sh \
      --replace-fail 'Exec="$REPO/scripts/adsk-url-handler.sh" %u' \
                     'Exec=wine-3dsmax adsk-url-handler %u'
    # 上游 run-3dsmax.sh 没有 set -e：cd 失败还会接着跑 wine ./3dsmax.exe，报错会变成"找不到
    # ./3dsmax.exe"。补一条 || exit 1，目录不对时当场说清是哪个目录。锚定上游原文（2027）写、
    # 放在下面 2027→2026 全局替换之前：替换后原文就不存在了，也让这条 --replace-fail 只依赖上游、
    # 不依赖 sed 的产物。
    substituteInPlace scripts/run-3dsmax.sh \
      --replace-fail 'cd "$WINEPREFIX/drive_c/Program Files/Autodesk/3ds Max 2027"' \
                     'cd "$WINEPREFIX/drive_c/Program Files/Autodesk/3ds Max 2027" || exit 1'
    # 后台作业（`wine-3dsmax run &`，或按过 Ctrl+Z 再 bg）里任何写 tty 的动作都会吃到内核的
    # SIGTTOU，整个进程组被停成 T 状态——上游脚本开头那句 "logging to …" 就够触发。停下后
    # wineserver -k 收不到它（它不是 wine 进程），SIGTERM 也只挂起不投递，看起来就是"收干了
    # 还留着两行 bash"。忽略 TTIN/TTOU 让后台输出不再触发停止；SIGTSTP 不动，Ctrl+Z 仍可挂起。
    # 这条只兜底"绕过 wine-3dsmax 入口、直接执行本脚本"的情形：经入口起的进程由
    # wine-3dsmax.sh 顶部的 trap 继承 SIG_IGN，走到这里时已无 TTOU 风险。
    substituteInPlace scripts/run-3dsmax.sh \
      --replace-fail 'mkdir -p "$LOGS"' \
                     'trap "" SIGTTOU SIGTTIN; mkdir -p "$LOGS"'
    # 本机装的是 2026，上游把安装目录、MSI 安装目标、桌面项标识、几处 "unpacked 3ds Max 2027
    # media" 的报错文案全写死 2027。路径统一换掉后，"装进去的目录"和"各处去找的目录"是同一个，
    # 不必再在 drive_c 里给 2027 建软链；文案也跟着改，免得报错把人指向错版本。
    # 必须放在上面所有 --replace-fail 之后：那些按上游原文（含 2027）匹配。
    grep -rl '3ds Max 2027\|2027-wine' scripts | xargs -r sed -i \
      -e 's|3ds Max 2027|3ds Max 2026|g' \
      -e 's|-2027-wine|-2026-wine|g'
    # Wine 11 默认 prefix 即 Win10，DXVK 由 setup-runtimes 钉住 2.7.1 版本，所以这行直接删空。
    # 但 wineboot 那行保留，并且钉住 mscoree：正常流程里 setup-runtimes 已建好 prefix、这里短路，
    # 只有"先跑 setup-prefix"的误用才会走到——那时若没这个覆盖就会弹 Wine Mono 安装器并挂住。
    substituteInPlace scripts/setup-prefix.sh \
      --replace-fail 'winetricks -q win10 dxvk' "" \
      --replace-fail '[ -f "$WINEPREFIX/system.reg" ] || wineboot -i' \
                     '[ -f "$WINEPREFIX/system.reg" ] || WINEDLLOVERRIDES="''${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}mscoree=d" wineboot -i'
  '';

  # sigcheck.exe 供安装流程校验 Identity Manager 安装包；预编译可免去运行时 mingw 与写 store。
  # GCC 的 MinGW wrapper 用 specs 注入 -lmcfgthread，但单独调用时找不到导入库，故补一条 -L。
  buildPhase = ''
    runHook preBuild
    make -C tools all \
      CC="x86_64-w64-mingw32-gcc -L${mingwLib}"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/wine-3dsmax $out/bin
    cp -a docs patches scripts tools LICENSE README.md $out/share/wine-3dsmax/
    # 上游给"自建 wine / Gentoo 源码树"准备的脚本在本仓没有调用点（extract-icons.py 与
    # install-max-msi.bat 仍被 install-launcher / install-max-msi 用着，别一起删）。
    # README 与 docs/JOURNAL.md 里对它们的提及是上游文档的原文，按上游保留、不跟着改写。
    rm -f $out/share/wine-3dsmax/scripts/{build-wine,deploy,make-wine-tree}.sh \
          $out/share/wine-3dsmax/scripts/patched-modules.txt

    mkdir -p $out/share/wine-3dsmax/dxvk/{x64,x86}
    cp -L ${dxvk.bin}/x64/*.dll $out/share/wine-3dsmax/dxvk/x64/
    cp -L ${dxvk.bin}/x32/*.dll $out/share/wine-3dsmax/dxvk/x86/
    install -m644 ${monoMsi} $out/share/wine-3dsmax/wine-mono-11.3.0-x86.msi
    install -m755 ${./setup-runtimes.sh} $out/share/wine-3dsmax/scripts/setup-runtimes.sh
    # 语言是逐 prefix 的注册表状态，重装 3ds Max 会丢；固化成子命令，新 prefix 跑一次即可，不必抄 reg add。
    install -m755 ${./set-ui-language.sh} $out/share/wine-3dsmax/scripts/set-ui-language.sh
    # 同上：DPI 也是逐 prefix 的注册表状态（LogPixels），默认 168 对齐桌面 1.75 缩放。
    install -m755 ${./set-dpi.sh} $out/share/wine-3dsmax/scripts/set-dpi.sh
    # 上游 scripts/set-privacy-consent.sh 已随 cp -a 拷贝进来，这里用本地加料版覆盖：在记录隐私
    # 选项之外多关一道欢迎页开关——AppData 下每语言子目录的 3dsMax.ini（UTF-16 LE），设
    # [WelcomeScreen] ShowAtStartupExt=0，避开首次启动扩展屏。编码/换行必须原样回写。
    install -m755 ${./set-privacy-consent.sh} $out/share/wine-3dsmax/scripts/set-privacy-consent.sh
    # 被 source 的库（不执行）：按名字找 3dsmax.exe，cleanup/running 与 set-ui-language 共用。
    install -m644 ${./procscan.sh} $out/share/wine-3dsmax/scripts/procscan.sh
    patchShebangs $out/share/wine-3dsmax/scripts/{setup-runtimes,set-ui-language,set-dpi,set-privacy-consent,setup-webview2}.sh

    install -m755 ${./wine-3dsmax.sh} $out/bin/wine-3dsmax
    patchShebangs $out/bin/wine-3dsmax
    wrapProgram $out/bin/wine-3dsmax \
      --set MAX_REPO "$out/share/wine-3dsmax" \
      --set MAX_ROOT "$out" \
      --prefix PATH : "${lib.makeBinPath runtimeTools}"

    # 补丁 wine 单独可调用；加前缀是为了避开 home.packages 里系统 wine 的同名 bin/wine 冲突，
    # PATH 前置让 wineserver/winepath 等配套工具来自同一次构建。
    # 与 env.sh 同默认 prefix，避免误用系统 ~/.wine 造成版本混用；
    # --set-default 会把值引号化让 $HOME 不展开，故用 --run 在运行时展开且允许外部覆盖。
    for exe in ${patchedWine}/bin/*; do
      name=$(basename "$exe")
      makeWrapper "$exe" "$out/bin/wine-3dsmax-$name" \
        --prefix PATH : "${patchedWine}/bin" \
        --run 'export WINEPREFIX="''${WINEPREFIX:-$HOME/.wine-3dsmax}"' \
        --run 'export WINEDEBUG="''${WINEDEBUG:-${defaultWineDebug}}"'
    done
    runHook postInstall
  '';

  # 需要原生命令名时单独取用：nix shell '.#wine-3dsmax.patchedWine' 里就是 wine/winepath 原名。
  passthru = {
    inherit patchedWine;
  };

  meta = with lib; {
    description = "Autodesk 3ds Max 的补丁版 Wine 11.0 与安装/启动脚本";
    homepage = "https://github.com/cl0nazepamm/3dsmax-wine";
    license = with licenses; [
      mit
      lgpl21Plus
      zlibLibpng
    ];
    mainProgram = "wine-3dsmax";
    platforms = [ "x86_64-linux" ];
  };
}
