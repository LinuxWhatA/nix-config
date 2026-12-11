{
  pkgs,
  lib,
  ...
}:

let
  inherit (pkgs) dsh-desktop-next;

  exeName = "dsh-desktop-next";

  # dsh-desktop-next 是 appimageTools.wrapType2 产物：宿主封在 resources/app.asar，
  # 且落点是只读 /nix/store。dsh-purge 的注入流程要「搬走 app.asar → 解包成
  # resources/app/ → 建 app.dshpurge-next 打补丁」，全发生在 <installDir>/resources/ 内，
  # 在只读 store 里必然 EROFS。解包树已由包经 passthru.appimageContents 暴露，直接取回，
  # 不再本地 re-extract，杜绝两处 extract 参数漂移。
  extracted = dsh-desktop-next.appimageContents;

  # 镜像放 state（不污染 ~/.dsh，避免和 dsh-purge 插件自身数据混在一起）。
  # 镜像必须运行时可写，故不能做成只读 store derivation。
  # 量级代价（2.0.25 实测）：extracted 树 1.39G，镜像 = 整树 cp 1.39G + asar 解包出
  # resources/app（app.asar 单独 358M，解出 0.78G），合计约 2.2G。store 换 hash 时会
  # rm -rf + 全量重拷 + 解包，首次启动有明显延迟，state 分区需预留约 2.5G。
  mirrorRoot = "$HOME/.local/state/dsh-desktop-mirror";
  mirrorExe = "${mirrorRoot}/${exeName}";

  # 重建镜像放在 bwrap 之外：避免把 asar/node 拉进 FHS 依赖，失败也能在启动前响亮退出。
  # store 换 hash 才重做；cp 后、asar extract 后各补一次 chmod u+w（归档头多为 555 只读）。
  dshMirrorSetup = pkgs.writeShellScriptBin "dsh-mirror-setup" ''
    set -euo pipefail
    # flock 串行化：连点桌面图标会起多个进程，后到者会在前者复制途中再次 rm -rf，
    # 把镜像切半残缺。锁文件放镜像目录之外，否则随 rm -rf 一起被删、锁形同虚设。
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.local/state"
    LOCK="$HOME/.local/state/dsh-desktop-mirror.lock"
    exec 9>"$LOCK"
    ${pkgs.util-linux}/bin/flock 9
    SRC=${lib.escapeShellArg (lib.getBin extracted)}
    MARK="${mirrorRoot}/.store-path"
    # 标记文件不存在是首次运行的正常情形，故吞掉 cat 的非零退出；cat 写 store 绝对路径，
    # 免得调用者 PATH 缺 coreutils 时静默得到空 CUR、退化成每次启动都整树重拷。
    CUR=$(${pkgs.coreutils}/bin/cat "$MARK" 2>/dev/null || true)
    if [ "$CUR" != "$SRC" ] || [ ! -x "${mirrorExe}" ]; then
      # 重建是整树 rm -rf，而镜像同时是运行中实例的工作目录（AppRun、DSH_APP/DSH_EXE 都指向它，
      # Electron 还会惰性读 resources/ 下的散文件）。flock 只串行化 setup 自身，保护不了已启动的
      # 实例，所以先确认没有进程的 exe 落在镜像里；否则宁可响亮失败，也不删运行中实例脚下的文件。
      # /proc/<pid>/exe 是内核解析过的绝对路径，$HOME 含符号链接时直接比对会漏，故先规范化。
      mirrorReal=$(${pkgs.coreutils}/bin/readlink -f "${mirrorRoot}")
      inUse=$(
        ${pkgs.coreutils}/bin/readlink /proc/[0-9]*/exe 2>/dev/null \
          | ${pkgs.gnugrep}/bin/grep -Fc -- "$mirrorReal/" || true
      )
      if [ "$inUse" -gt 0 ]; then
        echo "dsh-mirror-setup: 镜像下仍有 $inUse 个进程在运行（exe 落在 $mirrorReal），先退出 DSH 再重建" >&2
        exit 1
      fi
      ${pkgs.coreutils}/bin/rm -rf "${mirrorRoot}"
      ${pkgs.coreutils}/bin/mkdir -p "${mirrorRoot}"
      ${pkgs.coreutils}/bin/cp -a --reflink=auto "$SRC"/. "${mirrorRoot}/"
      ${pkgs.coreutils}/bin/chmod -R u+w "${mirrorRoot}"
      # 解包 asar 成 resources/app：purge 的 isAiBase/trustedInstallDir 认解包目录，
      # 且只有解包后宿主文件才是可打补丁的散文件。
      ${pkgs.asar}/bin/asar extract "${mirrorRoot}/resources/app.asar" "${mirrorRoot}/resources/app"
      ${pkgs.coreutils}/bin/chmod -R u+w "${mirrorRoot}"
      printf '%s' "$SRC" > "$MARK"
    fi
  '';

  # FHS 入口脚本：复刻 wrapType2 走 appimage-exec.sh wrap() 的语义——先 export
  # APPIMAGE_SILENT_INSTALL 再 exec 镜像 AppRun。直接让 runScript 指 AppRun 会漏掉该变量
  # （wrap() 里有、AppRun 自身没有），将来上游 AppRun 若加安装分支会静默重装。独立脚本
  # 而非内联字符串，也让 exec 目标是带引号的 store 路径，顺带消除裸 $HOME 分词隐患。
  dshAppRun = pkgs.writeShellScriptBin "dsh-desktop-next-apprun" ''
    export APPIMAGE_SILENT_INSTALL=1
    exec "${mirrorRoot}/AppRun" "$@"
  '';

  # FHS 环境：AppImage 没自带 libglib 等系统库，原包靠 wrapType2 内部的 buildFHSEnv 提供。
  # 这里复用同一套 appimageTools.defaultFhsEnvArgs（glib/gtk3/nss... 与原包完全一致）。
  # 入口必须经镜像内的 AppRun：它把 AppDir/usr/lib（appindicator/notify/Xss/gconf 等
  # defaultFhsEnvArgs 未覆盖的库）注入 LD_LIBRARY_PATH，并保留上游沙箱探测
  # （unshare -Ur 失败时补 --no-sandbox）。指向 store 内的 AppRun 会让 APPDIR 指回只读树，补丁失效。
  dshMirrorFhs = pkgs.buildFHSEnv {
    name = "${exeName}-mirror-fhs";
    targetPkgs = pkgs: pkgs.appimageTools.defaultFhsEnvArgs.targetPkgs pkgs;
    multiPkgs = pkgs: pkgs.appimageTools.defaultFhsEnvArgs.multiPkgs pkgs;
    runScript = "${dshAppRun}/bin/dsh-desktop-next-apprun";
  };

  # 启动器：先确保镜像存在且可写（外层，可写 $HOME），再经 FHS 跑镜像，并把
  # DSH_APP/DSH_EXE 指向镜像（desktop.js findDesktopAppExecutable 首选这两个变量）。
  dshPurgeable = pkgs.writeShellScriptBin "dsh-purgeable" ''
    set -euo pipefail
    ${dshMirrorSetup}/bin/dsh-mirror-setup
    export DSH_APP="${mirrorExe}"
    export DSH_EXE="${mirrorExe}"
    exec ${dshMirrorFhs}/bin/${exeName}-mirror-fhs "$@"
  '';
  # 市场装/升级插件跑的是 DSH 内置 pnpm，profile 的 package.json 与 pnpm-lock.yaml 是运行时
  # 状态，Nix 声明不了；但其中唯一会烂掉的一处——purge 早期安装写的浮动
  # releases/latest/download spec——可以收敛到 Nix 固定的那个 tarball（file: 引用）。
  # 幂等、可重跑；刻意不在激活期或启动器里自动执行，那是跟运行时抢写状态。
  dshProfileSync = pkgs.writeShellScriptBin "dsh-profile-sync" ''
    set -euo pipefail
    ${dshMirrorSetup}/bin/dsh-mirror-setup
    profile="''${DSH_PROFILE_DIR:-$HOME/.dsh/profiles/desktop}"
    spec="file:${pkgs.dsh-purge-community}"
    manifest="$profile/package.json"

    if [ ! -f "$manifest" ]; then
      echo "dsh-profile-sync: 找不到 $manifest" >&2
      exit 2
    fi

    # profile 写锁文件里记的是持锁 pid；还活着说明市场/CLI 正在装东西，让路而不是抢写
    if [ -f "$profile/package.json.lock" ]; then
      holder=$(${pkgs.coreutils}/bin/cat "$profile/package.json.lock")
      if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        echo "dsh-profile-sync: 插件操作（pid $holder）正在写 profile，先退出 DSH 再跑" >&2
        exit 1
      fi
      ${pkgs.coreutils}/bin/rm -f "$profile/package.json.lock"
    fi

    # 改动前先留一份 manifest 与 lock：pnpm 可能重建 node_modules，一旦中途失败（离线、
    # 镜像不可达、store 被清）profile 就停在半残状态，没有备份只能手推。
    # 落 $HOME/.dsh 而非 /tmp——本仓 persist.nix 开了 boot.tmp.cleanOnBoot，/tmp 重启即清空。
    backupRoot="$HOME/.dsh/sync-backups/$(${pkgs.coreutils}/bin/basename "$profile")-$(${pkgs.coreutils}/bin/date -u +%Y%m%dT%H%M%SZ)"
    ${pkgs.coreutils}/bin/mkdir -p "$backupRoot"
    ${pkgs.coreutils}/bin/cp --reflink=auto "$manifest" "$backupRoot/package.json"
    if [ -f "$profile/pnpm-lock.yaml" ]; then
      ${pkgs.coreutils}/bin/cp --reflink=auto "$profile/pnpm-lock.yaml" "$backupRoot/pnpm-lock.yaml"
    fi
    # 含本次共留 5 份（本次 + 4 份历史），避免每次重跑都堆一份。
    # 全程 NUL 分隔：备份目录名带 profile 名，ls | xargs 会按空白把它拆成两段，后一段变成
    # 相对路径交给 rm -rf；也不用 || true 掩盖管道里的真实失败。
    ${pkgs.findutils}/bin/find "$HOME/.dsh/sync-backups" -mindepth 1 -maxdepth 1 -type d \
      -printf '%T@\t%p\0' \
      | ${pkgs.coreutils}/bin/sort -zrn \
      | ${pkgs.coreutils}/bin/tail -z -n +6 \
      | ${pkgs.coreutils}/bin/cut -z -f2- \
      | ${pkgs.findutils}/bin/xargs -0 -r ${pkgs.coreutils}/bin/rm -rf

    current=$(${pkgs.jq}/bin/jq -r '.dependencies["dsh-purge-community"] // ""' "$manifest")
    if [ "$current" != "$spec" ]; then
      tmp=$(${pkgs.coreutils}/bin/mktemp "$profile/.package.json.XXXXXX")
      # jq 失败（manifest 非法 JSON）时别把临时文件留在 profile 里
      trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
      ${pkgs.jq}/bin/jq --arg spec "$spec" \
        '.dependencies["dsh-purge-community"] = $spec' "$manifest" > "$tmp"
      # mktemp 建的是 0600，mv 整文件替换会把 manifest 的原权限/属主一并换掉
      ${pkgs.coreutils}/bin/chmod --reference="$manifest" "$tmp"
      ${pkgs.coreutils}/bin/chown --reference="$manifest" "$tmp"
      ${pkgs.coreutils}/bin/mv "$tmp" "$manifest"
      trap - EXIT
      echo "dsh-profile-sync: dsh-purge-community: $current -> $spec"
    fi

    # pnpm 以 package.json 为权威重建 lock：manifest 已指向固定 file:，残留的旧 spec 块
    # （首次迁移是 https，后续升级是 file: 旧路径）由 install --no-frozen-lockfile 自行删除。
    # 源码级实验已确认：https→file 与 file→file 都自清理，且不会重新下载已废弃的 URL——包括
    # integrity 已失效的浮动 latest 块——所以这里不手写 awk/sed 修锁，交给工具本身更不易错。
    # 用镜像里那份 pnpm（与市场同为 11.28.5），生成的 lock 才一致；但驱动必须是 nixpkgs 的
    # node：镜像的 dsh-desktop-next 和它自带的 node 都从 /lib 找 libglib / libstdc++，只有 FHS
    # 里才有，普通 shell 直接跑会 "libglib-2.0.so.0: cannot open shared object file"；
    # nixpkgs 的 node 自带 rpath，任何 shell 都能跑。
    node=${pkgs.nodejs}/bin/node
    pnpm="${mirrorRoot}/resources/app.asar.unpacked/node_modules/pnpm/bin/pnpm.mjs"
    if [ ! -f "$pnpm" ]; then
      echo "dsh-profile-sync: 镜像里没有 pnpm（$pnpm）；先跑一次 dsh-mirror-setup" >&2
      exit 2
    fi
    cd "$profile"
    # 换成 file: 后 node_modules 可能需重建，pnpm 默认要 TTY 确认，非交互会
    # ERR_PNPM_ABORTED_REMOVE_MODULES_DIR_NO_TTY，故显式关掉（一次性代价，之后命中 lock 秒级）。
    "$node" "$pnpm" --config.minimumReleaseAge=0 --config.confirmModulesPurge=false \
      install --no-frozen-lockfile

    # install 之后复核 manifest：pnpm 只按 package.json 解析、正常不会改写它，所以 spec 变了
    # 就说明有别的写入者（市场并发操作、插件自更新）动过手。此时版本断言照样会通过，问题会
    # 被推迟到下一次插件升级才炸，因此在收尾处按"宁要响亮失败"直接判死。
    after=$(${pkgs.jq}/bin/jq -r '.dependencies["dsh-purge-community"] // ""' "$manifest")
    if [ "$after" != "$spec" ]; then
      echo "dsh-profile-sync: install 后 manifest 的 dsh-purge-community 不是固定 spec：'$after'（应为 '$spec'）" >&2
      exit 1
    fi

    # 收尾断言：装出来的版本必须就是钉住的那个 tarball 的版本，否则宁可响亮失败。
    # 解压交给显式指定的 gzip（不能同时写 -z，会被判成冲突的压缩选项）：tar 默认外调 PATH 里的
    # gzip，调用者 PATH 缺它时这里直接失败。
    want=$(${pkgs.gnutar}/bin/tar --use-compress-program=${pkgs.gzip}/bin/gzip -xOf \
      "${pkgs.dsh-purge-community}" package/package.json \
      | ${pkgs.jq}/bin/jq -r .version)
    got=$(${pkgs.jq}/bin/jq -r '.version // "missing"' \
      "$profile/node_modules/dsh-purge-community/package.json" 2>/dev/null || echo missing)
    if [ "$want" != "$got" ]; then
      echo "dsh-profile-sync: 收敛失败：tarball 是 $want，node_modules 里是 $got" >&2
      exit 1
    fi
    echo "dsh-profile-sync: dsh-purge-community@$want 已就位（改前备份：$backupRoot）"
  '';

  # 只读断言：profile 里还有浮动 spec 就非零退出。故意不进 flake checks——checks 在 sandbox
  # 里构建，读不到 $HOME 下的运行时状态；这条约束只能是脚本层，可手工或 CI 调用。
  dshProfileCheck = pkgs.writeShellScriptBin "dsh-profile-check" ''
    set -euo pipefail
    profile="''${DSH_PROFILE_DIR:-$HOME/.dsh/profiles/desktop}"
    manifest="$profile/package.json"
    lock="$profile/pnpm-lock.yaml"

    # 路径写错时不能用"未发现浮动 spec"收场：那正是"宁要响亮失败"要避免的静默兜底
    if [ ! -f "$manifest" ]; then
      echo "dsh-profile-check: 找不到 $manifest（DSH_PROFILE_DIR 指错了？）" >&2
      exit 2
    fi
    # lock 同样单独校验：它读不到时 grep 以退出码 2 报错，混进 || true 就会被当成"无匹配"
    if [ ! -r "$lock" ]; then
      echo "dsh-profile-check: 找不到或读不了 $lock（DSH_PROFILE_DIR 指错了？）" >&2
      exit 2
    fi

    # grep 退出码 1 是"无匹配"（干净），其余非零都是读取失败，不能当干净放行
    rc=0
    hits=$(${pkgs.gnugrep}/bin/grep -nE 'releases/latest|/latest/download/' "$manifest" "$lock") || rc=$?
    if [ "$rc" -gt 1 ]; then
      echo "dsh-profile-check: 扫描 $manifest / $lock 失败（grep 退出码 $rc）" >&2
      exit "$rc"
    fi
    if [ -n "$hits" ]; then
      echo "dsh-profile-check: profile 里仍有浮动依赖 spec，插件升级会因 integrity 对不上而失败：" >&2
      echo "$hits" >&2
      echo "修法：退出 DSH 后运行 dsh-profile-sync" >&2
      exit 1
    fi
    echo "dsh-profile-check: 未发现浮动 spec"
  '';
