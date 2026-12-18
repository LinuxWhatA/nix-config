# 承诺闸门：`nix flake check` 除了"配置能求值"，还断言各主机确实交付了刻意保留的东西：
# 无登录墙的会话链（免密入口一律落到 me）、图形栈三大件与 Secret 门户、Home-manager
# 用户环境接线、持久化与数据盘的启动安全、sshd hardening。
#
# 每条断言都写成"条件式不变量"：前提成立才校验（有图形会话才查图形栈、有 ntfs 挂载才查挂载
# 选项、sshd 开了才查 hardening）。这样规则与具体机器无关——wsl/test 这类没有桌面栈的主机
# 不会被误报，新增主机也自动纳入，不必再来这里登记。判据只读配置、不做构建。
#
# 收录标准（奥卡姆剃刀）：只留"静默或延迟发生"的缺口——模块系统求值自会红的事、默认值本就
# 如此的事、命名卫生、写错必由 Nix 报错的事都不占位。一条 check = 一个名字 + 一串缺口，
# 统一走 mkCheck；缺口一次列全、drv 名固定，故 `nix build .#checks.<system>.<名字>` 任何时候
# 都能解析，失败细节看构建日志。包级端到端测试（ai8-close）独立构建，不走 mkCheck。
{
  config,
  lib,
  self,
  ...
}:
let
  hosts = config.flake.nixosConfigurations;
  me = config.me.username;

  invariants =
    name: cfg:
    let
      c = cfg.config;
      hasMountOption = f: o: lib.elem o (f.options or [ ]);
      ntfs = lib.filter (f: f.fsType == "ntfs") (lib.attrValues (c.fileSystems or { }));

      greetdOn = c.services.greetd.enable or false;
      autologinUser = c.services.getty.autologinUser or null;
      # sddm/cosmic-greeter 等通用 DM 的自动登录同属无密码入口（naix/redmi 的现役路径）
      dmAutoLoginUser = c.services.displayManager.autoLogin.user or null;
      sshdOn = c.services.openssh.enable or false;

      # 图形会话 = displayManager 注册表，或 greetd 直拉合成器；greetd 模型（wsl 等）不走
      # displayManager，sessionPackages 恒为空，只认注册表会让整个图形栈校验静默跳过
      graphical = c.services.displayManager.sessionPackages != [ ] || greetdOn;
      # portal 的 config 默认 {}：取深层键缺了就报缺口，而不是求值报错
      # Secret 只两条来路：xdg.portal.config 显式指派，或桌面自带的 portal 配置包
      # （*-portals.conf，由上游桌面接管，如 Plasma 的 kde-portals.conf）。包内文件纯 eval
      # 读不到——读它要么触发构建、要么碰本机 store 碰运气，包也无元数据声明，故只校验来路
      # 存在、不逐包验证内容；手写 config 还会整文件遮蔽配置包，得不偿失
      portalSecret =
        lib.any (g: (g."org.freedesktop.impl.portal.Secret" or [ ]) != [ ]) (
          lib.attrValues c.xdg.portal.config
        )
        || c.xdg.portal.configPackages != [ ];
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
          || c.fileSystems."/persist".neededForBoot;
      }
      {
        # 内核不认 ntfs 的 force 选项；数据盘起不来不该拖住整机，故 nofail 是硬要求
        n = "${name}: ntfs 挂载走内核驱动且 nofail 不带 force";
        ok =
          ntfs == [ ]
          || (
            (c.boot.supportedFilesystems.ntfs or false)
            && lib.all (f: hasMountOption f "nofail" && !(hasMountOption f "force")) ntfs
          );
      }
      {
        n = "${name}: 图形会话有 PipeWire";
        ok = !graphical || (c.services.pipewire.enable or false);
      }
      {
        # 蓝牙是硬件能力而非图形栈普遍前提（WSL 无蓝牙硬件），故只对声明有硬件的主机要求
        n = "${name}: 有蓝牙硬件的图形会话启用蓝牙";
        ok =
          !graphical || !(c.hardware.bluetoothPresent or false) || (c.hardware.bluetooth.enable or false);
      }
      {
        n = "${name}: 图形会话有 keyring";
        ok = !graphical || (c.services.gnome.gnome-keyring.enable or false);
      }
      {
        n = "${name}: 图形会话的 Secret 门户有来路";
        ok = !graphical || portalSecret;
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

  # 零主机时上面的断言全为空，门禁会静默变绿；autowire 扫不到 hosts 必须先炸在这里
  hostGaps =
    lib.optional (lib.attrNames hosts == [ ]) "flake.nixosConfigurations 为空：autowire 没扫到任何主机"
    ++ map (c: c.n) fails;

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
      # 块首行须以 "substituters = [" 开头（比较前 trim，缩进不限）：extra-substituters
      # 与注释行都不会命中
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
  # 每条用例同时钉住 found/malformed/urls，让门禁的四种诊断分支都不靠"碰巧"正确。
  substituterParserGaps =
    let
      url = "https://cache.nixos.org/";
      present = urls: {
        found = true;
        malformed = false;
        inherit urls;
      };
      expect =
        {
          label,
          text,
          want,
        }:
        lib.optional (parseSubstituters text != want) "substituters 解析器${label}";
    in
    expect {
      label = "未识别内联单项";
      text = ''substituters = [ "${url}" ]; # "]"'';
      want = present [ url ];
    }
    ++ expect {
      label = "未按顺序读取多行列表";
      text = ''
        substituters = [
          "https://[fd00::1]/" # "https://old.invalid/"
          "${url}"
        ];
      '';
      want = present [
        "https://[fd00::1]/"
        url
      ];
    }
    ++ expect {
      label = "未区分空列表与缺失的块";
      text = "substituters = [ ];";
      want = present [ ];
    }
    ++ expect {
      label = "未识别缺失的块";
      text = "";
      want = {
        found = false;
        malformed = false;
        urls = [ ];
      };
    }
    ++ expect {
      label = "未把缺块尾的块首判成 malformed";
      text = "substituters = [\n  \"${url}\"\n";
      want = {
        found = false;
        malformed = true;
        urls = [ ];
      };
    }
    ++ expect {
      label = "未把缺空格的 \"substituters =[\" 判成 malformed";
      text = "substituters =[\n  \"${url}\"\n];";
      want = {
        found = false;
        malformed = true;
        urls = [ ];
      };
    };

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
        "substituters 块形态认不出来（解析器只承诺认 nixfmt 规范输出：块首为 \"substituters = [\" 的行，或整行内联）；先跑 nix fmt；config.nix 现为 ${fmt config.nixSubstituters}"
      ]
    else
      [
        "flake.nix 里没定位到 substituters 块（该块须以 \"substituters = [\" 开头，缩进不限）；config.nix 现为 ${fmt config.nixSubstituters}"
      ];

  # 仓库级硬约束：能被检查的规则都落到这里，说明文字删除后约束仍在。
  # 只查“静默发生”的偏差，不占位风格与命名。
  repoPolicyGaps =
    let
      nixFilesUnder =
        dir:
        let
          entries = builtins.readDir dir;
        in
        lib.concatMap (
          name:
          let
            path = "${dir}/${name}";
            type = entries.${name};
          in
          if type == "directory" then nixFilesUnder path else lib.optional (lib.hasSuffix ".nix" name) path
        ) (builtins.attrNames entries);

      sourceFiles = lib.concatMap nixFilesUnder [
        "${self}/modules"
        "${self}/hosts"
        "${self}/overlays"
        "${self}/packages"
      ];

      hardwareConfigs = map (h: "${self}/hosts/${h}/hardware-configuration.nix") (
        builtins.attrNames (builtins.readDir "${self}/hosts")
      );

      # 用户身份的唯一真相在根 config.nix；其它 Nix 文件再写死用户名/家目录会切断换用户能力。
      # 启发式：只抓 "/home/<me>" 与带引号的 "<me>"，注释中出现也会命中，且
      # `users.users.<me>` 这类属性路径形式不覆盖；它只作兜底提醒，不追求完备。
      hardcodedIdentity = lib.filter (
        p:
        let
          text = builtins.readFile p;
        in
        lib.hasInfix "/home/${me}" text || lib.hasInfix ''"${me}"'' text
      ) sourceFiles;

      generatedHardware = lib.filter (
        p:
        let
          text = if builtins.pathExists p then builtins.readFile p else "";
        in
        lib.hasInfix "Do not modify this file!" text && lib.hasInfix "nixos-generate-config" text
      ) hardwareConfigs;

      packageEntries = builtins.readDir "${self}/packages";
      packageDirs = lib.filter (n: packageEntries.${n} == "directory") (
        builtins.attrNames packageEntries
      );
      strayPackageEntries = lib.filter (n: packageEntries.${n} != "directory") (
        builtins.attrNames packageEntries
      );
      missingPackageDefault = lib.filter (
        n: !builtins.pathExists "${self}/packages/${n}/default.nix"
      ) packageDirs;
    in
    lib.optional (builtins.pathExists "${self}/lib") "出现顶层 lib/：小工具放 overlays/default.nix"
    ++ lib.optionals (generatedHardware != [ ]) [
      "hardware-configuration.nix 含 nixos-generate-config 生成头（应手写 + disko）：${lib.concatStringsSep "、" generatedHardware}"
    ]
    ++ lib.optionals (hardcodedIdentity != [ ]) [
      "非 config.nix 文件硬编码用户身份：${lib.concatStringsSep "、" hardcodedIdentity}"
    ]
    ++ lib.optionals (missingPackageDefault != [ ]) [
      "packages/ 下缺 default.nix：${lib.concatStringsSep "、" missingPackageDefault}"
    ]
    ++ lib.optionals (strayPackageEntries != [ ]) [
      "packages/ 下有非目录条目：${lib.concatStringsSep "、" strayPackageEntries}"
    ];
in
{
  perSystem =
    { pkgs, ... }:
    let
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
    in
    {
      checks = {
        ai8-close = pkgs.callPackage ../../packages/ai8-close/tests { };
        host-baseline = mkCheck "host-baseline" hostGaps;
        repo-policy = mkCheck "repo-policy" repoPolicyGaps;
        # treefmt-nix 的 statix 集成只执行 statix fix，repeated_keys 等不可自动修项
        # 不会让 treefmt 失败；这里保留全仓 check 作为门禁。
        statix = pkgs.runCommand "statix.check" { nativeBuildInputs = [ pkgs.statix ]; } ''
          statix check ${self}
          touch $out
        '';
        substituters-in-sync = mkCheck "substituters-in-sync" (substituterParserGaps ++ substituterGaps);
        wine-3dsmax-tools = pkgs.callPackage ../../packages/wine-3dsmax/tests { };
      };
    };
}
