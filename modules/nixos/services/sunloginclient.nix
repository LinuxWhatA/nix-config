{ pkgs, ... }:

let
  pkg = pkgs.sunloginclient;
in
{
  # 上游二进制硬编码 /usr/local/awesun（stub 方案不修改二进制），
  # 用符号链接将其指向 store 内的应用树；/var/log/awesun 为日志目录
  systemd.tmpfiles.rules = [
    "L+ /usr/local/awesun - - - ${pkg}/opt/awesun"
    # 守护进程以 root 运行、日志只有它写；0700 避免其他本地用户枚举/读取会话日志
    # （tmpfiles 对目录的缺省 mode 是 0755，不显式收紧就是所有用户可枚举）
    "d /var/log/awesun 0700 root root -"
  ];

  systemd.services.sunloginclient = {
    description = "Sunlogin (向日葵) remote-control daemon";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkg}/opt/awesun/bin/awesun_daemon -m server -name awesun";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # 客户端二进制与守护进程在同一 store 树里，且本机单用户，故随守护进程装系统级；
  # 代价是进所有用户 PATH 与系统闭包——用户环境本身仍由 HM 接管
  environment.systemPackages = [ pkg ];
}
