# 3ds Max 对齐对话框预览落后一帧

> 3ds Max 2026 / Wine 12.0-rc1 / DXVK 3.1.1（含本仓线框补丁）/ RADV 26.3.2 / KDE Wayland + XWayland。
> 根因是 Wine 将 X11 离屏子窗口复制到主窗口时，源窗口还未换帧。等本次呈现 ID 完成再复制，可让预览直接显示当前参数。

## 1. 现象与判据

顶视图下，一个红色小盒 SRC 和一个白色大盒 TGT 同心，宽度比 1:2。选择 SRC，按 Alt+A 拾取 TGT，只勾选 X 位置，当前对象选“最大”。

- 目标对象选“中心”时，红盒应在左半边，右边缘贴大盒中心线。
- 切到“最大”时，红盒应直接到右半边，右边缘贴大盒右边缘。故障时控件已经选中“最大”，但红盒仍停在左半边，点“应用”或“确定”才到右边。反向切换同样落后一帧。
- 只看状态栏、最终坐标或调用 `completeRedraw()` 后的画面都不能判断预览。要在一次点击后、触发任何下一次重绘前读主窗口或截图。

## 2. 根因：离屏窗口已是新帧，主窗口仍是旧帧

`WAYLAND_DISPLAY` 存在只表示桌面会话提供 Wayland。用 `WINEDEBUG=-all,+loaddll` 检查启动日志，实际 Max 主线程加载的是 **`winex11.drv`**。清掉 `WAYLAND_DISPLAY` 并不构成两种 Wine 驱动的对照。旧前缀曾用 DXVK 2.7.1；将 `system32` 和 `syswow64` 中的 DLL 恢复为包内 3.1.1、冷启动后仍复现。

用 `XQueryTree` 找到 Max 的 X11 主窗口和同尺寸的多个视口源窗口，用 `XGetImage` 读回像素。活动源窗口随操作变化，不能按枚举顺序猜。下面是一次未打补丁的实测：视口 1372×829，主窗口 1719×1077，视口原点相对主窗口为 (2,153)。表中已扣除偏移，统计视口内红色区域的 X 范围（像素）。

| 点击后 | 离屏源窗口 | 主窗口 |
| --- | ---: | ---: |
| 目标中心 | 334–685 | 334–685 |
| 目标最大 | 686–1038 | 334–685 |
| 目标中心 | 334–685 | 686–1038 |
| 目标最大 | 686–1038 | 334–685 |
| 应用 | 686–1038 | 686–1038 |

点击后等 400 ms 再采样，主窗口仍落后一帧。另一轮用 Spectacle 在相同区域截图，切换至最大前后差 0 像素，应用后差 108355 像素。上层 `SetWorldMatrix` 在 `BeginFrame` 前已更新，稍后只补一次 `Present` 就能看到新状态；**仅凭这些调用无法确定哪一层晚了**。同时读到新旧两份图像才定位到 Wine 复制边界，不需要修改 Max 的命令队列。

Wine 12.0-rc1 的调用链：

1. `dlls/winex11.drv/init.c` 的 `needs_offscreen_rendering` 对子窗口返回真。Nitrous 视口的源窗口走离屏合成。
2. `dlls/win32u/vulkan.c` 的 `win32u_vkQueuePresentKHR` 在宿主 `vkQueuePresentKHR` 返回后立即调用 `client_surface_present`。提交返回不保证对应图像已经在源窗口可见。
3. `dlls/win32u/window.c` 给离屏表面取 DC，`X11DRV_client_surface_present` 用 `NtGdiStretchBlt` 将源窗口复制到顶层。复制过早就读到上一帧；源窗口稍后换帧不会再触发这次复制。静止视口没有连续提交，所以等待也不自行恢复。

## 3. 修复和适用范围

`packages/wine-3dsmax/default.nix` 仅给专用 Wine 加载 `wine-12.0-vk-present-sync.patch`。设备创建时核实 `VK_KHR_present_wait` 扩展和 `presentWait` 特性已启用。对提交成功的离屏交换链，从 `VkPresentIdKHR` 取对应的非零 ID，在复制前对宿主交换链调用 `vkWaitForPresentKHR`。不改对齐参数、不重复绘制，也不调用 `vkDeviceWaitIdle`。

等待上限为每个符合条件的交换链 100 ms，不是固定延时。等待失败时记 Wine 警告并沿用原复制路径，不篡改应用收到的提交结果。直接显示的窗口、没有启用该特性的设备、未提供非零 ID 的提交不等待。此补丁不保证这些路径无滞后。同步可能降低离屏视口连续渲染的并行度。

首次 A/B 只在原 Wine 副本里替换 `win32u.so`。诊断版记录的 663 次等待均返回 `VK_SUCCESS`；两轮中心/最大切换，源窗口与主窗口的红盒范围同步为 363–685 / 686–1008。应用前后都在 686–1008，确定后 `SRC.max.x` 和 `TGT.max.x` 都是 1000。不同轮次的缩放比例可能不同，只比较同一轮的两个窗口和应用前后位置。

正式包冷启动、不注入钩子，26 次 `BM_CLICK` 采样中，主窗口和活动源窗口的红色像素数及边界全部一致。覆盖 6 轮 X 中心/最大往返、最小及 X/Y 勾选切换。另用 `SendInput` 鼠标点击目标“最大”，预览与应用后的 X 范围都是 686–1008；点确定后 `SRC.pos.x = 500`，两个盒子的最大 X 均为 1000。

## 4. 复测

`nix build .#wine-3dsmax`，用 `./result/bin/wine-3dsmax run` 启动，避免 PATH 仍指向旧包。确认日志的 DXVK 版本，构建本身不会改已有前缀里的 DLL。切换 Wine 前先保存场景、退出同一前缀的所有实例。

在**空场景**运行以下 MAXScript，或把脚本作为 `run -U MAXScript` 的参数传入：

```maxscript
(
    if objects.count == 0 do (
        local m = units.decodeValue "1m"
        box name:"TGT" pos:[0,0,0] width:(2*m) length:(2*m) height:0 wirecolor:white
        local src = box name:"SRC" pos:[0,0,0] width:m length:m height:m wirecolor:red
        if viewport.numViews > 1 do (max tool maximize)
        viewport.setType #view_top
        (NitrousGraphicsManager.GetActiveViewportSetting()).VisualStyleMode = #Shaded
        viewport.setGridVisibility #all false
        max zoomext sel all
        select src
        completeRedraw()
    )
)
```

按第 1 节操作，拾取灰白区域，移开对话框，重复中心/最大切换，再测最小、勾选和取消 X/Y。每次只触发一次操作，分别记录预览与应用后的红盒边缘。坐标轴和高亮可能有变化，应用前后不要求整幅图逐像素相同。最后点确定，在监听器读 `[$SRC.max.x, $TGT.max.x]` 核实两者一致。测试不依赖注入钩子、固定句柄或启动目录脚本。
