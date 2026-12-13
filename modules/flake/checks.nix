# 承诺闸门：`nix flake check` 除了"配置能求值"，还断言各主机确实交付了刻意保留的东西：
# 无登录墙的会话链（免密入口一律落到 me）、图形栈三大件与 Secret 门户、Home-manager
# 用户环境接线、持久化与数据盘的启动安全、sshd hardening。
#
# 每条断言都写成"条件式不变量"：前提成立才校验（有图形会话才查图形栈、有 ntfs 挂载才查挂载
# 选项、sshd 开了才查 hardening）。这样规则与具体机器无关——wsl/test 这类没有桌面栈的主机
# 不会被误报，新增主机也自动纳入，不必再来这里登记。判据只读配置、不做构建；新增承诺时照抄一行。
#
# 收录标准（奥卡姆剃刀）：只留"静默或延迟发生"的缺口。模块系统求值自会红的事（如 sudo 与
# sudo-rs 同开必撞 security.wrappers.sudo）、默认值本就如此的事（nix.channel.enable 默认
# 关）、命名卫生（主机名与配置名一致）都不占位——它们要么到不了红，要么红了也不是交付缺口。
#
# 结构约定：一条 check = 一个名字 + 一串缺口，统一走 mkCheck。缺口一次列全、drv 名固定，
# 故 `nix build .#checks.<system>.<名字>` 任何时候都能解析，失败细节看构建日志。写错会由
# Nix 自己报的事不占位（如解析器失准必然让对应断言变红），只留静默与延迟发生的缺口。
{
  config,
  lib,
  self,
  withSystem,
  ...
}:
let
  hosts = config.flake.nixosConfigurations;
  me = config.me.username;
  # 只借 pkgs 造 check 产物，与某一台具体主机无关：naix 改名或删除不该让门禁先炸。
  pkgs = withSystem "x86_64-linux" ({ pkgs, ... }: pkgs);

  # 一条 check = 名字 + 缺口表：全绿产出一个 ok 文件，否则把全部缺口写进日志并 exit 1。
  # 失败仍是"红了的 check"（有名字、有日志），而不是把整棵 flake 求值打挂。
  mkCheck =
    name: gaps:
    pkgs.runCommand "${name}.check" { } (
      if gaps == [ ] then
        "echo '${name}: 全部通过' > $out"
      else
        ''
          printf '%s 缺口 %s 项：\n' '${name}' ${toString (builtins.length gaps)} >&2
          printf '  - %s\n' ${lib.escapeShellArgs gaps} >&2
          exit 1
        ''
    );

  invariants =
    name: cfg:
    let
      c = cfg.config;
      hasOpt = f: o: lib.elem o (f.options or [ ]);
      ntfs = lib.filter (f: f.fsType == "ntfs") (lib.attrValues (c.fileSystems or { }));

      greetdOn = c.services.greetd.enable or false;
      autologinUser = c.services.getty.autologinUser or null;
      # sddm/cosmic-greeter 等通用 DM 的自动登录同属无密码入口（naix/redmi 的现役路径）
      dmAutoLoginUser = c.services.displayManager.autoLogin.user or null;
      sshdOn = c.services.openssh.enable or false;

      # 未赋值的 option 一访问就抛错，`or` 兜不住（会被下层 safe 折成假缺口），故统一走 tryEval
      read =
        fallback: f:
        let
          r = builtins.tryEval f;
        in
        if r.success then r.value else fallback;

      # 有图形会话只看会话注册表：合成器登记在 displayManager 下，greetd 直拉与 target 只是下游表现
      graphical = (read [ ] c.services.displayManager.sessionPackages) != [ ];
      # portal 的 config 默认 {}：取深层键缺了就报缺口，而不是求值报错
      # Secret 只两条来路：xdg.portal.config 显式指派，或桌面自带的 portal 配置包
      # （*-portals.conf，由上游桌面接管，如 Plasma 的 kde-portals.conf）。包内文件纯 eval
      # 读不到——读它要么触发构建、要么碰本机 store 碰运气，包也无元数据声明，故只校验来路
      # 存在、不逐包验证内容；手写 config 还会整文件遮蔽配置包，得不偿失
      portalSecret =
        lib.any (g: (g."org.freedesktop.impl.portal.Secret" or [ ]) != [ ]) (
          lib.attrValues (read { } c.xdg.portal.config)
        )
        || (read [ ] c.xdg.portal.configPackages) != [ ];
    in
    [
      {
        # Home-manager 由 autowire 注入，但用户模块须逐主机经 home-manager.users.<me>.imports
        # 接线，而该选项无法给默认值：漏写的主机会静默地没有任何用户环境
        n = "${name}: Home-manager 用户环境已接线";
        ok = c.home-manager.users.${me}.programs.zsh.enable or false;
      }
      {
        n = "${name}: 免密入口一律落到 me（全链不留登录墙）";
        ok =
          (!greetdOn || c.services.greetd.settings.default_session.user == me)
          && (autologinUser == null || autologinUser == me)
          && (dmAutoLoginUser == null || dmAutoLoginUser == me);
      }
      {
        # base/openssh 的 hardening 是统一交付：被整段删掉时无任何报错，sshd 只会静默回退到
        # 上游默认（PermitRootLogin=prohibit-password、密码登录敞开），故留此断言
        n = "${name}: sshd 若开则拒 root 与密码登录（含 keyboard-interactive）";
        ok =
          !sshdOn
          || (
            c.services.openssh.settings.PermitRootLogin == "no"
            && c.services.openssh.settings.PasswordAuthentication == false
            && c.services.openssh.settings.KbdInteractiveAuthentication == false
          );
      }
      {
        # 测试箱只声明 tmpfs 根、不挂持久化根，无从谈 neededForBoot：把"声明了 /persist"也算进
        # 前提，这条才对没有持久化根的主机成立
        n = "${name}: 根是 tmpfs 时 /persist 必须 neededForBoot";
        ok =
          (c.fileSystems."/".fsType or "") != "tmpfs"
          || (c.fileSystems."/persist" or null) == null
          || (read false c.fileSystems."/persist".neededForBoot);
      }
      {
        # 内核不认 ntfs 的 force 选项；数据盘起不来不该拖住整机，故 nofail 是硬要求
        n = "${name}: ntfs 挂载走内核驱动且 nofail 不带 force";
        ok =
          ntfs == [ ]
          || (
            (c.boot.supportedFilesystems.ntfs or false)
            && lib.all (f: hasOpt f "nofail" && !(hasOpt f "force")) ntfs
          );
      }
      {
        n = "${name}: 图形会话的必备栈齐全（PipeWire/蓝牙/keyring/Secret 门户）";
        ok =
          !graphical
          || (
            (c.services.pipewire.enable or false)
            && (c.hardware.bluetooth.enable or false)
            && (c.services.gnome.gnome-keyring.enable or false)
            && portalSecret
          );
      }
    ];

  claims = lib.concatLists (lib.mapAttrsToList invariants hosts);

  # 断言碰到"未赋值 option"（如未配置的 greetd.settings）会抛 throw，`or` 兜不住：统一折算成
  # 缺口，否则一处缺口会把整棵 flake 求值打挂。属性缺失（未导入的模块）另由各处 `or` 兜。
  safe =
    c:
    let
      r = builtins.tryEval c.ok;
    in
    {
      inherit (c) n;
      ok = r.success && r.value;
    };

  fails = lib.filter (c: !c.ok) (map safe claims);

  # flake.nix 的 nixConfig.substituters 只能是字面量（Nix 不接受 import 出来的值），
  # 无法与 config.nixSubstituters 共用一份数据，故只能回头校验文本：把 flake.nix 里
  # 该块逐行抠出来比对。
  #
  # 两种形态都要认：nixfmt 对 ≥2 项必展开成一行一项；单项保留原形态（内联仍内联、
  # 展开仍展开），故块首行可能自带 "]"——镜像链缩到只剩一条且原本就写成内联时即如此。
  #
  # URL 按引号切段取奇数位，不依赖量词贪婪性（一行里多个 URL 才不会只取最后一个）。
  # 每行先按 # 截断：行尾与整行注释里的字面量不参与比较，否则注释里写的
  # 「旧地址 "https://…"」会被算成一项，凭空多出一个缺口。块定位同样在截断后的行上做，
  # 于是 inline/stop 的判定不受注释影响，门禁不会随注释措辞漂移。
  parseSubstituters =
    text:
    let
      # 缓存 URL 不带片段，按 # 截断即可；splitString 恒返回非空列表，head 安全
      code = l: lib.head (lib.splitString "#" l);
      lines = map code (lib.splitString "\n" text);
      idx = lib.range 0 (builtins.length lines - 1);
      at = i: builtins.elemAt lines i;
      # 块首须"顶格"以 substituters = [ 开头：extra-substituters 与注释行都不会命中
      canonical = i: lib.hasPrefix "substituters = [" (lib.trim (at i));
      start = lib.findFirst canonical null idx;
      inline = start != null && lib.hasSuffix "];" (lib.trim (at start));
      # 块尾是 "      ];"：块内"trim 后以 ] 开头"的行只可能是块尾——URL 行以引号
      # 开头，即便带 IPv6 字面量（https://[fd00::1]/）其 ] 也在行中不在行首
      stop = lib.findFirst (i: start != null && i > start && lib.trim (at i) == "];") null idx;
      rows =
        if start == null then
          [ ]
        else if inline then
          [ (at start) ]
        else if stop == null then
          [ ]
        else
          lib.take (stop - start - 1) (lib.drop (start + 1) lines);
      urlsOfLine =
        l:
        let
          parts = lib.splitString "\"" l;
        in
        map (i: builtins.elemAt parts i) (
          lib.filter (i: builtins.bitAnd i 1 == 1) (lib.range 0 (builtins.length parts - 1))
        );
    in
    {
      # 块是否定位到：与"定位到但为空"分开，否则空列表会被误诊成"没定位到"
      found = inline || stop != null;
      # 有"像 substituters 块但不是 nixfmt 规范形态"的行（] 换行、substituters =[
      # 之类）：与"根本没有块"分开诊断——否则只会被告知"没定位到"而不知道该 nix fmt。
      # 解析器只承诺认 nixfmt 规范输出，不猜任意手写形态。
      malformed =
        (start != null && !inline && stop == null)
        || lib.any (
          i: !canonical i && builtins.match "substituters[[:space:]]*=.*" (lib.trim (at i)) != null
        ) idx;
      urls = lib.concatMap urlsOfLine rows;
    };

  substituters = parseSubstituters (builtins.readFile "${self}/flake.nix");

  # 锁定实际用到的格式；两种形态得走同一个解析器，不能靠当前 flake 恰好只有多行块。
  substituterParserGaps =
    let
      url = "https://cache.nixos.org/";
      expected = urls: {
        found = true;
        malformed = false;
        inherit urls;
      };
    in
    lib.optional (
      parseSubstituters ''substituters = [ "${url}" ]; # "]"'' != expected [ url ]
    ) "substituters 解析器未识别内联单项"
    ++ lib.optional (
      parseSubstituters ''
        substituters = [
          "https://[fd00::1]/" # "https://old.invalid/"
          "${url}"
        ];
      '' != expected [
        "https://[fd00::1]/"
        url
      ]
    ) "substituters 解析器未按顺序读取多行列表"
    ++ lib.optional (
      parseSubstituters "substituters = [ ];" != expected [ ]
    ) "substituters 解析器未区分空列表与缺失的块";

  substituterGaps =
    let
      fmt = xs: "[ ${lib.concatStringsSep " " xs} ]";
      # 本仓 nix（2.35）无 builtins.compareValues；字符串全序下 lessThan 即正确比较器
      sortAsc = builtins.sort builtins.lessThan;
      sameSet = sortAsc substituters.urls == sortAsc config.nixSubstituters;
    in
    if substituters.found && substituters.urls == config.nixSubstituters then
      [ ]
    else if substituters.found then
      # 定位到块就先报漂移：一个 attrset 里不可能同时有规范块与近邻行（重复键会被
      # Nix 判成语法错误），所以这里不会把 malformed 的情况吞掉
      if sameSet then
        [
          "两边同项不同序：flake.nix = ${fmt substituters.urls}，config.nix = ${fmt config.nixSubstituters}（比对顺序敏感，按 config.nix 调序对齐）"
        ]
      else
        [
          "两处不一致：flake.nix = ${fmt substituters.urls}，config.nix = ${fmt config.nixSubstituters}"
        ]
    else if substituters.malformed then
      [
        "substituters 块的形态认不出来（解析器只承诺认 nixfmt 规范输出：\"substituters = [\" 独占行首，或整行内联）；先跑 nix fmt；config.nix 现为 ${fmt config.nixSubstituters}"
      ]
    else
      [
        "flake.nix 里没定位到 substituters 块（该块须顶格以 \"substituters = [\" 开头，整行与多行两种形态都认）；config.nix 现为 ${fmt config.nixSubstituters}"
      ];

  # ai8-close 是纯 Python、只被 Dolphin 右键调用，没有测试框架会碰它；这里用一份夹具把
  # 「--check 发现 → 补线位置正确 → 幂等 → 别家 .ai 不碰 → 权限保留」串成一次构建，
  # 让它也进 `nix flake check`。夹具模仿 TraceDraw 的真实输出：两段子路径共用一个绘制
  # 算子、都没有回到起点。
  ai8CloseCheck = pkgs.runCommand "ai8-close.check" { nativeBuildInputs = [ pkgs.ai8-close ]; } ''
    set -eu
    work=$(mktemp -d)
    cd "$work"

    # 退出码是脚本对外的契约：1 有待补、2 参数错、3 有文件被跳过或读写失败。
    expect() {
      want=$1
      shift
      set +e
      "$@" > /dev/null 2>&1
      got=$?
      set -e
      [ "$got" -eq "$want" ] || { echo "退出码 $got，应为 $want：$*" >&2; exit 1; }
    }

    printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\n20 20 m\n30 30 L\nf\n' > a.ai
    set +e
    ai8-close --check a.ai > check.txt
    code=$?
    set -e
    [ "$code" -eq 1 ] || { echo "--check 有待补时应退出 1，实际 $code" >&2; exit 1; }
    grep -q '缺闭合段 2' check.txt

    expect 0 ai8-close --no-backup a.ai
    grep -qx '0 0 L' a.ai
    grep -qx '20 20 L' a.ai
    [ "$(grep -c ' L$' a.ai)" -eq 4 ]

    cp a.ai before.ai
    expect 0 ai8-close --no-backup a.ai
    cmp before.ai a.ai

    printf '%%!PS-Adobe-3.0\n0 0 m\n10 10 L\nf\n' > b.ai
    expect 3 ai8-close --no-backup b.ai
    # 别家 .ai 原样不动：一行 lineto 都没多
    [ "$(grep -c ' L$' b.ai)" -eq 1 ]

    expect 2 ai8-close --check
    expect 2 ai8-close -o out.ai a.ai b.ai
    expect 3 ai8-close --check missing.ai

    printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\nf\n' > c.ai
    chmod 640 c.ai
    expect 0 ai8-close --no-backup c.ai
    [ "$(stat -c %a c.ai)" = 640 ]

    (umask 077 && ai8-close -o d.ai c.ai > /dev/null)
    [ "$(stat -c %a d.ai)" = 600 ]

    # -o 是写到另一文件；直接引用、符号链接和硬链接都不能绕过就地备份。
    printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\nf\n' > inplace.ai
    cp inplace.ai inplace.before
    ln -s inplace.ai link.ai
    ln inplace.ai hard.ai
    for alias in ./inplace.ai link.ai hard.ai; do
      expect 2 ai8-close -o "$alias" inplace.ai
      cmp inplace.before inplace.ai
      cmp inplace.before "$alias"
    done
    expect 0 ai8-close inplace.ai
    cmp inplace.before inplace.ai.bak
    grep -qx '0 0 L' inplace.ai

    # 同名子串、正文里的 Creator 和不同版本都不是 TraceDraw AI8 的 DSC 元数据。
    for header in '%%Creator: TraceDraw-Other\n%%AI8_CreatorVersion: 8.0' \
                  '%%Creator: TraceDraw\n%%AI8_CreatorVersion: 9.0' \
                  '%%Creator: TraceDraw\n%%Creator: Other\n%%AI8_CreatorVersion: 8.0' \
                  '%%AI8_CreatorVersion: 8.0\n%%EndComments\n%%Creator: TraceDraw'; do
      printf '%%!PS-Adobe-3.0\n%b\n0 0 m\n10 10 L\nf\n' "$header" > foreign.ai
      cp foreign.ai foreign.before
      expect 3 ai8-close --no-backup foreign.ai
      cmp foreign.before foreign.ai
    done

    # 识别到路径算子却缺参数、起点或终止算子时，不得报告「无需修复」。
    for body in '0 0 m\n10 L\nf' '0 0 m\n1 2 x 4 5 6 C\nf' \
                '10 10 L\nf' '0 0 m\n10 10 L' '0 0 m 10 10 L\nf'; do
      printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n' > invalid.ai
      printf '%b\n' "$body" >> invalid.ai
      cp invalid.ai invalid.before
      expect 3 ai8-close --check invalid.ai
      expect 3 ai8-close --no-backup invalid.ai
      cmp invalid.before invalid.ai
    done

    # 真实形状的夹具：按 crates/io/src/ai.rs（tracedraw v0.59.0）的写出顺序拼出四类对象
    # ——填充+描边的矩形、圆环复合路径（曲线回到起点，不该补）、开放折线（大写 S，不该补）、
    # 裁剪组（帧是 W + n，不绘制也不补；内容是矩形，该补）。它挡的是"解析器只对自己的假设
    # 自洽"：算子种类、*u/*U 复合路径、q/W/n/Q 裁剪组、闭合与开口的大小写都在里面。
    cp ${../../packages/ai8-close/tests/sample.ai} sample.ai
    set +e
    ai8-close --check sample.ai > sample.txt
    code=$?
    set -e
    [ "$code" -eq 1 ] || { echo "夹具应报告待补，实际退出 $code" >&2; exit 1; }
    grep -q '子路径 6，缺闭合段 2' sample.txt
    expect 0 ai8-close --no-backup sample.ai
    grep -Fqx '(Export f v % \(draft\)) Ln' sample.ai
    grep -qx '10 20 L' sample.ai
    grep -qx '320 320 L' sample.ai
    [ "$(grep -c ' L$' sample.ai)" -eq 12 ]
    [ "$(grep -c ' C$' sample.ai)" -eq 8 ]
    cp sample.ai sample.before
    expect 0 ai8-close --no-backup sample.ai
    cmp sample.before sample.ai

    touch $out
  '';

in
{
  flake.checks.x86_64-linux = {
    ai8-close = ai8CloseCheck;
    host-baseline = mkCheck "host-baseline" (map (c: c.n) fails);
    substituters-in-sync = mkCheck "substituters-in-sync" (substituterParserGaps ++ substituterGaps);
  };
}
