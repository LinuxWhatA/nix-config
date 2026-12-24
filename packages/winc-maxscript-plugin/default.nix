# Winc MaxScript 插件：从 VS Code 扩展 atelierbump.language-maxscript 3.0.4 移植的声明式插件。
# Winc 只扫描 ~/.config/winc/plugins，插件清单必须是普通文件，因此由 Home Manager 激活脚本复制。
{
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "winc-maxscript-plugin";
  version = "3.0.4";

  src = null;
  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    plugin="$out/share/winc/plugins/atelierbump.language-maxscript"
    install -Dm644 ${./plugin.json} "$plugin/plugin.json"
    install -Dm644 ${./syntaxes/maxscript.syntax} "$plugin/syntaxes/maxscript.syntax"
    install -Dm644 ${./snippets/maxscript.json} "$plugin/snippets/maxscript.json"
    install -Dm644 ${./README.md} "$plugin/README.md"
    install -Dm644 ${./LICENSE} "$plugin/LICENSE"
    runHook postInstall
  '';

  meta = {
    description = "Winc MaxScript language support plugin";
    homepage = "https://github.com/HAG87/vscode-maxscript-lsp";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
}
