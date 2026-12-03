# 3ds Max 线框档对象不显示 —— 排查交接

> 环境：3ds Max（Wine 11 + 本仓 `packages/wine-3dsmax` 的 DXVK 3.1.1，RADV，KWin Wayland + XWayland）
> 状态：**未修复**。已定位到"Max 自己不再提交对象绘制"，但那一步在 Max 二进制内部，
> 本仓能做的只有替代显示模式（§5）。
> 这份文档只保留**可复现的事实**与**会浪费你时间的坑**；过程中的试错不逐条记录。

**读之前先看 §7（测量方法学）和 §8（环境红线）**——这两节里的坑会直接产出错误结论或毁掉环境，
比结论本身更能省时间。

---

## 0. 三句话

1. **线框档做过一次导航（中键平移/转视角）之后，Max 不再提交"对象"那批绘制**：
   逐帧统计从 8 条掉到 0，栅格与视口浮层仍在；此后它也不再提交任何新帧，屏幕就停在最后那张"没有对象"的画面上。
2. **明暗档不受影响**；真实按一次 F3 能把明暗那一路叫回来，但线框仍然不画（切回线框依旧是空的）。
3. 因此这不是"呈现链路坏了"，而是**线框那条渲染路径在导航后被 Max 停用**。
   在 Max 内部改不动的前提下，唯一实测可用的方案是**明暗 + F4 边面**（§5）。

---

## 1. 现象：三种必须分开看的表现

| 编号 | 表现 | 触发 | 性质 |
| --- | --- | --- | --- |
| **A 停帧** | 屏幕不跟随内部状态：`cam.log` 里相机/FOV/渲染级别已经变了，屏幕还是上一次的画面 | 任何视口操作之后（Max 事件驱动，空闲不 present） | 假象，不是 bug |
| **B 线框不画对象** | 线框档下只剩栅格 + 左上角视口标签，红盒/青球都没有；此后连选中也不出现 | 相机视图 + 线框档 + **一次 MMB 拖拽**，或从明暗切回线框 | **真问题** |
| **C 明暗"发暗/像透明"** | 明暗档下对象只有边线、面几乎与背景同色（盒内亮度 57，背景 41~67），看起来"透明" | 用户实机报告，未能在受控环境复现 | **未定论**（§1.1） |

A 与 B 会叠在一起：先出 B 的坏帧，再被 A 冻住，主观感受就是"转动视角后对象消失、再也回不来"。

**判据只认两样：真实屏幕截图 + present 计数对账**。截图没变既可能是没渲染，也可能是没 present，
两者必须分开看（§7.4）。

### 1.1 关于表现 C（"透明"）

在受控环境里能量到的只有"面色很暗"：盒子确实有面，但亮度 57，几乎等于背景。
同一时刻查对象属性是干净的（`xray=false`、`visibility=1`、`isHidden=false`、无材质）。
因此 C 至少有一部分是**明暗着色没被点亮**，而不是对象被设成透明。

当时的处置（已执行）：把整个 Max 用户配置目录备份后重置（§8.5）。重置后视口恢复成正常明暗渲染。
但要注意：那次验证被"欢迎屏白底"污染过（§8.4），**C 是否真正解决没有干净结论**，接手时请重新量一次。

---

## 2. 已确证的事实（都能复现）

1. **present 链路正常**：一次拖拽触发 24 轮 `dxgiswap-in` → `d3d11swap-in` → `present`，
   视口 1996×1226、`status=0`、`rects=0`；空闲时 present 归零（事件驱动，本来就不刷帧）。
2. **坏帧缺的是"绘制"，不是"状态"**：同一相机、同一批对象，
   好帧 38 条绘制，坏帧 17 条；缺的正是对象几何那批（`topo=4` 36/672/708 三角形、`topo=1` 24/114 点）。
   保留下来的 456 顶点栅格绘制，其 RTV/DSV 指针、深度状态、混合状态、VS/PS 指针、
   VB 指针与内容指纹（`3fce3b38f0f0cfab`）、`cb0` 内容、视口矩形、scissor **全部与好帧逐项相同**。
3. **不是设备/swapchain 重建**：`dev-create` / `swapchain-create` 全部落在启动阶段，
   与拖拽时刻没有时间重叠（epoch 毫秒时间戳对齐）。
