# 3ds Max 线框档缩放后对象消失 —— 已修复

> 环境：3ds Max 2026（Wine 11 + 本仓 `packages/wine-3dsmax`，RADV，KWin Wayland）
> 状态：**已修复**。根因是 DXVK 3.x 的回归；本仓把该包固定的 DXVK 降到 2.7.1 后问题消失。
> 这份文档只留结论、修复方式、回归验证和几个会骗人的坑。排查过程已删——需要考古看 git 历史。

---

## 1. 症状与最小复现

线框档（F3）下**滚轮缩放一档**，视口里的对象立刻消失，且不可逆：缩回原样、按 `Z` 缩放到全部、
再点选都不恢复。明暗档不受影响（缩放只是正常变大变小）。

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

---

## 2. 修复：把 DXVK 固定到 2.7.1

`overlays/default.nix` 里：

- 新增 `dxvk-wine-3dsmax`（2.7.1，官方 release 的预编译包，`outputs = [ "out" "bin" ]`，
  按包内约定摆好 `x64/`、`x32/`）；
- 自动注入 `packages/*` 的那层 map 经 `packageArgs` 查表，只给 `wine-3dsmax` 传它，**其它包不受影响**。

`packages/wine-3dsmax/default.nix` 的 DXVK 接线不用动——它只从 `${dxvk.bin}` 取两处：
`x64/*.dll` 装进 `dxvk/x64/`、`x32/*.dll` 装进 `dxvk/x86/`（换版只需满足同一个 `.bin` 输出约定）。

为什么要固定而不是跟着 nixpkgs 走：3.x 在这个应用的线框档上是回归版本，跟着升级就会复发，
而且复发的表现（"对象不画了"）会把人重新引向 Max 内部，白烧几天。

为什么不直接用 nixpkgs 的 `dxvk_2`（版本恰好也是 2.7.1）：它要从源码交叉编译，glslang /
spirv-tools 一整套依赖得现编（`nix build --dry-run` 会拉出一长串）；官方 release 包已经编好，
锁住 sha256 就是这个版本，代价只是 hash 要手维护。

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

还有一条**测量方法上的坑**：`viewport.getViewportDib()` / `forceCompleteRedraw()` 会自己触发一次重渲染，
拿它们判定 PASS/FAIL 永远"正常"，真正的失败只出现在**真实鼠标交互**路径上。

关键线索（未继续追）：3ds Max 在交互导航时会切到 **1102×611 的半分辨率"快速面"**，而脚本重绘走的是全分辨率
路径——两者在 DXVK 3.x 下的差别就是后续要查的地方（3.x 重写了渲染通道与交换链呈现，`dxvk_context.cpp`
两个版本间有 6000+ 行差异）。

## 3. 升级 DXVK 时的回归验证（必做）

1. 把 `overlays/default.nix` 里 `packageArgs.wine-3dsmax.dxvk` 换回 `prev.dxvk`，或改
   `dxvk-wine-3dsmax` 的 `version` / `url` / `hash`；**别换 `dxvk_2`**（同为 2.7.1）——它只有
   `out` 输出、也没有 `x64/`、`x32/` 那层布局，会在 `${dxvk.bin}` 处直接求值失败；
2. `nix build .#wine-3dsmax`，把 `$out/share/wine-3dsmax/dxvk/x64/*.dll` 覆盖进
   `~/.wine-3dsmax/drive_c/windows/system32/`，`dxvk/x86/*.dll` 覆盖进 `drive_c/windows/syswow64/`
   （3ds Max 是 64 位，只换 x64 也能出结论；但两个目录版本不一致时，别拿它判断"版本有没有换成功"）；
3. 开 Max，**透视视角**下建个红盒子，切线框档，真实滚轮动一档；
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
8. **插桩 DLL 用完必须还原**：`system32/d3d11.dll` 正常版（2.7.1）md5 为
   `ec517015151127c6c9c86cd80854b07e`，`dxgi.dll` 为 `c47ee4f4e04d39ff250b88763466fcc6`。
9. **别把诊断脚本留在 `scripts/startup/`**：`delete objects` 之类会在每次启动重跑，是最强的假阳性来源。
10. **插桩要判空**：在 `CopyResource` / `CopySubresourceRegion` 里直接 `GetImage()->handle()`
    曾把 Max 打崩（弹"程序错误"）。
11. 安装目录在构建期就统一成 2026：`postPatch` 里对 `scripts/` 全局替换 `3ds Max 2027` →
    `3ds Max 2026`、`-2027-wine` → `-2026-wine`（目录、MSI 的 `INSTALLDIR`、桌面项 `EXE`/`Name`/
    文件名、几处 media 报错文案），`run-3dsmax.sh` 的 `cd` 另加了 `|| exit 1`。prefix 里不再需要
    给 `3ds Max 2027` 建软链。授权身份（`--pk/--pv`、`ADLM_PRODKEY`）仍是上游的 2027 键
    `128S1`，没有跟着目录改。

---

## 5. 已经确认走不通的路（省得重试）

- **ptrace 附着**：`kernel.yama.ptrace_scope=1` 且无 root，`gdb -p` 直接失败；
  `winedbg --gdb` 会自己拉起 gdb，nohup 下不可交互。
- **RenderDoc**：Vulkan 图层能注册也能加载（`renderdoccmd vulkanlayer --register --user`），
  但抓帧拿不到——`renderdoccmd capture` 的注入在 Wine 下失败（Wine 清 `LD_PRELOAD`），
  图层单独存在时 F12 也不触发。
- **Wine 调试通道**：`WINEDEBUG=+message` / `+relay` 都在 127360 字节处停止输出（Max 关掉了调试句柄）。
- **自建 DXVK 插桩**（逐条绘制 / RTV / VkImage / 拷贝 / present / 调用栈）能跑通，
  但它看到的是**回归的表象**，不要再据此往 Max 内部推。

---

## 6. 仍可用的两条调试手段

1. **DXVK 插桩**：`RtlCaptureStackBackTrace` 抓调用栈（含 `3dsmax.exe` 的真实 RVA，
   基址 `0x140000000`），再 `objdump -d --start-address=<base+RVA>` 离线反汇编；
   不需要 ptrace，也不会崩。手工交叉编译 DXVK 的步骤见 git 历史里上一版附录。
2. **替换 DLL 做 A/B**：把候选 DXVK 版本的 `x64/*.dll` 直接覆盖进 `system32/`（`x86/*.dll` 进
   `syswow64/`），用第 3 节的判据跑一遍。这次定案就是这么定出来的。
