# WSLg 兼容层：让 greetd + 合成器在 WSLg 下能起图形会话。
#
# 须与 desktop.labwc 同时导入：本模块只给"已存在的 greetd 会话"补 vt 与 PAM 规则，
# greetd 本身由 labwc.nix 拉起。
#
# 这里放的是"机制"而非"这台机器"——与 WSL 的具体 .wslconfig、磁盘、Windows 版本无关，
# 换一台 WSL 主机同样需要。写在 host 里也能被 checks.host-baseline 读到（它读的是整份
# 求值结果），所以搬出来买的是另外两样：换 WSL 主机时可直接引用，以及进入 autowire
# 的模块树、host 文件只留机器差异。
#
# 只有 wsl 导入本模块（不进 desktop-host）：真机上 /tmp/.X11-unix 由 tmpfiles 正常建立，
# 不需要 remount，也不需要给 greetd 补 XDG_VTNR。
{ pkgs, lib, ... }:

{
  # WSLg 把 /tmp/.X11-unix 挂成只读 tmpfs 且不带 sticky bit（0777）：wlroots 的
  # Xwayland 因 "sticky bit not set" 拒绝建 socket，而本桌面全走 X11 后端，故须重挂
  # rw 补 sticky，并赶在 tmpfiles-setup 之前（其 x11.conf 的 `D ... 1777` 只在可写时
  # chmod 才不报错）。普通服务默认 After=sysinit.target 会与 tmpfiles-setup 的
  # Before=sysinit.target 成排序环，故 DefaultDependencies=false 按 remount-fs 惯例排。
  systemd.services."fix-x11-socket-dir" = {
    description = "Make /tmp/.X11-unix writable with sticky bit for Xwayland";
    wantedBy = [ "sysinit.target" ];
    after = [ "local-fs.target" ];
    before = [
      "systemd-tmpfiles-setup.service"
      "greetd.service"
    ];
    unitConfig = {
      # 目录不存在说明 WSLg 未启用，跳过即可；再加挂载点判定，防目录存在但
      # 非 WSLg 挂载（残留普通目录）时 remount 失败把单元打红。
      ConditionPathIsDirectory = "/tmp/.X11-unix";
      ConditionPathIsMountPoint = "/tmp/.X11-unix";
      DefaultDependencies = false;
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # 不吞错误：失败时单元变红并进 journal，否则只剩下游 "cannot open display"
      ExecStart = "${pkgs.writeShellScript "fix-x11-socket-dir" ''
        set -eu
        ${pkgs.util-linux}/bin/mount -o remount,rw /tmp/.X11-unix
        ${pkgs.coreutils}/bin/chmod 1777 /tmp/.X11-unix
      ''}";
    };
  };

  # WSL 无可用 VT（nixos-wsl 关 console：vt_get_current 越界、vt_waitactive 报 ENXIO），
  # greetd 任一 Terminal 模式都拉不起会话，故 vt="none" 走 Stdin 跳过 tty/VT 等待；
  # 本机是图形 autologin，不依赖终端交互。
  services.greetd.settings.terminal.vt = lib.mkForce "none";

  # vt="none" 不设 XDG_VTNR，而 greetd 固定把会话记为 seat0 上的 greeter；logind 对
  # seat0 要求 VTNr 非 0（否则 CreateSession 回 InvalidParameter），故在 pam_systemd
  # 之前经 pam_env 注入 XDG_VTNR=1。
  environment.etc."pam/environment-greetd".text = ''
    XDG_VTNR DEFAULT=1
  '';

  # 只追加一条规则：nixpkgs 的 greetd 模块已用 useDefaultRules=false 定义 session 栈
  # （login include，order 10100），这里加 pam_env 并以 order=100 排到它之前即可；
  # 不必 mkForce 重建——重建要重复定义 login，还会屏蔽 nixpkgs 未来对规则栈的更新。
  security.pam.services.greetd.rules.session.greetd-env = {
    control = "required";
    modulePath = "${pkgs.pam}/lib/security/pam_env.so";
    order = 100;
    settings = {
      conffile = "/etc/pam/environment-greetd";
      readenv = 0;
    };
  };
}
