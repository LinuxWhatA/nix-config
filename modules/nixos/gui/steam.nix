# 默认开、但主机一行可关：开关沿用上游 programs.steam.enable（mkDefault 只补默认值）。
# gamemode/gamescope/steam-hardware 与 gamemode 用户组只服务 Steam 会话，故随它开关。
#
# 这些项在 mkIf 里写普通值而非 mkDefault：nixpkgs 的 steam 模块自己已把
# programs.gamescope.enable 用 mkDefault 挂在 gamescopeSession 上，再叠一个 mkDefault
# 就是同优先级冲突（求值直接报错），而普通值（100）能正常压过它（1000）。
{
  flake,
  config,
  lib,
  pkgs,
  ...
}:

{
  programs = {
    steam = lib.mkMerge [
      { enable = lib.mkDefault true; }
      (lib.mkIf config.programs.steam.enable {
        remotePlay.openFirewall = false;
        dedicatedServer.openFirewall = false;

        extraCompatPackages = [ pkgs.proton-ge-bin ];
      })
    ];

    gamemode.enable = lib.mkIf config.programs.steam.enable true;
    gamescope.enable = lib.mkIf config.programs.steam.enable true;
  };

  hardware.steam-hardware.enable = lib.mkIf config.programs.steam.enable true;

  users.users.${flake.config.me.username}.extraGroups = lib.mkIf config.programs.steam.enable [
    "gamemode"
  ];
}
