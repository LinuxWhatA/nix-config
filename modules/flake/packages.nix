# 把 overlays/default.nix 里的包暴露为 flake packages（`nix build .#<包名>`）。
{ self, ... }:
{
  perSystem =
    { pkgs, lib, ... }:
    let
      # overlay 新增/覆盖的键：只借键名，值仍从已应用 overlay 的 pkgs 取。
      # 反过来对 pkgs 做 filterAttrs 会把全部 ~3 万个包都过一遍。
      names = builtins.attrNames (self.overlays.default pkgs pkgs);
    in
    {
      packages = lib.filterAttrs (_: lib.isDerivation) (lib.getAttrs names pkgs);
    };
}
