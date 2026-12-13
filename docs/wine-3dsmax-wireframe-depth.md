# 3ds Max 线框档缩放后对象消失 —— 已修复

> 环境：3ds Max 2026（Wine 12.0-rc1 + 本仓 `packages/wine-3dsmax`，RADV，KWin Wayland）
> 状态：**已修复**。回归由 DXVK 3.0 引入；根因见 §2.2（3.x 把 Max 边重建用到的第二条流输出条目丢了）。
> 本仓给 nixpkgs 的 `dxvk_3` 打了补丁（§2.3），线框档恢复正常。
> 这份文档只留结论、修复方式、回归验证和几个会骗人的坑。排查过程已删——需要考古看 git 历史。

---

## 1. 症状与最小复现

线框档（F3）下**滚轮缩放一档**，视口里的对象立刻消失，且不可逆：缩回原样、按 `Z` 缩放到全部、
再点选都不恢复。明暗档不受影响（缩放只是正常变大变小）。

触发条件是**视角变化**本身，不限于真实滚轮：脚本 `max zoomext sel all` 之后补一次真实点击同样复现。
坏状态下栅格与坐标轴照常绘制、视图也确实缩放了，只有对象的边画不出来（draw 照旧提交，吃的是空的流输出缓冲）；
明暗档在坏状态下仍能画出对象，
说明场景与剔除都没坏，坏的只是线框档那条边绘制路径。

**判据只认真实输入 + 真实截图**，不要用 MAXScript 的 `redrawViews()` / `completeRedraw()` 判断：
它们在 Wine 下多数时候不会真的落屏（`viewport.getViewportDib()` 也拿不到真实视口内容）。

| 步骤 | DXVK 3.1.1（红像素） | DXVK 2.7.1（红像素） |
| --- | --- | --- |
| 基准（点一下视口） | 8737 | 8737 |
| **滚轮向下一档** | **391（对象消失）** | **5366（只是变小）** |
| 再向下三档 | 391 | 1612 |
| 向上四档缩回 | 391（不恢复） | **8608（完整恢复）** |
| 暴力环绕 | 391 | 6977 |
| 按 `Z` 缩放到全部 | 391（回不来） | 6977 |

红盒的 `red` 像素数用固定颜色（`255,0,0`）统计即可，阈值取 ~3000 就能区分"有对象"与"只剩栅格"。

版本范围（同一判据实测）：2.7.1 正常；3.0、3.0.1、3.1、3.1.1、3.2、3.2.1 全部复现——引入点是 **3.0**，
不是 3.1 的增量呈现，也不是"3.x 渲染通道重写"这种泛化回归。

---

## 2. 修复：给 nixpkgs 的 dxvk_3 打流输出补丁

`overlays/default.nix` 里的 `dxvk-wine-3dsmax` 不是官方预编译包，而是打过补丁的 nixpkgs `dxvk_3`：

- 取 `prev.dxvk` 的 `passthru.dxvk32` / `dxvk64`（nixpkgs 已按 win32 线程模型调整过这两个交叉包集合），
  各 `overrideAttrs` 追加 `packages/wine-3dsmax/dxvk-xfb-entries.patch`（内容见 §2.3）；
- `buildCommand` 把两个交叉包的 `bin` 输出按 `x64/`、`x32/` 摆好，`outputs = [ "out" "bin" ]`
  仍满足 `packages/wine-3dsmax/default.nix` 的接线约定——那边只从 `${dxvk.bin}` 取
  `x64/*.dll` 装进 `dxvk/x64/`、`x32/*.dll` 装进 `dxvk/x86/`；
- 自动注入 `packages/*` 的那层 map 经 `packageArgs` 查表，只给 `wine-3dsmax` 传它，**其它包不受影响**。

代价是 DXVK 得从源码交叉编译两遍（x64 + x32），不能再吃官方 release 的预编译包；换来的是能跟着
nixpkgs 的 3.x 走，而不是永远钉在 2.7.1。

---

## 2.1 已经排除过的方向（别重复走）

早前会话里逐项试过、都不能解释问题，记下来免得重走：