4. **不是遮挡查询**：整场只有 1 次 `D3D11Query::GetData`（type=6），坏状态下 0 次。
5. **不是 Present 返回遮挡/错误**：32 次 Present 全部 `hr=0x0`（S_OK），没出现过 `DXGI_STATUS_OCCLUDED`。
6. **mouseup 之后 Max 彻底空闲**：最后一条 D3D11 调用就是 mouseup 那一帧（17 条绘制、0 条对象几何），
   之后 2.5 秒内**零调用**。也就是说它认为视口已经是最新的，不会补一张全质量帧。
7. **线框与明暗的 A/B 很清楚**：同一时刻用命令通道切
   `SetRenderLevel #wireFrame` → 画面 54/0（无对象）；`#smoothhighlights` → 118317/44975（对象全在）；
   再切回线框 → 画面不变、内部已是线框。
8. **不是剔除绕序**：把 `VK_POLYGON_MODE_LINE` 时的 `cullMode` 强制成 `NONE` 重编 DXVK 实测无效
   （基线 4179/13515 → 拖拽后仍 0/0）。仓库里那个没接线的 `dxvk-depth-bias-lines.patch` 正是这个思路，
   已经被证伪，别再捡。
9. **明暗 + F4 边面不受影响**：同场景、相机视图、连续两次 MMB 拖拽，
   彩色像素 182012 → 180931 → 183095（对象一直在）。
10. **应用内部状态是健康的**：坏状态下 `cam.log` 持续更新，MAXScript 仍能查到对象（`objects.count`、包围盒、属性都对），
    真实按键 F3 也能触发新帧。

---

## 3. 已排除的假设（连方法一起记，避免重做）

| 假设 | 做法 | 结果 |
| --- | --- | --- |
| 呈现链路坏了 | 自建 DXVK 打 present 计数 | 排除：拖拽期间正常出帧 |
| 深度/模板导致 | `DXVK_WF_NODS` 解绑 DSV | 排除 |
| VB/CB 被写坏 | CPU 侧哈希 vs GPU `mapPtr` 回读 | 排除：完全一致 |
| 相机/取景跑偏 | `restorecam` 把位姿与 FOV 逐位还原 + `cam.log` 核对 | 排除：还原后仍无对象 |
| 自适应降级（快捷键 O） | 用户确认该项默认关闭，切换无效 | 排除 |
| 隔离模式（Alt+Q） | 真实按键切换 | 排除 |
| 设备/swapchain 重建 | epoch 时间戳对齐 | 排除（见 §2.3） |
| 遮挡/时间戳查询 | 给 Query Begin/End/GetData 打点 | 排除（见 §2.4） |
| Present 返回 OCCLUDED | 给 Present 的返回码打点 | 排除（见 §2.5） |
| 线框三角被绕序剔除 | DXVK 里 LINE 档强制 `cullMode=NONE` | 排除（见 §2.8） |
| Nitrous 软件设备 | `3dsMax.ini` 的 `GFXDirect3DDevice=Software` | **更差**：画面根本不刷新，已回滚 |
| DXVK present 参数 | `maxFrameLatency=1` / `numBackBuffers=3` / `tearFree=True` 三组 A/B | **无结论**：那几轮基线本身没画出对象 |
| Mesa 截图图层 | `VK_LAYER_MESA_screenshot` | 不可用：同时杀掉 present 与输入，用它得出的结论全部作废 |

---

## 4. 试过但失败的修法（含失败原因）

1. **选择集抖动自愈（选中几何体 → 重绘 → 还原选择）**
   在测试场景里能让对象回来，**用户实机反馈更糟（明暗和线框一起失效）**，已撤回。
   教训：靠周期性制造选择集变化去逼 Max 重建显示数据，会把它本来就脆弱的显示状态彻底搅乱。
2. **启动时强制明暗档**（把视口从线框拉到 `#smoothhighlights`）
   只是绕开线框，等于放弃线框档；用户要的是线框，放弃。
3. **两个一次性定时器串起来做"选中→渲染→取消"**
   第一个定时器里一旦调用 `completeRedraw()`，**后续 tick 不再触发**，状态机永久卡在"已选中"。
4. **同一回调里一口气做完选中+取消**
   不生效：中间那一帧必须真的被渲染出来，否则 Max 不重建。
5. **用 `.NET DateTime` 相减算保持时长**
   MAXScript 里这个相减会**抛异常**，异常被 `catch` 吞掉后状态机同样卡死，表现为"完全不自愈"。
   改用**拍数计数**才可靠（这两条是同一个坑的两面，写在这里省得重复踩）。
6. **把仓库里的 `dxvk-depth-bias-lines.patch` 接进 DXVK**
   见 §2.8，思路错误。

---

## 5. 唯一实测可用的替代方案

