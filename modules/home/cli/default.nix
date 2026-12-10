{ lib, ... }:

{
  imports = map (fn: ./${fn}) (
    builtins.filter (fn: fn != "default.nix" && lib.hasSuffix ".nix" fn) (
      builtins.attrNames (builtins.readDir ./.)
    )
  );
}