| 假设 | 做法 | 结果 |
| --- | --- | --- |
| 背面剔除绕序 | 源码级给 LINE 模式强制 `cullMode=NONE` | 无效 |
| `polygonMode=LINE` 用在 line 拓扑上（违反 VUID-…-01507） | 按拓扑钳回 `FILL` | 无效 |
| 线光栅化模式 | 强制 `VK_LINE_RASTERIZATION_MODE_DEFAULT` | 无效 |
| MSAA / 居中采样点 | `dxvk.conf` 里 `d3d11.disableMsaa = True` | 无效 |
| 遮挡查询误报 | 把查询结果一律改成"完全可见" | 无效 |
| 自适应降级 | 视口配置里关降级 / "永不降级选定对象" | 无效（且降级默认是关的） |
| `GetFrameStatistics` 算出的 FPS=0 | 追这段代码 | 未成立 |
| tearFree / 脏区重绘 | 开关 A/B | 无效 |
| 驱动（Mesa） | 升到 git master 自建 RADV | 无效 |
| 3.1 的 DXGI 增量呈现（dirty rect） | 3.0 无此实现却已复现；上游 #5919 的修复在 3.2，3.2.1 仍复现 | 排除 |
| 3.0 的描述符堆 / 隐式 resolve / 统一图像布局 | `DXVK_CONFIG` 三项全关（绑定模型退回 `Descriptor buffer`） | 无效 |
| 只有交互"快速面"才触发 | 脚本 `zoomall` + 真实点击同样复现 | 排除 |
| 绑定模型（heap vs buffer） | 旧驱动下 `Descriptor buffer` 复现、当前驱动下 `Descriptor heap` 复现 | 与回归无关 |
| 3.x 的磁盘 IR 着色器缓存 | `DXVK_SHADER_DUMP_PATH` 一设就自动关缓存 | 无效（回归依旧） |
| 着色器 SPIR-V 缺 Xfb 装饰 | dump 出 16 个 `xfb.*.spv` 逐个 `spirv-dis` 反汇编 | 装饰、`ExecutionMode Xfb`、`TransformFeedback` 能力都齐 |
| XFB 没真的下发 | 在 `dxvk_context.cpp` / `dxvk_graphics.cpp` 里记管线标志、缓冲绑定、begin/end | 三样都正常 |

还有一条**测量方法上的坑**：`viewport.getViewportDib()` / `forceCompleteRedraw()` 会自己触发一次重渲染，
拿它们判定 PASS/FAIL 永远"正常"，真正的失败只出现在**真实鼠标交互**路径上。

半分辨率"快速面"（交互导航时的 1102×611）不是必要条件：脚本缩放走全分辨率路径同样复现。

---

## 2.2 根因：Max 用「几何着色器 + 流输出」重建边，3.x 把同一语义上的第二条流输出条目丢了

线框档下对象的边不是 CPU 端算好的：视角变化后 Max 在 GPU 上用三段「几何着色器 + 流输出」
（GS + stream output）管线重建边几何，再用 `D3D11_QUERY_SO_STATISTICS` 读回写了多少图元。

| 阶段 | 提交内容 | 流输出目标 |
| --- | --- | --- |
| 1 | `draw POINT n=24`（VS + GS-SO，无像素着色器） | 288 字节 + 96 字节 |
| 2 | `drawidx TRILIST n=36`（VS + GS-SO，无像素着色器） | 144 字节（索引）+ **48 字节（每图元标志）** |
| 3 | `drawidx TRILIST n=36`（VS + GS-SO，`Begin` / `End` 包住） | 288 字节 |

第 2 段那个 GS 的流输出声明有两条，落在**同一个语义**上：

| 条目 | 语义 | 流 | 缓冲 | 组件 |
| --- | --- | --- | --- | --- |
| 0 | `Texcoord[0]` | 0 | 0（步长 12） | 0–2 |
| 1 | `Texcoord[0]` | 0 | 1（步长 4） | 3 |

3.x 的 dxbc-spirv 在 `LowerIoPass::emitXfbForOutput` 里按输出声明找条目，`findXfbEntry` 命中
第一条就返回，**第二条被静默丢掉**：编译出来的着色器只有缓冲 0 的 XFB 输出（`Location 0` 的
`Component 0/1/2`），元数据 `xfbStrides` 是 `[12, 0]`。那个 48 字节的标志缓冲因此永远没人写。

第 3 段的 GS 把它当 `t0`（`R32_SINT` × 12）读，按 `PrimitiveId` 取每图元标志（bit 8 直接
`return`，bit 0/1/2 决定 emit 几个点）。标志全是 0 就一个图元都不 emit，`SO_STATISTICS` 读回
0/0，Max 于是不再把索引缓冲拷回 staging，而是直接拿流输出缓冲画——缓冲里没有边，对象就没了；
此后每次缩放、按 `Z`、点选都重走同一条拿不到边的路径，所以不可逆。栅格与坐标轴不走这条管线，
所以照常画。

帧末把缓冲拷到 staging 读回的对照：

