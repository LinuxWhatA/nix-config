# 接线（wiring）：扫描目录生成 flake outputs，并把低层模块收集到顶层 config 的
# nixosModules / homeModules 选项（dendritic 装配点，主机从 config 引用）。
#
# scanTree 借鉴 denful/import-tree：递归 + 结构保留，目录 → 嵌套 attrset，default.nix 即键
# "default"；嵌套结构天然无同名冲突（如 cli/packages.nix 与 gui/packages.nix 分属不同键）。
# 各目录 → output 的完整映射是仓库级约定，见 AGENTS.md「接线机制」，不在此重复以免两处漂移。
{
  self,
  inputs,
  config,
  lib,
  ...
}:
let
  specialArgs = {
    flake = { inherit self inputs config; };
  };

  homeCommon = { config, lib, ... }: {
    home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  };

  mkNixosSystem =
    mod:
    inputs.nixpkgs.lib.nixosSystem {
      inherit specialArgs;
      modules = [
        mod
        inputs.home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            extraSpecialArgs = specialArgs;
            sharedModules = [ homeCommon ];
          };
        }
      ];
    };

  # 一层扫描：顶层 .nix 文件，或含 default.nix 的目录。
  # 同名键会让 listToAttrs 静默保留首项（attrNames 排序下目录键先出现、文件被丢），
  # 故先把候选键判重，冲突时响亮失败而不是少一个模块。
  scan =
    dir: f:
    if builtins.pathExists dir then
      let
        names = builtins.attrNames (builtins.readDir dir);
        picked = lib.filter (
          name: lib.hasSuffix ".nix" name || builtins.pathExists "${dir}/${name}/default.nix"
        ) names;
        keys = map (name: lib.removeSuffix ".nix" name) picked;
      in
      assert lib.assertMsg (
        keys == lib.unique keys
      ) "同名文件与目录争抢同一个键：${toString dir} -> ${toString picked}";
      lib.listToAttrs (
        lib.concatMap (
          name:
          lib.optionals (lib.hasSuffix ".nix" name || builtins.pathExists "${dir}/${name}/default.nix") [
            (lib.nameValuePair (lib.removeSuffix ".nix" name) (f "${dir}/${name}"))
          ]
        ) names
      )
    else
      { };

  # 递归导入目录树为嵌套 attrset（借鉴 denful/import-tree）：
  #   目录 → 子 attrset；.nix 文件 → 去后缀为键；default.nix 即键 "default"。
  # 结构保留、任意深度、无同名冲突（冲突由 clashesOf 拦截）。
  scanTree =
    dir: f:
    let
      clashesOf =
        entries:
        lib.filter (n: builtins.hasAttr (lib.removeSuffix ".nix" n) entries) (
          lib.filter (lib.hasSuffix ".nix") (lib.attrNames entries)
        );

      recurse =
        path:
        let
          entries = lib.filterAttrs (name: type: type == "directory" || lib.hasSuffix ".nix" name) (
            builtins.readDir path
          );
          clashes = clashesOf entries;
        in
        assert lib.assertMsg (clashes == [ ]) "同名文件与目录争抢同一个键：${toString path} -> ${toString clashes}";
        lib.mapAttrs' (
          name: type:
          if type == "directory" then
            lib.nameValuePair name (recurse "${path}/${name}")
          else
            lib.nameValuePair (lib.removeSuffix ".nix" name) (f "${path}/${name}")
        ) entries;
    in
    if builtins.pathExists dir then recurse dir else { };
in
{
  options = {
    nixosModules = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      default = { };
      description = "NixOS 模块树（目录 → 嵌套 attrset，default.nix 为 .default），主机经 flake.config.nixosModules.* 引用";
    };

    homeModules = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      default = { };
      description = "Home-manager 模块树（目录 → 嵌套 attrset），主机经 flake.config.homeModules.* 引用";
    };
  };

  config = {
    nixosModules = scanTree "${self}/modules/nixos" (fn: fn);
    homeModules = scanTree "${self}/modules/home" (fn: fn);

    flake = {
      nixosConfigurations = scan "${self}/hosts" mkNixosSystem;
      overlays = scan "${self}/overlays" (fn: import fn specialArgs);
    };
  };
}
