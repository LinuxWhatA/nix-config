# 接线（wiring）：扫描目录生成 flake outputs，并把低层模块收集到顶层 config 的
# nixosModules / homeModules（dendritic 风格的 config 模块树装配点，主机从 config 引用；不是 Dendritic 单 class）。
# 约定：hosts/<host>/default.nix -> nixosConfigurations.<host>；modules/{nixos,home}/... ->
# nixosModules/homeModules 嵌套树（default.nix 为 .default）；overlays/<name>.nix -> overlays.<name>；
# packages/<name>/default.nix 由 packages.nix 按 packages/ 目录暴露，不在这里生成。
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

  # 一层扫描（overlays）：顶层 .nix 文件或含 default.nix 的目录，键为去掉 .nix 后缀的名字。
  # 同名键会让 listToAttrs 静默保留首项（attrNames 排序下目录键先出现、文件被丢），
  # 故先把候选算成一份，判重后再按同一份清单生成——冲突时响亮失败而不是少一个模块。
  scanFlat =
    dir: f:
    if builtins.pathExists dir then
      let
        stem = name: lib.removeSuffix ".nix" name;
        candidates = lib.filter (
          name: lib.hasSuffix ".nix" name || builtins.pathExists "${dir}/${name}/default.nix"
        ) (builtins.attrNames (builtins.readDir dir));
        keys = map stem candidates;
      in
      assert lib.assertMsg (
        keys == lib.unique keys
      ) "同名文件与目录争抢同一个键：${toString dir} -> ${toString candidates}";
      lib.listToAttrs (map (name: lib.nameValuePair (stem name) (f "${dir}/${name}")) candidates)
    else
      { };

  # hosts 只收目录：主机目录必含 default.nix，单文件不会被静默当成一台主机。
  # overlays 允许单文件 overlay，故那边仍用 scanFlat。
  scanHosts =
    dir: f:
    if builtins.pathExists dir then
      lib.listToAttrs (
        map (name: lib.nameValuePair name (f "${dir}/${name}")) (
          lib.filter (name: builtins.pathExists "${dir}/${name}/default.nix") (
            builtins.attrNames (builtins.readDir dir)
          )
        )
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

  # 模块树只需要「路径 → 模块」，叶子函数即恒等
  moduleTree = dir: scanTree dir lib.id;
in
{
  options = {
    nixosModules = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      default = { };
      description = "NixOS 模块树（目录 → 嵌套 attrset，default.nix 为 .default），主机经 flake.config.nixosModules.* 引用；独占语义：同一键只允许一个定义，拼错键会在引用处报 missing attribute 而不是静默忽略";
    };

    homeModules = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      default = { };
      description = "Home-manager 模块树（目录 → 嵌套 attrset），主机经 flake.config.homeModules.* 引用；独占语义同 nixosModules";
    };
  };

  config = {
    nixosModules = moduleTree "${self}/modules/nixos";
    homeModules = moduleTree "${self}/modules/home";

    flake = {
      nixosConfigurations = scanHosts "${self}/hosts" mkNixosSystem;
      overlays = scanFlat "${self}/overlays" (fn: import fn specialArgs);
    };
  };
}