| | 2.7.1 / 修复后的 3.1.1 | 未修的 3.1.1 |
| --- | --- | --- |
| 48 字节标志缓冲 | `03020000 03020000 …`（标志位有值） | 全 0 |
| `SO_STATISTICS` | `NumPrimitivesWritten=12`、`PrimitivesStorageNeeded=12` | 两个都是 0 |
| 之后的 staging 读回 | `CopyResource`（288 字节 SO 索引缓冲 → staging）+ `Map(READ)` | 没有 |
| 最后那条边 draw | `drawidx LINELIST n=24`（12 条边） | `drawidx TRILIST n=36`（没有可画的边） |

DXVK 侧的下发本身是齐的：管线带 `HasTransformFeedback`，三段各自的 XFB 绑定（偏移/长度）都对，
每段 draw 前后 `vkCmdBeginTransformFeedback` / `End` 成对，着色器的 SPIR-V 里 `XfbBuffer` /
`XfbStride` / `Offset`、`ExecutionMode Xfb`、`TransformFeedback` 能力一样不缺——所以别再去查流输出
本身。Max 侧也没有「决定不画」：`Draw` / `DrawIndexed` / `DrawInstanced` / `DrawIndexedInstanced`
的零计数调用两版都没有，`DrawAuto` 与两种间接绘制两版都没走过。

已排除：类链接（Max 建着色器时**一律**带 `ID3D11ClassLinkage`（208/208），但**从不**调用
`CreateClassInstance` / `GetClassInstance`，`SetShader` 也从未带过类实例；把 3.1.1 改成创建着色器时
忽略类链接后回归依旧）；3.x 的磁盘 IR 着色器缓存（`DXVK_SHADER_DUMP_PATH` 一设就自动关缓存，
回归依旧）。

## 2.3 3.x 上的修复（已在 3.1.1 上验证）

补丁落在 `subprojects/dxbc-spirv/ir/passes/ir_pass_lower_io.cpp`：把 `emitXfbForOutput` 里
「按输出声明找第一条匹配条目」改成「遍历所有匹配的条目」，每条各自建 XFB 输出并重定向 store：

```diff
-  auto entry = findXfbEntry(entryCount, entries, output);
-  if (!entry)
-    return true;
+  auto outputInfo = IoMap::getEntryForOp(ShaderStage::eGeometry, *output);
+  auto outputType = output->getType();
+  auto outputStream = getStreamForIoVariable(*output);
+
+  for (size_t i = 0u; i < entryCount; i++) {
+    const IoXfbInfo* entry = &entries[i];
+
+    if (entry->stream != outputStream)
+      continue;
+
+    auto ioVariable = getSemanticInfo(entry->semanticName.c_str(),
+      entry->semanticIndex, IoSemanticType::eOutput, entry->stream);
+
+    if (!ioVariable || ioVariable->getType() != outputInfo.getType())
+      continue;
+
+    bool match = (outputInfo.getType() == IoEntryType::eBuiltIn)
+      ? (outputInfo.getBuiltIn() == ioVariable->getBuiltIn())
+      : (outputInfo.getLocationIndex() == ioVariable->getLocationIndex());
+
+    if (!match || !(outputInfo.getComponentMask() & ioVariable->getComponentMask()))
+      continue;
+
     /* 原来的逐组件循环原样搬进循环体，entry 改成指针解引用 */
+  }
```

只打这一个补丁时 3.1.1 的判据与 2.7.1 一致：滚轮一档后红像素 4845 → 2791，`SO_STATISTICS`
读回 12/12，48 字节标志缓冲有值。验证只在 nixpkgs 的 `dxvk_3`（3.1.1）上做过；3.2.x 的
subproject 若有改动，要重新确认这段代码是否还在原样。

同一轮里还查出两个真 bug，本应用用不到（它那两条条目都在流 0），但同一条路径上的别的着色器会中招：

- `spirv/spirv_builder.cpp`：`Stream` 装饰只在 `isMultiStreamGs()` 为真时才发，而流掩码要等
  `eSetGsOutputPrimitive` 被处理到才赋值，输出声明却排在它前面——多流 GS 的 XFB 输出因此拿不到
  `Stream` 装饰（默认落到流 0）。修法是发指令前先把 IR 里的流掩码扫出来。
- `src/dxvk/dxvk_shader_ir.cpp`：IR 路径没把 `rasterizedStream` 写进着色器元数据（SPIR-V 那条路径
  有写），于是 XFB-only 的几何着色器拿不到 `rasterizerDiscardEnable`，也选不了光栅化流。

