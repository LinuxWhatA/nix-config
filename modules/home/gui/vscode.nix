{
  pkgs,
  lib,
  flake,
  osConfig,
  ...
}:

{
  programs.vscode = {
    enable = true;
    profiles.default.extensions = with pkgs.vscode-extensions; [
      mkhl.direnv
      ms-python.python
      jnoortheen.nix-ide
      ms-python.black-formatter
      ms-ceintl.vscode-language-pack-zh-hans
    ];
  };

  # argv.json 与 settings.json 都由 VSCode 自己维护（运行时可能改写），故都走
  # mergeJson 注入默认值：用户/应用已有的键优先，文件保持可写，不被 store 软链顶掉。
  home.activation.vscodeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    pkgs.mergeJson ".vscode/argv.json" {
      "locale" = "zh-cn";
      "password-store" = "basic";
      "enable-crash-reporter" = false;
    }
    + pkgs.mergeJson ".config/Code/User/settings.json" {
      "update.mode" = "none";
      "editor.fontLigatures" = true;
      "window.commandCenter" = false;
      "chat.disableAIFeatures" = true;
      "window.titleBarStyle" = "custom";
      "files.autoGuessEncoding" = true;
      "extensions.autoCheckUpdates" = false;
      "editor.fontFamily" = "'FiraCode Nerd Font Mono'";
      "terminal.integrated.fontFamily" = "'MesloLGS NF'";
      "[nix]" = {
        "editor.tabSize" = 2;
      };
      "nix.serverPath" = "nixd";
      "nix.enableLanguageServer" = true;
      "nix.serverSettings" = {
        nixd = {
          formatting = {
            command = [ "nixfmt" ];
          };
          options = {
            nixos = {
              expr = ''(builtins.getFlake "${flake.inputs.self}").nixosConfigurations.${osConfig.networking.hostName}.options'';
            };
          };
        };
      };
    }
  );
}
