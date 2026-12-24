# MaxScript 格式化器：用 Rust 重写 atelierbump.language-maxscript 3.0.4 的 prettify 逻辑，
# 避免每次调用都启动 Node 与重新解析 ANTLR 语法树；命令行接口与旧版 mxs-format 保持一致。
# src/mxs_parser.rs 由 antlr-rust-codegen 0.34.0 生成；修改语法后只替换 parser（lexer 是手写的，
# 不使用生成的 mxs_lexer.rs）。crates.io 的 .crate 自带 Cargo.lock；用 --locked 安装会把 libc 固定在
# 0.2.186（无锁会撞 nix 0.30.1 的 POSIX_SPAWN_SETSID 类型），--bin 只编生成器，绕开 testrig。
# 仓库的 grammar/antlr-rust-codegen-0.34.0.Cargo.lock 是同一份锁文件的审计备份。
# rustpython-vm 链接需要 libffi；如下命令已在 rustc 1.99.1 / cargo 1.99.0 / gcc 16.2.0 下验证：
#   LIBS="$(nix build --no-link --print-out-paths 'nixpkgs#libffi^out')/lib"
#   nix shell nixpkgs#cargo nixpkgs#rustc nixpkgs#gcc nixpkgs#pkg-config -c sh -c \
#     "LIBRARY_PATH=$LIBS cargo install --locked antlr-rust-codegen --version 0.34.0 --bin antlr4-rust-gen --root /tmp/antlr-rust-bin"
# 生成器已验证与仓库内 mxs_parser.rs 逐字节一致；重生成后：
#   antlr4-rust-gen grammar/mxsLexer.g4 grammar/mxsParser.g4 \
#     --lib grammar --out-dir /tmp/mxs-gen --sem-unknown hook
#   cp /tmp/mxs-gen/mxs_parser.rs src/mxs_parser.rs
{
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "mxs-format";
  version = "3.0.4";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./LICENSE
      ./src
      ./grammar
    ];
  };

  cargoLock.lockFile = ./Cargo.lock;

  meta = {
    description = "MaxScript formatter compatible with atelierbump.language-maxscript prettify output";
    homepage = "https://github.com/HAG87/vscode-maxscript-lsp";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
    mainProgram = "mxs-format";
  };
}