## 3. 升级 DXVK 时的回归验证（必做）

1. 升 DXVK 就是升 nixpkgs 里的 `dxvk_3`，`dxvk-wine-3dsmax` 只追加补丁、版本跟着走；补丁打不上
   会在构建期响亮失败（`patch` 找不到 hunk），那时按 §2.3 重新对一遍
   `subprojects/dxbc-spirv/ir/passes/ir_pass_lower_io.cpp`。要对照未打补丁的行为，把
   `overlays/default.nix` 里的 `withPatch` 换成 `pkg: pkg` 即可；
2. `nix build .#wine-3dsmax`，把 `$out/share/wine-3dsmax/dxvk/x64/*.dll` 覆盖进
   `~/.wine-3dsmax/drive_c/windows/system32/`，`dxvk/x86/*.dll` 覆盖进 `drive_c/windows/syswow64/`
   （3ds Max 是 64 位，只换 x64 也能出结论；但两个目录版本不一致时，别拿它判断"版本有没有换成功"）；
3. 开 Max，**透视视角**下建个红盒子，切线框档，真实滚轮动一档
   （或脚本 `max zoomext sel all` 之后补一次真实点击）；
4. 判定：对象仍可见（只是变大变小）= 正常；掉到只剩栅格且 `Z` 也救不回 = 回归复现。

注意别在**相机视角**做暴力环绕来测——那样对象会真的跑出视野，和本 bug 混在一起。

---

## 4. 会骗人的坑（按踩到频率排序）

1. **截图经常是旧帧**。Max 事件驱动、空闲不 present，屏幕可能停在几分钟前的画面。
   判断"对象在不在"要用真实截图，但**先做一次会触发重绘的输入**（点一下视口），别拿静止屏幕下结论。
   抓屏只认 `spectacle -b -n -f`：`ffmpeg -f x11grab` 录到纯黑（KWin 把 XWayland 窗口合成到别处）。
2. **`Z`（缩放到全部）是必需的对照**。没有它，就无法区分"对象没画"和"对象跑出视野"。
3. **欢迎屏必须关**：`[WelcomeScreen] ShowAtStartupExt=0`。开着时视口被白底 QtWebEngine 面板盖住、
   还弹 `QtWebEngineProcess.exe 程序错误`，亮度与"画面不动"这类结论全部作废。
   改之前先记住 `3dsMax.ini` 是 **UTF-16LE + CRLF**：`sed` 直接改会把文件写坏，用 `iconv` 转
   UTF-8 改完再转回，或 Python 按 `utf-16-le` 读写并保留 CRLF。
4. **XTest 坐标要 ×4/7**：面板 2560×1600、KWin scale 1.75，`mousemove 300 300` 实际落在 `525,525`。
5. **键盘 `C` / `P` 不一定切视角**：焦点不在视口时无效。要确定性切换用
   `viewport.setCamera` / `viewport.setCamera undefined`，切完核对视口标签（`[透视]` / `[Camera001]`）。
6. **Wine 11 默认走 Wayland 驱动**，窗口不是 X11 窗口，`xdotool` / `wmctrl` 完全看不到。
   输入自动化必须 `env -u WAYLAND_DISPLAY wine-3dsmax run` 强制 X11。
7. **`VK_LAYER_MESA_screenshot` 会连 present 与输入一起杀掉**，用它抓的帧和据此得出的结论全部作废。
8. **插桩 DLL 用完必须还原**：`system32/d3d11.dll` 正常版（本仓打过补丁的 3.1.1）md5 为
   `3991f675d398b097e7ddcb0b58d1d537`，`dxgi.dll` 为 `20c3a249ce42d8b8bb5aba0fbb9fe875`；
   `syswow64/` 那份分别是 `352639d7f4edff3d06b7443e2b663e82` 与
   `c3ce24c461eb1653713d94cd78de7ca8`。升过 DXVK 这些值会变，按 `nix build .#wine-3dsmax`
   的产物重算。
9. **别把诊断脚本留在 `scripts/startup/`**：`delete objects` 之类会在每次启动重跑，是最强的假阳性来源。
10. **插桩要判空**：在 `CopyResource` / `CopySubresourceRegion` 里直接 `GetImage()->handle()`
    曾把 Max 打崩（弹"程序错误"）。
