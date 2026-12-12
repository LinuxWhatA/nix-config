# Git 配置
{ flake, ... }:

{
  programs.git = {
    enable = true;
    ignores = [
      "*~"
      "*.swp"
    ];
    settings = {
      user = {
        name = flake.config.me.fullname;
        email = flake.config.me.email;
      };
      # 新仓库默认分支跟随本仓的 master 约定，避免默认分支名与约定分叉
      init.defaultBranch = "master";
      pull.rebase = true;
      push.autoSetupRemote = true;
      # 冲突解法记入 .git/rr-cache，同一处冲突再遇时自动复用
      rerere.enabled = true;
      diff.algorithm = "histogram";
      alias = {
        st = "status";
        co = "checkout";
        br = "branch";
        lg = "log --oneline --graph --decorate";
      };
    };
  };
}
