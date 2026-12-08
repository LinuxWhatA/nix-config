# dsh-purge 社区版发布物是自带 dist 的 tgz，这里用 fetchurl 钉死版本与哈希。
#
# 动机：DSH 的 profile 里原本写的是 releases/latest/download/... 这种浮动 spec，
# 而 pnpm-lock.yaml 记的是当时那份文件的 sha512；上游一发版，latest 指向的字节就变了，
# 于是每次安装都在 ERR_PNPM_TARBALL_INTEGRITY 上退避重试 6 次、约 5.5 分钟后失败——
# 换任何插件升级都一样，因为每次都要重下整棵依赖树。钉死后 URL 与字节绑定，校验恒稳。
#
# 之所以能这么钉：市场对该包的版本查询本来就是 not-updatable（URL spec 不来自 registry），
# 钉成 file: 引用不损失任何市场能力；升级 = 改 version/hash 后 rebuild。
{ fetchurl, lib }:

fetchurl {
  # 只给 name、不给 pname/version：pnpm 靠 .tgz 后缀判定这是 tarball，而带 pname/version
  # 时 store 名会被拼成 dsh-purge-community-<ver>（后缀丢失），file: 引用会被当成目录。
  name = "dsh-purge-community-1.7.26.tgz";
  url = "https://github.com/kingcharleslzy-ai/dsh-purge/releases/download/v1.7.26/dsh-purge-community-1.7.26.tgz";
  hash = "sha256-pylI5L7EqEKMxkESu7guJcemAHvgbxctVRUyhK6fAX0=";

  meta = {
    description = "dsh-purge 社区版发布物（固定版本 tarball，供 DSH profile 以 file: 引用）";
    homepage = "https://github.com/kingcharleslzy-ai/dsh-purge";
    license = lib.licenses.mit;
    # 纯 JS 发布物，平台无关；不无谓限架构（历史上写死 x86_64-linux 是多余的）。
    platforms = lib.platforms.all;
  };
}
