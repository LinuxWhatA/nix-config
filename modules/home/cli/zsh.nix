# 默认 shell（users.defaultUserShell）属系统用户属性，由 NixOS 层设置；此处只配 shell 增强与 starship
{ pkgs, lib, ... }:

{
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    historySubstringSearch = {
      enable = true;
      searchUpKey = "$terminfo[kcuu1]";
      searchDownKey = "$terminfo[kcud1]";
    };
    # ED 3 只清回滚，ED 2 才清屏；kitty 的 clear 是 \E[H\E[2J，别名两者都发。
    shellAliases.clear = "printf '\\e[H\\e[2J\\e[3J'";
    setOptions = [
      "HIST_IGNORE_ALL_DUPS"
      "SHARE_HISTORY"
      "HIST_FCNTL_LOCK"
    ];
    initContent = lib.mkOrder 1000 ''
      # Linux TTY / dumb / Windows Terminal 回退纯文本符号预设
      # WT_SESSION 为 Windows Terminal 官方环境变量，经 WSLENV 传入 WSL
      if [[ "$TERM" == linux || "$TERM" == dumb || -n "$WT_SESSION" ]]; then
        export STARSHIP_CONFIG=${pkgs.starship}/share/starship/presets/plain-text-symbols.toml
      fi
    '';
  };

  programs.starship = {
    enable = true;
    presets = [ "nerd-font-symbols" ];
    settings = {
      add_newline = false;
      git_status.ignore_submodules = true;
    };
  };
}
