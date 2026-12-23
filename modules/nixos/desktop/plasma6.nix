{
  config,
  flake,
  pkgs,
  ...
}:

let
  # 在模块顶层捕获 NixOS 侧的 fcitx5 包（带 locale.nix 的 addons）。HM 块是裸 attrset，
  # 其内部 config 按词法作用域解析到 NixOS 侧才拿得到这个值；改写成函数模块会静默取到 null。
  fcitx5WaylandLauncher = "${config.i18n.inputMethod.package}/share/applications/fcitx5-wayland-launcher.desktop";
in

{
  imports = [ ./common.nix ];

  # 依赖 desktop/inputmethod.nix：漏导时 i18n.inputMethod.package 为 null，
  # ${null} 会在求值期报 "cannot coerce null to a string"；这条断言把原因说清楚。
  assertions = [
    {
      assertion = config.i18n.inputMethod.enable;
      message = "desktop/plasma6.nix 依赖 desktop/inputmethod.nix，请同时导入";
    }
  ];

  # KDE PIM 由 plasma6 模块默认开启（programs.kde-pim.enable = mkDefault true），
  # 会带入 kontact/kmail/merkuro/ktnef/kdepim-runtime/akonadi 等；这些包不在
  # environment.plasma6.excludePackages 的 optionalPackages 列表里，excludePackages 排不掉，
  # 只能关掉整个 PIM 模块
  programs.kde-pim.enable = false;

  # Secret 门户与 keyring：Plasma 原生栈由 kwallet 承接（plasma-workspace 的
  # kde-portals.conf 经 configPackages 下发），不重复声明；gnome-keyring 作兼容层，
  # 供直接查 org.freedesktop.secret 的应用使用（开关在 desktop/common.nix）
  services = {
    displayManager.sddm = {
      enable = true;
      enableHidpi = true;
    };
    # 免密自动登录走通用选项：Autologin 由 sddm 模块生成，会话名跟随 plasma6 的
    # defaultSession，换 DM 或改会话名都不必再动这里
    displayManager.autoLogin = {
      enable = true;
      user = flake.config.me.username;
    };
    desktopManager.plasma6.enable = true;

  };

  environment.systemPackages = with pkgs; [
    adwaita-icon-theme
  ];

  environment.plasma6.excludePackages = with pkgs.kdePackages; [
    kate # 文本编辑器
    ktexteditor # kate 插件
    krdp # 远程桌面
    elisa # 音乐播放器
    okular # 文档查看器
    discover # 应用发现
    gwenview # 文件管理器
    khelpcenter # 帮助中心
    plasma-browser-integration # 浏览器集成
  ];
  programs.kdeconnect.enable = true;

  home-manager.users.${flake.config.me.username} = {
    imports = [ flake.inputs.plasma-manager.homeModules.plasma-manager ];
    home.packages = [ pkgs.plasma-applet-netspeed-widget ];

    programs.plasma = {
      enable = true;
      panels = [
        {
          location = "bottom";
          widgets = [
            {
              kickoff = {
                sortAlphabetically = true; # 按字母排序
                icon = "nix-snowflake";
              };
            }
            {
              iconTasks.launchers = [
                # 图标任务管理器
                "applications:org.kde.dolphin.desktop"
                "applications:kitty.desktop"
                "applications:firefox.desktop"
                "applications:winc.desktop"
              ];
            }
            "org.kde.plasma.marginsseparator" # 边距分隔线
            {
              name = "org.kde.netspeedWidget";
              config.General.fontSize = 120;
            }
            "org.kde.plasma.systemtray" # 系统托盘
            "org.kde.plasma.digitalclock" # 数字时钟
            "org.kde.plasma.showdesktop" # 最小化所有窗口（显示桌面）
          ];
        }
      ];
      shortcuts = {
        "services/systemsettings.desktop"."_launch" = [
          "Meta+I"
          "Tools"
        ];
      };
      configFile = {
        "kscreenlockerrc"."Daemon"."Autolock" = false; # 自动锁屏
        "kscreenlockerrc"."Daemon"."LockOnResume" = false; # 唤醒后锁屏
        "kscreenlockerrc"."Daemon"."Timeout" = 0; # 锁屏超时
        "kcminputrc"."Keyboard"."NumLock" = 0; # 开启数字键盘
        "klipperrc"."General"."IgnoreImages" = false; # 启用剪切板图片
        "klipperrc"."General"."MaxClipItems" = 200; # 剪切板最大条目数
        # 社区推荐 launcher 变体：fcitx5 自带同名 org.fcitx.Fcitx5 D-Bus 激活服务
        "kwinrc"."Wayland"."InputMethod" = fcitx5WaylandLauncher;
        "kwinrc"."Plugins"."wobblywindowsEnabled" = true; # 窗口惯性晃动特效
        "kwinrc"."Plugins"."squashEnabled" = false; # 关闭（收缩）最小化动画
        "kwinrc"."Plugins"."magiclampEnabled" = true; # 开启（神灯）最小化动画
        "krunnerrc"."Plugins"."baloosearchEnabled" = false; # 关闭文件索引
        "baloofilerc"."Basic Settings"."Indexing-Enabled" = false;
      };
    };
  };
}
