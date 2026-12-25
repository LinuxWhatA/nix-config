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
# 都能解析，失败细节看构建日志。包级端到端测试（ai8-close、max-thumbnail-gen 等）独立构建，不走 mkCheck。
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

      # 图形会话 = displayManager 注册表，或 greetd 直拉合成器，或 getty 自动登录。
      # greetd 模型（wsl 等）不走 displayManager，sessionPackages 恒为空；console 模型
      # （只有 tty 自动登录 + 合成器）两者都没有——只认前两者会让图形栈校验静默跳过。
      # 假设：设了 getty 免密登录的机器都跑合成器（现仅 desktop-host profile 导入
      # console.nix）。将来若有「只 tty 免密、没有桌面」的主机，这条判据要换成显式标记
      # 不用裸访问：选项被上游删掉时裸访问会让整棵 flake 求值失败，judgmentGaps 的
      # 「判据选项不存在」反而到不了；这里兜底成 false，由 judgmentGaps 响亮报告
      graphical =
        (c.services.displayManager.sessionPackages or [ ]) != [ ] || greetdOn || autologinUser != null;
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
        inherit cfg;
        # Home-manager 由 autowire 注入，但用户模块须逐主机经 home-manager.users.<me>.imports
        # 接线，而该选项无法给默认值：漏写的主机会静默地没有任何用户环境
        n = "${name}: Home-manager 用户环境已接线";
        # HM 选项挂在 attrsOf 子模块实例上，不在 options 树里（nixos-option 也走 config），
        # 查不到存在性；这条只靠 tryEval 兜
        paths = [ ];
        ok = c.home-manager.users.${me}.programs.zsh.enable or false;
      }
      {
        inherit cfg;
        n = "${name}: 免密入口一律落到 me（全链不留登录墙）";
        # 复合断言：三个入口各自可能不存在，缺一个不该判成"判据失效"
        paths = [ ];
        ok =
          (!greetdOn || c.services.greetd.settings.default_session.user == me)
          && (autologinUser == null || autologinUser == me)
          && (dmAutoLoginUser == null || dmAutoLoginUser == me);
      }
      {
        inherit cfg;
        # base/openssh 的 hardening 是统一交付：被整段删掉时无任何报错，sshd 只会静默回退到
        # 上游默认（PermitRootLogin=prohibit-password、密码登录敞开），故留此断言
        n = "${name}: sshd 若开则拒 root 与密码登录（含 keyboard-interactive）";
        paths = [ "services.openssh.settings" ];
        ok =
          !sshdOn
          || (
            c.services.openssh.settings.PermitRootLogin == "no"
            && c.services.openssh.settings.PasswordAuthentication == false
            && c.services.openssh.settings.KbdInteractiveAuthentication == false
          );
      }
      {
        inherit cfg;
        # 测试箱只声明 tmpfs 根、不挂持久化根，无从谈 neededForBoot：把"声明了 /persist"也算进
        # 前提，这条才对没有持久化根的主机成立
        n = "${name}: 根是 tmpfs 时 /persist 必须 neededForBoot";
        paths = [ ];
        ok =
          (c.fileSystems."/".fsType or "") != "tmpfs"
          || (c.fileSystems."/persist" or null) == null
          || c.fileSystems."/persist".neededForBoot;
      }
      {
        inherit cfg;
        # 内核不认 ntfs 的 force 选项；数据盘起不来不该拖住整机，故 nofail 是硬要求
        n = "${name}: ntfs 挂载走内核驱动且 nofail 不带 force";
        # 复合断言：挂载项本身可缺，判据是内核支持与选项组合
        paths = [ ];
        ok =
          ntfs == [ ]
          || (
            (c.boot.supportedFilesystems.ntfs or false)
            && lib.all (f: hasMountOption f "nofail" && !(hasMountOption f "force")) ntfs
          );
      }
      {
        inherit cfg;
        # 上游 graphical-desktop 也会把 pipewire.enable 置 true，单查 enable 挡不住
        # "本仓音频栈被整段删掉"（32 位 ALSA、pipewire 兼作 PulseAudio、rtkit 实时调度
        # 随之静默消失）。这里连同 services/pipewire.nix 的承诺一起查。
        n = "${name}: 图形会话有本仓 PipeWire 音频栈";
        paths = [
          "services.pipewire.enable"
          "services.pipewire.alsa.support32Bit"
          "services.pipewire.pulse.enable"
          "services.pulseaudio.enable"
          "security.rtkit.enable"
        ];
        ok =
          !graphical
          || (
            (c.services.pipewire.enable or false)
            && (c.services.pipewire.alsa.support32Bit or false)
            && (c.services.pipewire.pulse.enable or false)
            && !(c.services.pulseaudio.enable or false)
            && (c.security.rtkit.enable or false)
          );
      }
      {
        inherit cfg;
        # 蓝牙是硬件能力而非图形栈普遍前提（WSL 无蓝牙硬件），故只对声明有硬件的主机要求
        n = "${name}: 有蓝牙硬件的图形会话启用蓝牙";
        paths = [ "hardware.bluetoothPresent" ];
        ok =
          !graphical || !(c.hardware.bluetoothPresent or false) || (c.hardware.bluetooth.enable or false);
      }
      {
        inherit cfg;
        n = "${name}: 图形会话有 keyring";
        paths = [ "services.gnome.gnome-keyring.enable" ];
        ok = !graphical || (c.services.gnome.gnome-keyring.enable or false);
      }
      {
        inherit cfg;
        n = "${name}: 图形会话的 Secret 门户有来路";
        paths = [
          "xdg.portal.configPackages"
          "xdg.portal.config"
        ];
        ok = !graphical || portalSecret;
      }
    ];

  claims = lib.concatLists (lib.mapAttrsToList invariants hosts);

  # 断言碰到"未赋值 option"（如未配置的 greetd.settings）会抛 throw，`or` 兜不住：统一折算成
  # 缺口，否则一处缺口会把整棵 flake 求值打挂。属性缺失（未导入的模块）另由各处 `or` 兜。
  #
  # paths 列出该条断言的判据选项（点分路径，如 "services.pipewire.enable"）：上游改名/
  # 删除选项时 `or` 会让断言恒真、门禁静默放行，故先查存在性并单独报"判据失效"，与
  # "配置违约"分开诊断。复合断言（免密入口、ntfs、HM 子模块）不声明。
  #
  # 注意 tryEval 只捕获 throw/assert，缺属性（选项被删）会直接让整棵 flake 求值失败——
  # 所以存在性预检（paths）才是防上游改名的防线，tryEval 只是兜底。
  safe =
    claim:
    let
      undefined = lib.filter (
        p: !lib.hasAttrByPath (lib.splitString "." p) claim.cfg.options
      ) claim.paths;
      r = builtins.tryEval claim.ok;
    in
    {
      inherit (claim) n;
      ok = undefined == [ ] && r.success && r.value;
      inherit undefined;
      thrown = !r.success;
    };

  fails = lib.filter (c: !c.ok) (map safe claims);

  # 判据失效优先说明原因：只看名字会误以为配置违约
  failGaps = map (
    c:
    if c.undefined != [ ] then
      "${c.n}（判据失效：${lib.concatStringsSep "、" c.undefined} 不存在，check 需更新）"
    else if c.thrown then
      "${c.n}（断言求值抛出异常：检查 paths 与模块导入）"
    else
      c.n
  ) fails;

  # graphical/sshdOn 的判据选项不绑定单条承诺，故单独查存在性：上游一改名，整类
  # 断言会静默空转，比某条承诺不成立更难发现。
  # displayManager.autoLogin 是 attrsOf 子模块：.user 不在 options 树上，但选项本身在；
  # 查 autoLogin 是为了让「整个选项被删 → dmAutoLoginUser 静默变 null」响亮失败。
  judgmentPaths = [
    "services.displayManager.sessionPackages"
    "services.displayManager.autoLogin"
    "services.greetd.enable"
    "services.getty.autologinUser"
    "services.openssh.enable"
  ];

  judgmentGaps = lib.concatLists (
    lib.mapAttrsToList (
      name: cfg:
      map (p: "${name}: 判据选项 ${p} 不存在（check 需更新）") (
        lib.filter (p: !lib.hasAttrByPath (lib.splitString "." p) cfg.options) judgmentPaths
      )
    ) hosts
  );

  # 零主机时上面的断言全为空，门禁会静默变绿；autowire 扫不到 hosts 必须先炸在这里
  hostGaps =
    lib.optional (lib.attrNames hosts == [ ]) "flake.nixosConfigurations 为空：autowire 没扫到任何主机"
    # 判据缺失先报：后续断言若再抛错，读者也能先看到根因
    ++ judgmentGaps
    ++ failGaps;

  subs = import ./substituters { inherit lib self; };

  substituterGaps =
    let
      fmt = xs: "[ ${lib.concatStringsSep " " xs} ]";
      # 本仓 nix（2.35）无 builtins.compareValues；字符串全序下 lessThan 即正确比较器
      sortAsc = builtins.sort builtins.lessThan;
      sameSet = sortAsc subs.parsed.urls == sortAsc config.nixSubstituters;
    in
    if subs.parsed.found && subs.parsed.urls == config.nixSubstituters then
      [ ]
    else if subs.parsed.found then
      # 定位到块就先报漂移：一个 attrset 里不可能同时有规范块与近邻行（重复键会被
      # Nix 判成语法错误），所以这里不会把 malformed 的情况吞掉
      if sameSet then
        [
          "两边同项不同序：flake.nix = ${fmt subs.parsed.urls}，config.nix = ${fmt config.nixSubstituters}（比对顺序敏感，按 config.nix 调序对齐）"
        ]
      else
        [
          "两处不一致：flake.nix = ${fmt subs.parsed.urls}，config.nix = ${fmt config.nixSubstituters}"
        ]
    else if subs.parsed.malformed then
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
        max-thumbnail-gen = pkgs.callPackage ../../packages/max-thumbnail-gen/tests { };
        mxs-format = pkgs.callPackage ../../packages/mxs-format/tests { };
        host-baseline = mkCheck "host-baseline" hostGaps;
        repo-policy = mkCheck "repo-policy" repoPolicyGaps;
        # treefmt-nix 的 statix 集成只执行 statix fix，repeated_keys 等不可自动修项
        # 不会让 treefmt 失败；这里保留全仓 check 作为门禁。
        statix = pkgs.runCommand "statix.check" { nativeBuildInputs = [ pkgs.statix ]; } ''
          statix check ${self}
          touch $out
        '';
        substituters-in-sync = mkCheck "substituters-in-sync" (subs.parserGaps ++ substituterGaps);
        wine-3dsmax-tools = pkgs.callPackage ../../packages/wine-3dsmax/tests { };
      };
    };
}
