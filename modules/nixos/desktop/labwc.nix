{
  flake,
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.desktop.labwc;
  # 在模块顶层捕获：HM 块是裸 attrset，内部 config 解析到 NixOS 侧才拿到带 addons 的包装
  fcitx5 = config.i18n.inputMethod.package;
  # greetd 直拉模型下合成器退出后无人收回 graphical-session.target：它被常驻的
  # portal/gvfs 等 PartOf 服务维持 active，注销重登时集成段 start labwc-session.target
  # （BindsTo graphical，反向不停它）不会重新激活该目标，wantedBy 的 noctalia（收到
  # logout 正常退出 exit 0，Restart=on-failure 不触发）便不再拉起。故把 target 生命周期
  # 绑到合成器进程：wrapper 前台跑 labwc，其退出（注销/崩溃）后收回图形会话目标，
  # greetd 重拉的下个会话才能经 BindsTo 从 inactive 重新激活并拉起全部随动服务。
  labwcSession = pkgs.writeShellScript "labwc-session" ''
    ${pkgs.labwc}/bin/labwc
    systemctl --user stop graphical-session.target 2>/dev/null || true
  '';

  # W-k 一览：只列 rc.xml 里的显式键位——labwc 编译内置的默认键位（A-Tab、W-Return…）
  # 不在配置文件里，也没有导出接口，要列全只能人工同步上游表。
  keybindings = pkgs.writeShellScript "labwc-keybindings" ''
    # -G 取 GTK 深色变体（本机未设 GTK 主题）；-k /dev/null 关缓存——dmenu 会把上次选中的排到最前
    ${pkgs.python3}/bin/python3 <<'PY' | ${pkgs.wofi}/bin/wofi --dmenu -i -G -k /dev/null -p '快捷键'
    import os
    import re
    import xml.etree.ElementTree as ET

    config = os.path.join(
        os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config")),
        "labwc/rc.xml")
    root = ET.parse(config).getroot()
    for keybind in root.iter("keybind"):
        key = keybind.get("key", "?")
        for action in keybind.findall("action"):
            name = action.get("name", "?")
            rest = [v for k, v in action.attrib.items() if k != "name"]
            # Execute 直接显示命令；store 路径去掉 /nix/store/<hash>- 前缀，免得整列被哈希挤满
            if name == "Execute" and rest:
                detail = re.sub(r"^/nix/store/[0-9a-z]{32}-", "", rest[0])
            else:
                detail = " ".join([name] + rest)
            print(f"{key:<22} → {detail}")
    PY
  '';
in
{
  # 会话差异的两个注入点：WSLg 需要在 fcitx5 上关掉 wayland 前端、并把
  # MOZ_ENABLE_WAYLAND 压回 0。开放成参数而不是让主机 mkForce 整表重写——
  # 整表重写会静默丢掉这里以后新增的变量与命令。
  options.desktop.labwc = {
    fcitx5Args = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "追加给 autostart 里 fcitx5 的参数（逐项按 shell 词法引用）";
    };
    extraEnvironment = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "追加到 environment 末尾的赋值；同名变量实测以最后一次出现为准（labwc 自行解析 env 文件，man 未承诺重复键规则）";
    };
  };

  config = {
    # 依赖 desktop/inputmethod.nix：漏导时 i18n.inputMethod.package 为 null，
    # ${null} 会在求值期报 "cannot coerce null to a string"；这条断言把原因说清楚。
    assertions = [
      {
        assertion = config.i18n.inputMethod.enable;
        message = "desktop/labwc.nix 依赖 desktop/inputmethod.nix，请同时导入";
      }
    ];

    # labwc 为独立合成器，需自行补齐系统级认证与电源能力
    security.polkit.enable = true;

    services = {
      # greetd 直拉 labwc-session wrapper（定义见文件头）：labwc 无显示管理器集成，
      # 需显式指定会话入口，wrapper 顺带在合成器退出时收回图形会话目标。
      # 该 autologin 模型是有意的安全设计（勿作缺口修补）：单用户机开机免密直达，
      # 会话内容保护靠手动锁屏（W-l session lock，解锁要密码）；注销仅干净重开图形
      # 会话，不设登录墙/注销后自动锁——autologin 下"会话启动即锁"会连重启一起锁死，
      # 且与锁屏自带的注销/重启动作互为死循环。防整机被他人使用属系统入口层
      # （LUKS/取消 autologin/固件密码），桌面层不覆盖。
      greetd = {
        enable = true;
        settings = {
          default_session = {
            command = "${labwcSession}";
            user = flake.config.me.username;
          };
        };
      };
      upower.enable = true;
      gnome.gnome-keyring.enable = true;
    };

    # 门户后端：录屏/截图仅 wlr 实现，故默认 wlr 优先、其余接口以 * 兜底
    xdg.portal = {
      enable = true;
      wlr.enable = true; # 追加 xdg-desktop-portal-wlr
      # gnome-keyring 后端由 services.gnome.gnome-keyring 自动追加，此处只须补 gtk
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      # config.labwc 一旦设置即整体覆盖 labwc 包自带的 labwc-portals.conf，
      # 需写全以保持相同语义：default=wlr;*、Inhibit=none
      config.labwc = {
        default = [
          "wlr"
          "*"
        ];
        # Inhibit 只有 gtk 后端实现了（wlr 只管截图/录屏）。无 gnome-session 时 gtk 退到
        # org.freedesktop.ScreenSaver 分支，只受理 IDLE——noctalia 提供了该名字，故观影等
        # 空闲抑制真的生效；注销/挂起类（fsearch 退出时LOGOUT|SUSPEND）仍会被后端拒，
        # 但 xdp 对前端是先返回 handle 再异步失败，应用侧不再报 UnknownMethod。
        "org.freedesktop.impl.portal.Inhibit" = [ "gtk" ];
        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ]; # wlr/gtk 都不实现 Secret
      };
    };

    home-manager.users.${flake.config.me.username} = {
      wayland.windowManager.labwc = {
        enable = true;
        xwayland.enable = true;
        # environment 文件只覆盖 labwc 直接派生的进程（XWayland、Execute 键绑、autostart）。
        # noctalia（launcher/dock）是 systemd 用户服务，从 launcher 拉起的应用继承的是
        # systemd/D-Bus 用户环境——默认只导入 DISPLAY/WAYLAND_DISPLAY/XDG_CURRENT_DESKTOP 三个，
        # 输入法变量不在此列，故 XWayland 应用（如 wechat）拿不到 GTK_IM_MODULE 而无法输入中文。
        # 这里的变量名在 autostart 时刻从本进程环境取值（即下面的 environment 文件内容），
        # 导入 systemd 与 D-Bus 激活环境后，launcher/门户激活拉起的程序才能继承。
        systemd.variables = [
          "DISPLAY"
          "WAYLAND_DISPLAY"
          "XDG_CURRENT_DESKTOP"
          "GTK_IM_MODULE"
          "QT_IM_MODULE"
          "QT_IM_MODULES"
          "SDL_IM_MODULE"
          "XMODIFIERS"
        ];

        # 本模块给的是会话环境基线，整表用 mkAfter 排到其它写入者之后——HM 的 list
        # 选项按定义顺序拼接，"extraEnvironment 在末尾"只有在没有第二个写入者时才自然
        # 成立（labwc-scale.nix 也写这个选项）。
        environment = lib.mkAfter (
          [
            "XDG_CURRENT_DESKTOP=labwc:wlroots"
            "XDG_SESSION_TYPE=wayland"
            "MOZ_ENABLE_WAYLAND=1"
            # 输入法变量需写入 labwc 的 environment 文件才能被合成器继承
            # XWayland 应用需要传统 X11 IM 变量
            "GTK_IM_MODULE=fcitx"
            "QT_IM_MODULE=fcitx"
            "XMODIFIERS=@im=fcitx"
            # Qt 6.8.2+ 使用 QT_IM_MODULES 回退机制；Qt < 6.8.2 需要 QT_IM_MODULE=fcitx
            "QT_IM_MODULES=wayland;fcitx;ibus"
            # SDL2 应用需要显式指定
            "SDL_IM_MODULE=fcitx"
          ]
          ++ cfg.extraEnvironment
        );
        # fcitx5 随会话启动（-d 自行后台化、--replace 接管已有实例，不阻塞 autostart
        # 顺序执行）。放 autostart 而非 systemd 用户服务，是为继承会话内的 DISPLAY 等
        # 合成器环境（用户实例拿不到）；WSL 经 desktop.labwc.fcitx5Args 追加
        # --disable=wayland,waylandim（见 hosts/wsl/default.nix）。
        autostart = [
          "${fcitx5}/bin/fcitx5 -d --replace${
            lib.optionalString (cfg.fcitx5Args != [ ]) (" " + lib.escapeShellArgs cfg.fcitx5Args)
          }"
        ];
        rc = {
          # 间隙与缩略图切换器为 Noctalia 官方推荐的视觉协同
          core.gap = 10;
          theme = {
            cornerRadius = 8;
            dropShadows = "yes";
          };
          windowSwitcher = {
            "@preview" = "no";
            "@outlines" = "yes";
            osd."@style" = "thumbnail";
          };
          keyboard = {
            # 保留上游全部默认键位（仅 XF86 音量/亮度被下面显式覆盖）
            default = true;
            keybind = [
              {
                "@key" = "W-k";
                action = {
                  "@name" = "Execute";
                  "@command" = "${keybindings}";
                };
              }
              {
                "@key" = "W-e";
                action = {
                  "@name" = "Execute";
                  "@command" = "xdg-open .";
                };
              }
              {
                "@key" = "W-v";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg panel-toggle clipboard";
                };
              }
              {
                "@key" = "W-l";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg session lock";
                };
              }
              {
                "@key" = "W-w";
                action = {
                  "@name" = "Close";
                };
              }
              {
                "@key" = "W-f";
                action = {
                  "@name" = "ToggleMaximize";
                };
              }
              # Noctalia 官方推荐 IPC 按键绑定
              {
                "@key" = "W-space";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg panel-toggle launcher";
                };
              }
              {
                "@key" = "W-s";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg panel-toggle control-center";
                };
              }
              {
                "@key" = "W-comma";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg settings-toggle";
                };
              }
              # labwc 内置默认把这些键绑给 pactl / brightnessctl，本机两个命令都没装，
              # 按下等于空转；这里重新声明覆盖默认（同名键位去重时后声明者胜出）。
              {
                "@key" = "XF86AudioRaiseVolume";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg volume-up";
                };
              }
              {
                "@key" = "XF86AudioLowerVolume";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg volume-down";
                };
              }
              {
                "@key" = "XF86AudioMute";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg volume-mute";
                };
              }
              {
                "@key" = "XF86MonBrightnessUp";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg brightness-up";
                };
              }
              {
                "@key" = "XF86MonBrightnessDown";
                action = {
                  "@name" = "Execute";
                  "@command" = "noctalia msg brightness-down";
                };
              }
            ];
          };
        };
      };
    };

    environment.systemPackages = with pkgs; [
      wl-clipboard
    ];
  };
}