**明暗档（F3 之外默认就是它）+ 边面显示（F4）**。视觉上是"实体 + 线框"，正是建模想要的效果，且不受该 bug 影响。

- 边面是**视口级、粘性**设置，设一次即可；每个场景/视口各记一份。
- 边面**没有 MAXScript 接口**：`viewport.getShowEdgedFaces` / `showEdgedFaces` / `setShowEdgedFaces` /
  `gw.getShowEdgedFaces` 四种写法全都不存在，只能真实按键或点视口标签菜单。

---

## 6. 工具链现状与死路

1. **Wine 调试通道被应用掐断**：`WINEDEBUG=+message` 与 `WINEDEBUG=+relay`（配 `RelayInclude=user32`）
   两种都**恰好在 127360 字节处停止输出**，而应用仍活着（`cam.log` 继续增长）。
   是 Max 启动完成后关掉了调试输出句柄——按阶段切消息序列这条路不通。
2. **无法附着调试器**：`kernel.yama.ptrace_scope=1`，本会话没有 root（`sudo -n` 被 no_new_privs 拒绝），
   `gdb -p <3dsmax.exe>` 直接 `ptrace: 不允许的操作`。
   剩余选项只有把 Max 作为 gdb 子进程启动（`gdb --args wine 3dsmax.exe`，要透传 Wine 的 SIGSEGV），无符号、产出低。
3. **Mesa 截图图层**不可用（§3）。
4. **自建 DXVK 仪器**是唯一真正给过信息的工具（逐条绘制、present 计数、资源写入、查询、Present 返回码）。
   重建方法见附录 C。

---

## 7. 测量方法学（这些坑会直接产出错误结论）

1. **只用真实输入下结论**。经 MAXScript / 命令通道触发的 `redrawViews()` 在 Wine 下多数时候**不会真的落屏**
   （`viewport.getViewportDib()` 也返回同一张旧图）。要验证"屏幕跟不跟"，只能用 xdotool 的鼠标按键/滚轮/拖拽/真实按键。
2. **`viewport.getViewportDib()` 不能当屏幕判据**（它会强制重渲染，拿到的是 DIB 而不是合成结果）。
3. **抓屏只认 `spectacle -b -n -f`**；`ffmpeg -f x11grab` 录到纯黑（KWin 把 XWayland 窗口合成到别处）。
4. **空闲不 present**：Max 是事件驱动的，空闲时 present 归零。截图不变既可能是没渲染，也可能是没 present，
   必须用 present 计数对账，别把"没 present"当成"渲染错误"。
5. **指针坐标要 ×4/7**：面板 2560×1600、KWin scale 1.75 → XTest 请求坐标会被放大 1.75 倍
   （实测 `mousemove 300 300` 落在 `525,525`）。
6. **不要在测量中改窗口尺寸**：`wmctrl -b remove,maximized_*` 之后画面会停在旧帧。
7. **启动脚本里建的对象经常根本不被画**：对象在 startup 阶段创建时视口还没初始化完，
   之后又没有一次真正的重绘，于是屏幕一直没有对象。要测场景必须**在视口活起来之后**建，
   建完再补一次真实点击逼出重绘。**这一条曾多次伪装成"bug 复现"**，是最大的假阳性来源。
8. **像素判据要固定颜色**：诊断脚本里把线框色写成纯红 `255,0,0` / 纯青 `0,255,255`，
   判"红/青像素 > 300 即可见"。别依赖 Max 随机 wirecolor（曾把白色/蓝色判成"不可见"）。
9. **MAXScript 日志一律用 `format`**，别用字符串拼接——语法错误会弹脚本编辑器，彩色高亮污染像素统计。
10. **找窗口要按标题找主窗口**，`xdotool search --class` 会命中一堆子窗口（曾抓到 1914px 的对话框当主窗口，
    整轮判定作废）。

---

## 8. 环境红线（我踩过的坑，照做能避免毁环境）

### 8.1 不要在 `scripts/startup/` 长期放诊断脚本

诊断脚本（如 `WCam.ms`）在启动阶段会 `delete objects` 再建测试场景。
放进去之后**每次启动都会跑**，一旦用户此时在同一个会话里保存，数据就没了。
诊断脚本只在受控实验里临时放，跑完立刻删；两个语言目录（`CHS`/`ENU`）都要删。

### 8.2 不要随便还原 `3dsMax.ini`

`3dsMax.ini.backup` 之类的备份**可能来自另一个 Max 版本**（本机出现过内容指向 `3ds Max 2027`、
`Size=800 600` 的备份）。把它还原进 2026 的 profile，等于把另一套显示设置塞进来，
后续排查会一直怀疑自己量错了。

