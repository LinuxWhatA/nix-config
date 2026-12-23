# Top-level configuration for everything in this repo.
{
  lib,
  self,
  ...
}:
let
  userSubmodule = lib.types.submodule {
    options = {
      username = lib.mkOption {
        type = lib.types.str;
        description = "登录用户名，同时用于 Home-manager 托管与主机侧引用";
        example = "alice";
      };
      fullname = lib.mkOption {
        type = lib.types.str;
        description = "Git 提交者姓名";
        example = "Alice";
      };
      email = lib.mkOption {
        type = lib.types.str;
        description = "Git 提交者邮箱";
        example = "alice@example.com";
      };
      sshKey = lib.mkOption {
        type = lib.types.str;
        description = "SSH 公钥，用于 authorized_keys 与 nix.sshServe 的白名单";
        example = "ssh-ed25519 AAAA... alice@example.com";
      };
    };
  };
in
{
  imports = [
    ../../config.nix
  ];
  options = {
    me = lib.mkOption {
      type = userSubmodule;
      description = "当前用户身份数据（用户名、姓名、邮箱、SSH 公钥），由根 config.nix 提供";
    };

    # 数据源同在根 config.nix：flake 侧 nixConfig 与系统侧 nix.settings 取这一份
    nixSubstituters = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "二进制缓存列表；flake 侧 nixConfig 与系统侧 nix.settings 取这一份";
    };

    # 构造 pkgs 的公共参数：系统侧（base/nix.nix 的 nixpkgs）与 flake 侧（per-system.nix）
    # 都从这里取，否则两边各写一遍 overlays/allowUnfree，产物会与系统里装的分叉
    pkgsArgs = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      default = {
        overlays = builtins.attrValues self.overlays;
        config = {
          allowUnfree = true;
          # 迅雷的官方二进制仍链接 gtk2，而 nixpkgs 已把它标成 broken（计划 27.05 移除）；
          # 放行以免整机求值失败，待上游改用 gtk3 后删除
          problems.handlers."gtk+".broken = "warn";
        };
      };
      description = "构造 pkgs 的参数：系统侧（base/nix.nix 的 nixpkgs）与 flake 侧（per-system.nix）共用，避免两处产物分叉；键名即 nixpkgs import 参数（allowUnfree 等放 config 下，overlays 放 overlays 下），写错键要到 import nixpkgs 才报错";
      example = lib.literalExpression "{ config.allowUnfree = true; }";
    };
  };
}