11. 安装目录在构建期就统一成 2026：`postPatch` 里对 `scripts/` 全局替换 `3ds Max 2027` →
    `3ds Max 2026`、`-2027-wine` → `-2026-wine`（目录、MSI 的 `INSTALLDIR`、桌面项 `EXE`/`Name`/
    文件名、几处 media 报错文案），`run-3dsmax.sh` 的 `cd` 另加了 `|| exit 1`。prefix 里不再需要
    给 `3ds Max 2027` 建软链。授权身份（`--pk/--pv`、`ADLM_PRODKEY`）仍是上游的 2027 键
    `128S1`，没有跟着目录改。
12. **启动脚本目录跟着界面语言走**：中文界面下 Max 读的是
    `AppData/Local/Autodesk/3dsMax/2026 - 64bit/CHS/scripts/startup`，不是 `ENU`。
    诊断脚本放错目录就根本不会执行，表现是「等不到 READY」，很容易误判成 Max 没起来。
13. **别用管道跑插桩脚本**（`./run.sh | tail`）：Max 的进程树会继承管道写端，脚本早就退出了，
    调用方还在等 EOF，看起来像脚本卡死。脚本输出直接重定向到文件。
14. **D3D11 层日志和 DXVK 内部探针不在同一条时间线上**：D3D11 的调用是先录进命令流再执行的，
    内部探针那几行会晚于对应的 D3D11 行出现（触发帧的 draw 在前，它的管线创建与 XFB 绑定在后）。
    别按行号硬对齐，按「全量日志里一共出现了几对 begin/end、几行绑定」去核对。

---

## 5. 已经确认走不通的路（省得重试）

- **ptrace 附着**：`kernel.yama.ptrace_scope=1` 且无 root，`gdb -p` 直接失败；
  `winedbg --gdb` 会自己拉起 gdb，nohup 下不可交互。
- **RenderDoc**：Vulkan 图层能注册也能加载（`renderdoccmd vulkanlayer --register --user`），
  但抓帧拿不到——`renderdoccmd capture` 的注入在 Wine 下失败（Wine 清 `LD_PRELOAD`），
  图层单独存在时 F12 也不触发。
- **Wine 调试通道**：`WINEDEBUG=+message` / `+relay` 都在 127360 字节处停止输出（Max 关掉了调试句柄）。
- **自建 DXVK 插桩**能跑通，而且是定案手段（见 §2.2、§6）；但它只能证明"Max 提交了什么、DXVK 画了什么"，
  不要据此反推 Max 内部状态。

---

## 6. 仍可用的两条调试手段

1. **替换 DLL 做 A/B**：把候选 DXVK 版本的 `x64/*.dll` 直接覆盖进 `system32/`（`x86/*.dll` 进
   `syswow64/`），用第 3 节的判据跑一遍。版本二分就是这么定出来的。
2. **带日志的 DXVK 插桩**（定案靠的是它）：在 `d3d11_context.cpp` 的 `BatchDraw` /
   `BatchDrawIndexed` 里把 `kind / 拓扑 / 顶点数 / 实例数 / RTV / DSV / VS / PS / GS / VB / 视口 / 裁剪`
   逐条写进 `DXVK_WF_LOG` 指定的文件；再在 `d3d11_context.cpp` / `d3d11_context_imm.cpp` /
   `d3d11_device.cpp` 里补上公共 draw 入口的原始计数（零计数单独记）、`SOSetTargets`、
   `CopyResource` / `CopySubresourceRegion` / `CopyStructureCount`、`Map`（只记读回与失败，连映射后
   前 16 字节）、查询 `Begin` / `End` / `GetData`（带类型、HRESULT 与读回数据）、`CreateQuery`。
   用偏移切出「触发前后」的增量做签名对比——两个版本一比就知道 Max 改走了哪条路径、读回了什么。
   构建走 nix 交叉包（`pkgsCross.mingw-msvcrt-x86_64.dxvk_3` / `dxvk_2`）加补丁，别在外层 `dxvk` 上
   `overrideAttrs`（那只是外壳，补丁进不到实际编译）。需要调用栈时再叠 `RtlCaptureStackBackTrace`
   （`3dsmax.exe` 基址 `0x140000000`）+ 离线反汇编。
   要判断「DXVK 自己有没有做对」得再往 `dxvk_context.cpp` / `dxvk_graphics.cpp` 里插探针（管线是否带
   `HasTransformFeedback`、XFB 缓冲绑定的偏移/长度/步长、`begin` / `end` 是否成对）；要判断「着色器
   本身对不对」用 `DXVK_SHADER_DUMP_PATH` 把 `.spv` 落盘后 `spirv-dis` 反汇编——它同时会自动关掉
   3.x 的磁盘 IR 缓存，等于顺带做一次缓存 A/B。
