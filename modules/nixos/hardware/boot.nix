# 实体机公共启动配置（naix/redmi 共用）
{ pkgs, lib, ... }:

{
  boot = {
    kernelPackages = pkgs.linuxPackages_zen;
    binfmt.emulatedSystems = [
      "aarch64-linux"
      "i686-linux"
    ];
    supportedFilesystems = [ "ntfs" ];
    kernel.sysctl = {
      "fs.inotify.max_user_watches" = 524288;
    };

    plymouth = {
      enable = true;
      theme = "550w";
      themePackages = [ pkgs.plymouth-550w-theme ];
    };
    loader.timeout = lib.mkDefault 3;
    # 社区 silent boot 配方：udev 只记错误级；并关掉控制台光标
    kernelParams = [
      "quiet"
      "plymouth.nolog"
      "udev.log_level=3"
      "vt.global_cursor_default=0"
      # s2idle 恢复期曾发生 rcu_sched_clock_irq 致命页错误，开启 panic 任务转储便于定位；
      # 7.3 起该参数已标记 deprecated（等价 panic_sys_info=tasks），但回退 LTS 内核时仍有效
      "panic_print=0x1"
    ];
    consoleLogLevel = 0;
  };
  # default_sched 必须出现在 scx.rustscheds 的 schedulers 里，否则模块断言直接失败；
  # bpfland 在该列表内且面向交互低延迟，桌面与笔记本都适用
  services.scx-loader = {
    enable = true;
    config.default_sched = "scx_bpfland";
  };

  # 缩短 systemd 默认超时（默认 90s），避免慢盘服务被误杀，社区常用 30s
  systemd.settings.Manager = {
    DefaultTimeoutStartSec = "30s";
    DefaultTimeoutStopSec = "30s";
  };
}