in
{
  home.packages = [
    dshPurgeable
    dshProfileSync
    dshProfileCheck
    # asar 不进 packages：不需要在 PATH 暴露 asar 命令，dshMirrorSetup 已用 ${pkgs.asar}
    # 绝对路径引用。nodejs 现在也进了 home 闭包——但那是 dsh-profile-sync 跑 pnpm 的必然代价
    # （${pkgs.nodejs}），不是 asar 拉进来的；偶尔手动解包用 nix shell nixpkgs#asar。
  ];

  # 一个 xdg attrset 收拢全部条目：statix 的 repeated_keys 会抓"同一个键分多处赋值"，
  # 三次分散书写时它会报警（nix flake check 不卡，但本仓既然开了 statix 就没理由留着）。
  xdg = {
    # 覆盖原桌面入口：应用菜单/launcher 启动的是可写镜像，而非只读 store。
    # 原包 .desktop 的 Exec 指向 store 解包树，purge 无法注入，故用同名入口顶掉。
    # HM 经 lib.hiPrio 装这份 .desktop，优先级高于包自带入口，同名覆盖生效。
    desktopEntries.dsh-desktop-next = {
      name = "DSH NEXT";
      exec = "${dshPurgeable}/bin/dsh-purgeable %U";
      terminal = false;
      type = "Application";
      icon = exeName;
      # 2.0.25 起上游 .desktop 声明 x-scheme-handler/dsh（asar 内同步新增
      # setAsDefaultProtocolClient）；本入口同名覆盖了唯一那份，不补这行 dsh:// 深链无人接。
      # HM 选项名是 mimeType（单数），内部映射到 makeDesktopItem 的 mimeTypes。
      mimeType = [ "x-scheme-handler/dsh" ];
      categories = [ "Development" ];
      comment = "DSH Desktop (可写镜像，支持 dsh-purge 注入)";
      # HM desktopEntries 无 startupWMClass 选项；StartupWMClass 属自定义键，经 settings 透传
      settings = {
        StartupWMClass = exeName;
      };
    };

    # 图标原本靠 dsh-desktop-next 包的 extraInstallCommands 安装；包已从 packages.nix 移除，
    # 这里从 extracted 树自带 hicolor 图标，保证 Icon=dsh-desktop-next 可解析。
    dataFile."icons/hicolor" = {
      source = "${lib.getBin extracted}/usr/share/icons/hicolor";
      recursive = true;
    };

    # 市场装/升级插件跑的是 DSH 内置 pnpm（11.28.5），读的就是这份用户级配置。
    # 内置 pnpm 在 ~/.config/pnpm 下只读 config.yaml 与 auth.ini，不读 legacy rc，
    # 所以只声明这一份权威配置；fetchRetries / fetchTimeout 收敛到 2 次 / 60s，
    # 免得一次失败的安装被默认的多次重试 × 长超时拖到十几分钟；registry 换国内镜像。
    # 刻意不写 storeDir：pnpm 回落到默认的 ~/.local/share/pnpm/store，落在持久分区。
    # 前提是 profile 与 $HOME 同一文件系统——pnpm 只在能硬链接进 home store 时才用它，
    # 跨挂载点会改用 <profile 挂载点>/.pnpm-store（profile 在 /tmp 时即 /tmp/.pnpm-store，
    # 会被 cleanOnBoot 清掉，等于复现这处故障）。
    configFile = {
      "pnpm/config.yaml" = {
        force = true;
        text = ''
          fetchRetries: 2
          fetchTimeout: 60000
          packageImportMethod: clone-or-copy
          registry: https://registry.npmmirror.com/
        '';
      };
    };
  };
}
