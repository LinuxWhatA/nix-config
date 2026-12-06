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
        n = "${name}: sshd 若开则拒 root 与密码登录";
        ok =
          !sshdOn
          || (
            c.services.openssh.settings.PermitRootLogin == "no"
            && c.services.openssh.settings.PasswordAuthentication == false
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
      head = i: canonical i && !lib.hasInfix "]" (at i);
      start = lib.findFirst head null idx;
      inline = start != null && lib.hasInfix "]" (at start);
      # 块尾是 "      ];"：块内"trim 后以 ] 开头"的行只可能是块尾——URL 行以引号
      # 开头，即便带 IPv6 字面量（https://[fd00::1]/）其 ] 也在行中不在行首
      stop = lib.findFirst (i: i > start && lib.hasPrefix "]" (lib.trim (at i))) null idx;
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
      found = start != null;
      # 有"像 substituters 块但不是 nixfmt 规范形态"的行（] 换行、substituters =[
      # 之类）：与"根本没有块"分开诊断——否则只会被告知"没定位到"而不知道该 nix fmt。
      # 解析器只承诺认 nixfmt 规范输出，不猜任意手写形态。
      malformed = lib.any (
        i: !canonical i && builtins.match "substituters[[:space:]]*=.*" (lib.trim (at i)) != null
      ) idx;
      urls = lib.filter (p: lib.hasPrefix "http" p) (lib.concatMap urlsOfLine rows);
    };

  substituters = parseSubstituters (builtins.readFile "${self}/flake.nix");

  substituterGaps =
    let
      fmt = xs: "[ ${lib.concatStringsSep " " xs} ]";
      # 本仓 nix（2.35）无 builtins.compareValues；字符串全序下 lessThan 即正确比较器
      sortAsc = builtins.sort builtins.lessThan;
      sameSet = sortAsc substituters.urls == sortAsc config.nixSubstituters;
    in
    if substituters.urls == config.nixSubstituters then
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
          "两处不一致：flake.nix = ${fmt substituters.urls}，config.nix = ${fmt config.nixSubstituters}（块存在但一项 http 都没解析到时也落到这里）"
        ]
    else if substituters.malformed then
      [
        "substituters 块的形态认不出来（解析器只承诺认 nixfmt 规范输出：\"substituters = [\" 独占行首，或整行内联）；先跑 nix fmt；config.nix 现为 ${fmt config.nixSubstituters}"
      ]
    else
      [
        "flake.nix 里没定位到 substituters 块（该块须顶格以 \"substituters = [\" 开头，整行与多行两种形态都认）；config.nix 现为 ${fmt config.nixSubstituters}"
      ];

in
{
  flake.checks.x86_64-linux.host-baseline = mkCheck "host-baseline" (map (c: c.n) fails);
  flake.checks.x86_64-linux.substituters-in-sync = mkCheck "substituters-in-sync" substituterGaps;
}
