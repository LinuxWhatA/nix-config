# 按 packages/ 目录白名单暴露 flake packages（`nix build .#<包名>`）。
{ self, ... }:
{
  perSystem =
    { pkgs, lib, ... }:
    let
      packageEntries = builtins.readDir "${self}/packages";
      # flake packages 的唯一来源是 packages/ 目录；overlay 里的辅助工具（cgroupRun、
      # proton-run 等）不是包，不能因为它们也是 derivation 就漏进 .#<name>。
      names = lib.filter (
        name:
        packageEntries.${name} == "directory" && builtins.pathExists "${self}/packages/${name}/default.nix"
      ) (builtins.attrNames packageEntries);
    in
    {
      packages = lib.filterAttrs (_: lib.isDerivation) (lib.getAttrs names pkgs);
    };
}
