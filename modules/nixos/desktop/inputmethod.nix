# fcitx5 输入法：桌面会话与 WSLg 共用。
#
# 放在 desktop/ 而不是 base/：输入法只服务图形会话，base 只留 defaultLocale/timeZone；
# 没有图形会话的主机（test）不必背上 fcitx5 与整套词库。主机按需导入
# （profiles/desktop-host、hosts/wsl）。
#
# waylandFrontend = true 时 nixpkgs 刻意只导出 XMODIFIERS/QT_PLUGIN_PATH，不导出
# GTK_IM_MODULE/QT_IM_MODULE——原生 Wayland 客户端经 text-input 协议输入，用不到这两个
# 变量；需要它们的仅剩 XWayland 传统客户端，由各桌面会话按需注入（见 labwc/niri 模块），
# 故不在此做全局声明，以免污染 tty/SSH 等非图形登录环境。
{ pkgs, ... }:

{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = with pkgs; [
        fcitx5-gtk
        fcitx5-pinyin-zhwiki
        fcitx5-pinyin-moegirl
        fcitx5-pinyin-custom-pinyin-dictionary
        fcitx5-material-color
        qt6Packages.fcitx5-chinese-addons
        minime
      ];
      settings.addons = {
        pinyin.globalSection.CloudPinyinEnabled = "True";
        # 云拼音会把输入内容发给百度；要完全本地化就关掉 CloudPinyinEnabled 并换本地词库
        cloudpinyin.globalSection.Backend = "Baidu";
        classicui.globalSection = {
          UseDarkTheme = "True";
          Theme = "Material-Color-blue";
          DarkTheme = "Material-Color-blue";
        };
      };
    };
  };

  # addons 把包的 share 与 lib/fcitx5 接进 fcitx5-with-addons；minime-fetch/
  # minime-settings 这些命令还需要包本身进 PATH。
  environment.systemPackages = [ pkgs.minime ];

  # MinIME 只把本项目自己的程序打进 Nix 包；腾讯的引擎、词库与模型由用户运行
  # minime-fetch（或「MinIME 设置」首次引导）下载到 ~/.local/share/minime/official。
  # 三个用户服务在系统级声明：engined 随 default.target 启动，缺文件时以退出码 2
  # 停止（RestartPreventExitStatus）；netd 默认不联网（总开关 Enabled=False），打开后
  # 剪贴板文本默认同步（走会话接口），UserDictSync/ImageSync 经腾讯云 COS，CloudInput
  # 把拼音发到服务器；模块不替用户改这个开关。asrd 由 socket 按需拉起，不在平时常驻。
  # 单元内容与包内 share/systemd/user 的单元保持一致；上游升级改单元时需同步两处。
  # 卸载：minime-uninstall 会尝试 disable 用户单元，但 NixOS 的单元由本模块声明且
  # ExecStart 引用 pkgs.minime；仅从 environment.systemPackages/addons 移除不会停自启，
  # 需移除模块导入或覆盖/禁用这些单元。
  systemd.user = {
    services = {
      minime-engined = {
        description = "MinIME 输入法引擎";
        after = [ "graphical-session-pre.target" ];
        wantedBy = [ "default.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.minime}/bin/minime-engined";
          Restart = "on-failure";
          RestartSec = 1;
          RestartPreventExitStatus = 2;
          NoNewPrivileges = true;
        };
      };
      minime-netd = {
        description = "MinIME 网络服务（跨设备同步，默认不联网）";
        after = [ "graphical-session.target" ];
        wantedBy = [ "default.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.minime}/bin/minime-netd";
          Restart = "on-failure";
          RestartSec = 5;
          NoNewPrivileges = true;
        };
      };
      minime-asrd = {
        description = "MinIME 离线语音（本地识别，不联网）";
        requires = [ "minime-asrd.socket" ];
        after = [
          "graphical-session.target"
          "pipewire.service"
        ];
        serviceConfig = {
          ExecStart = "${pkgs.minime}/bin/minime-asrd";
          Restart = "on-failure";
          RestartSec = 5;
          NoNewPrivileges = true;
        };
      };
    };
    sockets.minime-asrd = {
      description = "MinIME 离线语音（按需启动）";
      listenStreams = [ "%t/minime-asrd.sock" ];
      wantedBy = [ "sockets.target" ];
      socketConfig.SocketMode = "0600";
    };
  };
}