改之前先看 `InstallPath=` 指向哪个版本：

```bash
iconv -f UTF-16LE -t UTF-8 "$U/CHS/3dsMax.ini" | grep -aE '^InstallPath|^Size=|GFXDirect3DDevice'
```

### 8.3 ini 是 UTF-16LE，改完要保持编码

用 Python 读 `utf-16-le` 再写回；直接 `sed` 会把文件毁掉。

### 8.4 欢迎屏（QtWebEngine）必须关掉

`[WelcomeScreen] ShowAtStartupExt=0`。开着的表现是：启动后视口被一块**白底面板**盖住，
同时还弹 `QtWebEngineProcess.exe 程序错误` 的模态框，应用几乎不渲染。
测出来的"亮度 255""画面不动"都可能是它——本机至少有 3 轮结论被它污染。

### 8.5 彻底重置 Max 用户配置（C 类问题兜底）

```bash
B="$HOME/.wine-3dsmax/drive_c/users/lwa/AppData/Local/Autodesk/3dsMax"
~/.../wine-3dsmax-wineserver -k
mv "$B/2026 - 64bit" "$B/2026 - 64bit.bak-$(date +%H%M)"   # 先备份
# 下次启动 Max 会用默认值重建；用户的 QuadColor_Startup.ms 等要手动从备份里挑回来
```

重置会丢掉 UI 布局、快捷键、视口预设。只挑 `scripts/startup/` 里的用户脚本回来，别整目录拷回。

### 8.6 prefix 里的 DXVK 要和包核对

排查时反复换过自建 DXVK，收尾一定核对：

```bash
md5sum "$WINEPREFIX/drive_c/windows/system32/d3d11.dll"
md5sum "$(nix build --no-link --print-out-paths .#wine-3dsmax)/share/wine-3dsmax/dxvk/x64/d3d11.dll"
```

两者不一致就说明 prefix 在跑非包内的 DLL，此时任何"渲染异常"都要先怀疑它。

---

## 9. 当前机器状态快照（写这份文档时）

- **本仓**：与本次排查相关的改动都**不在仓库里**；仓库里另有并行工作（`maxwatch.c`、`wine-3dsmax.sh` 等），与本问题无关，别混。
- **prefix**：
  - `drive_c/windows/system32/{d3d11,dxgi}.dll` 是**某个** `wine-3dsmax` 构建产物（无自建仪器标记），
    但不一定等于"当前仓库构建出来的那一份"，接手先按 §8.6 核对。
  - `.../3dsMax/2026 - 64bit/{CHS,ENU}/scripts/startup/` 当前为空（用户的 `QuadColor_Startup.ms` 在历次清理中丢了）。
  - `3dsMax.ini`：`ShowAtStartupExt=0`（欢迎屏关）。
  - Max 用户配置目录在重置时备份为 `2026 - 64bit.bak-1127`，**该备份后来已不在**（被清理）。
- **`/tmp` 诊断资产全部丢失**（`/tmp/wfdiag`、`/tmp/dxvk` 都不在了）。重启后要复现得按附录 B/C 重建。
- 本次排查**没有**在仓库里留下任何代码改动。

---

## 10. 下一步（按信息量排序）

1. **用 RenderDoc 抓坏帧**（比自建仪器省事）：在 prefix 里用 `VK_LAYER_RENDERDOC_Capture`，
   直接看坏帧的 draw 列表与像素历史，确认"对象那批 draw 是没提交，还是提交了但被丢弃"。
   本仓已确证是前者，但只有 RenderDoc 能给出反证。
2. **在 Max 侧找"退出交互态"的开关**：坏状态的特征是"Max 认为视口已最新"。
   查 Max 的视口配置/性能页，是否存在"交互时更新场景对象"类开关；本机 `3dsMax.ini` 里没有相关键，
   需要去 `HKCU\Software\Autodesk\3dsMax\<ver>\` 里翻。
3. **把 Max 作为 gdb 子进程**跑一次（无符号），在 mouseup 后中断看主线程停在哪个 Win32 等待上：
   是 `MsgWaitForMultipleObjects`（纯空闲）还是某个渲染线程的同步点。
4. **别再走的路**：Mesa 截图图层、改窗口尺寸、脚本驱动的重绘验证、线框绕序剔除、自适应降级。

---

## 附录 A：最小复现配方

```bash
# 0) 前提：欢迎屏已关；startup 目录只有诊断脚本；不要用 Mesa 图层；不要改窗口尺寸
P=~/.wine-3dsmax; U="$P/drive_c/users/lwa/AppData/Local/Autodesk/3dsMax/2026 - 64bit"
~/.../wine-3dsmax-wineserver -k

