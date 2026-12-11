{ lib, ... }:

let
  exclude = [
    "default.nix"
    "noctalia.nix"
  ];
in
{
  imports = map (fn: ./${fn}) (
    builtins.filter (fn: !builtins.elem fn exclude && lib.hasSuffix ".nix" fn) (
      builtins.attrNames (builtins.readDir ./.)
    )
  );
}
