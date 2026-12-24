# Language MaxScript

由 VS Code 扩展 `atelierbump.language-maxscript` 3.0.4 移植的 Winc 插件，为 Autodesk 3ds Max MaxScript 提供语言支持。

## 内容

- 识别 `.ms`、`.mcr` 文件，使用内置语言标识 `maxscript`
- 语法高亮（`syntaxes/maxscript.syntax`）：关键字、内置函数、类型、常量、注释、字符串、数字、运算符与常用声明角色
- 13 个代码片段（`snippets/maxscript.json`）：循环、条件、函数、`struct`、`rollout`、`macroScript`、事件声明等
- 行注释 `--`、块注释 `/* */`，以及括号缩进和 `~` 选区包围
- 通过 PATH 中的 `mxs-format` 提供格式化（来自同仓 `packages/mxs-format`）

## 未移植

原扩展的 `out/extension.cjs` 与 `out/ExtensionHost.cjs` 依赖 VS Code 扩展宿主，提供补全、悬停、跳转、引用、重命名、压缩、任务定义与语义标记等功能。Winc v1 声明式插件不运行扩展代码，因此这些功能未包含在本插件中。