# 1) 放诊断脚本（建场景 + 命令通道 + 周期写 cam.log），启动
cp WCam.ms "$U/CHS/scripts/startup/"; cp WCam.ms "$U/ENU/scripts/startup/"
setsid nohup /tmp/run-plain.sh > /tmp/run.out 2>&1 &

# 2) 等 $P/drive_c/wfdiag/cam.log 出现 READY（约 35~40s），关掉干扰窗口

# 3) 若基线没画出对象，先发一次真实点击逼出重绘，再截图确认"好基线"
#    坐标：xdotool mousemove --sync $((X11_X*4/7)) $((X11_Y*4/7))

# 4) 一次 MMB 拖拽（约 150px）→ 得到坏状态；截图应为 red=0 cyan=0
```

## 附录 B：诊断脚本与命令通道

`WCam.ms` 的骨架（要点）：

- 启动阶段：`delete objects` → 建红盒/青球（固定 wirecolor）→ 建相机并 `viewport.setCamera` → 切线框 → 写 `cam.log` 的 `READY` 行。
- 常驻：`System.Windows.Forms.Timer`（700ms）轮询 `%PREFIX%/drive_c/wfdiag/cmd.txt`，
  执行后删除该文件；每拍把内部状态追加到 `cam.log`。
- 命令：`restorecam` `wire` `shaded` `redraw` `forceredraw` `zoom2` `zoom05` `pan50` `rot` `sel` `unsel` `dib` `dump` `build`。

**注意**：命令通道能"改内部状态"，但它的重绘不保证落屏（§7.1）。凡是"屏幕表现"的结论必须用真实输入复验。

`cam.log` 行格式：

```
n=<对象数> cam=<相机位姿> tgt=<目标点> fov=<FOV> mode=<渲染级别> vt=<视图类型> saw=<是否读到命令> cmd=<命令>
```

## 附录 C：重建 DXVK 仪器

1. 取 DXVK 3.1.1 源码树，加入埋点（本机实测有用的几处）：
   - `dxvk_presenter.cpp`：`vkQueuePresentKHR` 之后计数（present 序列 / image / size / status）。
   - `dxgi_swapchain.cpp`：`PresentBase` 入口与**返回码**（`present-hr`）。
   - `d3d11/dxgi_swapchain` 构造：swapchain 创建事件。
   - `d3d11_context.cpp`：`Draw`/`DrawIndexed`（含 state）、`IASetVertexBuffers/IndexBuffer/InputLayout`、`CopyResource/CopySubresourceRegion/UpdateSubresource`。
   - `d3d11_context_imm.cpp`：`Begin/End/GetData`（查询）与 `Map` 内容指纹。
   - `dxvk_context.cpp`：`drawGeneric` 里的 Vulkan 级调用。
2. 交叉编译（nix）踩过的坑：
   - 缺 `vulkan/vulkan.h`、`spirv/unified1/spirv.hpp` → include 里补 store 路径；
   - nix mingw 注入 `-lmcfgthread` 但导入库不在搜索路径 → 补 `-L`；
   - 没有 `libpthread.a` → 做指向 `libwinpthread.a` 的 shim；
   - `subprojects/dxbc-spirv` 需要 `submodules/spirv_headers/include` → 软链。
3. 装到 prefix 后，用环境变量打开日志（不设则零开销）：`DXVK_WF_PRESENT_LOG='C:\wfdiag\present.log'`、
   `DXVK_WF_DRAW_LOG='C:\wfdiag\draw.log'`。
4. **收尾必须还原包原件**（§8.6）。

## 附录 D：日志标记

- present：`present seq=<n> t=<epoch ms> image=<i> size=<w>x<h> rects=<n> status=<vk result> frame=<id>`
- DXGI/D3D11 Present 入口：`dxgiswap-in` / `d3d11swap-in`
- Present 返回码：`present-hr sync=<n> flags=<n> hr=<HRESULT>`
- 逐条绘制：`draw` / `drawidx`（含 `topo`/`count`/`fill`/`rtv`/`dsv`/`vb`/`vbhash`/`cb0`/`vp`/`scissor`）
- 查询：`query-begin` / `query-end` / `query-getdata`（类型、hr、回读值）
- 资源写入：`upd-sub` / `cp-res` / `cp-region` / `ia-vb` / `ia-ib` / `ia-il`