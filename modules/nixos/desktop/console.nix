{ flake, lib, ... }:

{
  # tty 与图形会话必须登录同一用户。mkForce 的语义是压过别处的普通赋值（含上游默认），
  # 不会让竞争定义报错——别处误设在这里是静默的；兜底在 checks 的「免密入口一律落到 me」
  # 断言（它同时比较 getty/DM/greetd 三个入口）
  services.getty.autologinUser = lib.mkForce flake.config.me.username;
  console.font = "Lat2-Terminus16";
}
