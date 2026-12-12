# 3ds Max 面板空白：QtWebEngine 的 VirtualProtect 检查在 Wine 下触发 INT3（已用 NOP 绕过）

> 对象：3ds Max 2026（`~/.wine-3dsmax`，补丁版 Wine 12.0）。症状是欢迎页/资产浏览器这类
> HTML 面板全黑或全白，宿主窗口自身（viewport、Scene Explorer、菜单）正常。
> **现状：把 prefix 里 `Qt6WebEngineCore.dll` 的那条 INT3 改成 NOP 后面板正常**（见"解决办法"）。

## 结论

1. 这些面板走的是 **QtWebEngine**，不是 WebView2：随包的是 `QtWebEngineProcess.exe` 与
   `resources/qtwebengine_resources*.pak`，日志里是 Chromium 自己的 `network_change_notifier`
   行；目录里没有 `WebView2Loader.dll`，运行期也没有 `msedgewebview2.exe` 子进程。
2. **renderer 一启动就死**：`wine: Unhandled exception 0x80000003`（Chromium 的 CHECK 断点），
   崩溃前最后两条是 `EtwEventSetInformation ... stub` 与 `GetProcessMitigationPolicy ... stub`。
   用 `WINEDEBUG=+process` 把崩溃线程号对到进程创建记录，死的是 `--type=renderer`。
   断点所在处是 `VirtualProtect` 之后"旧保护属性必须是 PAGE_READWRITE"的检查（见外部佐证）。
3. **换参数救不回来**。下面四组都试过，renderer 照样死；`--single-process` 只是把 renderer
   合进 Max，故障直接带走整个应用（真实会话里 `exit 255`，即"闪退"）。
4. 当初据 `--single-process`（把 renderer 合进 Max）下的现象推断"renderer 活了还有第二层跨进程
   共享纹理挡着"（DXVK `createImageResource: Failed to open shared NT handle`、wined3d
   `Unable to create shared handle for DXGIResource 80004001`）。NOP 绕过之后面板正常显示，说明
   那一层是 `--single-process` 特有的，不是独立障碍。
5. 另外两条也排除了：DXVK 版本（prefix 里实际是 3.1.1，换回仓库钉的 2.7.1 后照样崩）与
   `GetProcessMitigationPolicy` 置零补丁（照崩，已撤销）。

综上：根因是 Wine 的 `VirtualProtect` 旧保护返回值与 Chromium 的预期不符、触发 INT3；不是缺环境
变量，也不是 Wine 版本问题（升到 12.0 同样崩）。把那条 INT3 改成 NOP 即可（见"解决办法"）。

## 对照记录

同机同前缀，Xvfb + wined3d，每次完整启动 85s，统计日志里 `0x80000003` 的出现次数：

| QtWebEngine 参数 | `0x80000003` | 备注 |
| --- | --- | --- |
| 默认 | 2 | renderer 反复重启 |
| `--no-sandbox --disable-gpu --disable-gpu-compositing` | 2 | 渲染进程仍走 D3D11 分片 |
| 上组 + `QSG_RHI_BACKEND=opengl` | 2 | D3D11 报错消失，断点还在 |
| 上组 + `--single-process` | 0 | 欢迎页 URL 开始被请求；真实会话随后 `exit 255` |
| DXVK 2.7.1（仓库钉的版本）代替 3.1.1 | 2 | 与 DXVK 版本无关 |
| 给 Wine 打补丁：`GetProcessMitigationPolicy` 置零 | 2 | 不是读栈上垃圾位的问题，补丁已撤 |

补充：`--disable-features=RendererCodeIntegrity` 单独一组也是 2 次崩溃，且欢迎页没再发请求。

## 关于"以前看到过一次能显示"

本仓 [wine-3dsmax-wireframe-depth.md](wine-3dsmax-wireframe-depth.md) §4.3 记的是同一件事的另一面：
欢迎屏开着时"视口被白底 QtWebEngine 面板盖住、还弹 `QtWebEngineProcess.exe 程序错误`"。
面板窗口确实出现、把视口盖住了，但内容是白底、进程在报错——那不是内容渲染成功。
Endfield 那份记录也提到这类崩溃是 flaky 的（有时打 fatal，有时静默退出），一次"看起来正常"
很可能落在两次崩溃之间。

## 外部佐证

Endfield 的 Wine 项目有一份同类记录：
[15-launcher-qtwebengine-crash.md](https://github.com/stoicswe/Endfield_FineWine/blob/main/docs/project-information/15-launcher-qtwebengine-crash.md)
——QtWebEngine launcher 的 renderer 在 Wine 下 fatal（他们那边是 `0xe0000008`），逐项排除了
沙箱、GPU、single-process 之后，用插桩证明 **没有任何 Wine 系统调用失败**，结论同样是
"Chromium renderer 在 Wine 下的不兼容，未解决"。这和我们看到的形态一致：断点发生在
Chromium 自己的初始化路径里，不在某个失败的 Wine 调用上。

Autodesk Fusion 360 on Wine 是同一类问题，社区定位到 `Qt6WebEngineCore.dll` 里 V8/Chromium 调
`VirtualProtect` 后检查"旧保护属性"：Wine 返回 `0x08`（PAGE_WRITECOPY）而不是预期的 `0x04`
（PAGE_READWRITE），检查失败就执行 INT3；绕过办法是把该处 `0xcc` 改成 `0x90`
（[cryinkfly 的 issue 评论](https://github.com/cryinkfly/Autodesk-Fusion-360-for-Linux/issues/418#issuecomment-2140426917)、
[分析文章](https://blog.atomgit.com/3371db54c22bca340bacc0777b5ce584.html)）。本机字节级核对一致：
崩溃点 `Qt6WebEngineCore.dll+03cd2c21`（prefix 里该 DLL 的文件偏移 `0x3cd2021`）前两条指令是
`cmp dword [rsp+0x40], 4` 与 `je +1`，紧接着就是崩在这里的 `int3`。Autodesk 自己对 3ds Max 欢迎屏
空白的建议是 `QT_OPENGL=angle`、关欢迎屏或启动加 `-q`
（[官方文章](https://www.autodesk.com.cn/support/technical/article/caas/sfdcarticles/sfdcarticles/CHS/Welcome-screen-is-black-and-can-t-be-closed-in-3ds-Max.html)），
前者在 Wine 下实测无效。

## Qt 渲染后端：opengl 是必需的（12.0 实测）

打 NOP 之前（真实会话、DXVK），三次运行断点都在同一处 `Qt6WebEngineCore.dll+03cd2c21`：

| 环境变量 | `0x80000003` | 面板窗口 |
| --- | --- | --- |
| 无 | 1 | 关不掉 |
| `QT_OPENGL=angle` | 2 | 关不掉（该次日志末尾全是 `signal (22)`，进程被 SIGTTOU 停住，结论待复测） |
| `QSG_RHI_BACKEND=opengl` | 3 | 可关闭 |

打 NOP 之后：

| 渲染后端 | `0x80000003` | 其它异常 | 面板 |
| --- | --- | --- | --- |
| `QSG_RHI_BACKEND=opengl` | 0 | 无 | 正常（实机确认） |
| 默认（D3D11 RHI） | 0 | `Qt6WebEngineCore.dll+002173bd` 访问违例 | 不行（实机确认） |

两者配套：NOP 让 renderer 过了断点，但默认的 D3D11 RHI 路径紧接着撞访问违例。本仓把
`QSG_RHI_BACKEND=opengl` 设为默认（`packages/wine-3dsmax` 的 env.sh 与 wine 包装，外部环境变量
可覆盖）。

## 怎么判读一次运行

```bash
wine-3dsmax run
L=$(ls -t ~/.local/state/wine-3dsmax/logs/run-*.log | head -1)
grep -c '0x80000003' "$L"                      # 0 = renderer 没死
grep -n 'welcomescreen\|damassets' "$L"        # 有 URL 才说明导航发出去了
```

要确认崩的是哪类进程：加 `WINEDEBUG=+process` 跑一次，用崩溃行里的线程号去匹配
`NtCreateUserProcess ... tid <tid>`，就能看出是 renderer 还是 gpu-process。

## 排除 WebView2 的实测（保留备查）

- 装上 Runtime 158.0.4370.61 后，用 felixhaedicke/SimpleWebView2Browser 加载本地 HTML：窗口树
  `WebView2 Window Class Name → Chrome_WidgetWin_0 → Chrome_WidgetWin_1 →
  Chrome_RenderWidgetHostHWND` 完整，标题取自 HTML，屏幕回读有内容。windowed hosting 的
  跨进程子窗口在 Wine 11.0 下是通的。
- `ClientSideGraphics/ClientSideWithRender=N` 与 `AppDefaults\msedgewebview2.exe\Version=win7`
  的四种组合，屏幕直方图完全一致（`0000ee`×233363 / `ffffff`×153063 / `000000`×39225）。
- 顺带：这个 prefix 此前根本没装 WebView2（cache 里只有 22 MB 的 `.part`），而缺运行时时
  Autodesk 应用的面板同样空白、不报错。装了不亏，但它不是 Max 面板的成因。
- 精确一点：`AdpSDKUI.dll` 里确实带了一条 WebView2 路径（wxWidgets 的 wxWebView Edge 后端，
  `CreateWebView2EnvironmentWithOptions`），但那是 SDK/插件 UI 的可选实现，不是 Max 的依赖：
  安装目录里没有 `WebView2Loader.dll`（整个 prefix 都没有），所有运行日志（含 `+process`）
  也没有 `msedgewebview2.exe`。真正依赖 WebView2 的是 Identity Manager / Access，本 prefix 没装。
- 因此自建的 `setup-webview2.sh`（"缺则按 介质 → cache → 联网 取安装包"那套）已删除：
  这个 prefix 里没有 WebView2 宿主（没有 `WebView2Loader.dll`、没有 `AdskIdentityManager.exe`），
  运行时由 `setup-prefix` 从介质装给 Identity Manager 那类组件；自建脚本只服务于"已有 prefix
  缺运行时"的修复，而那个场景的前提（面板靠 WebView2）已经不成立。`setup-webview2` 子命令保留，
  跑的是上游的覆盖写入。

## 环境坑（会把人带偏）

- XWayland 下 `GetDC(NULL)` 回读全黑：KWin 的合成不在 X 侧。截图验证必须在 Xvfb 这类真 X
  服务器里做。
- 前缀里 `LogPixels=168`：进程不做 DPI 感知时 `GetWindowRect` 与实际 X 窗口尺寸不一致，
  截图坐标会整体偏，探针要先 `SetProcessDPIAware()`。
- Xvfb + DXVK 跑 3ds Max 会 `XIO: fatal IO error`（DRI3 缺失），本地复现只能退回 wined3d
  （`WINEDLLOVERRIDES="d3d11=b;dxgi=b;d3d10core=b"`）；那样 GPU 路径与真实会话不同，
  renderer 崩溃这一层不受影响，但共享纹理那一层不能据此下结论。

## 解决办法

把 prefix 里 `Qt6WebEngineCore.dll`（3ds Max 安装目录）那条 INT3 改成 NOP，用包里的子命令：

```bash
wine-3dsmax patch-qtwebengine                  # 自动定位、备份、改 NOP；已打过则跳过
wine-3dsmax patch-qtwebengine --rva 03cd2c21   # 有多处候选时按崩溃日志里的 RVA 指定
```

它按 `call [rip+…] / test eax,eax / jne +1 / int3 / cmp dword [rsp+0x40],4 / je +1 / int3` 这条
指令形状在可执行节里定位，3ds Max 换了 Qt 版本、偏移变了也能找到；找不到或有多处候选时响亮失败。
手工等价步骤（偏移 `0x3cd2021`）：

```bash
DLL="$HOME/.wine-3dsmax/drive_c/Program Files/Autodesk/3ds Max 2026/Qt6WebEngineCore.dll"
cp -a "$DLL" "$DLL.bak-nop-$(date +%Y%m%d-%H%M%S)"
printf '\220' | dd of="$DLL" bs=1 seek=$((0x3cd2021)) conv=notrunc
```

实测（12.0 + 包内默认的 opengl 后端）：`0x80000003` 从 3 次降到 0 次、不再有任何未处理异常；面板
显示由实机确认正常。它与 opengl 后端配套，缺一不可（见上一节）。这是改 prefix 里的二进制、不在
nix 配置里：3ds Max 更新或重装后要重跑一次子命令。

## 试过但无效的路

1. 升基线：已换到 Wine 12.0（`packages/wine-3dsmax` 自己取源码，补丁按 12.0 重放），复测与 11.0
   完全一致——`0x80000003` 仍是 1 次、断点仍在 `Qt6WebEngineCore.dll+03cd2c21`，
   `welcomescreen` / `damassets` 一个 URL 都没发，err 通道统计（ole 486 / imagelist 14 /
   secur32 10 / sync 1）也相同。
2. 换 Qt 渲染后端：`QT_OPENGL=angle` 无效；默认的 D3D11 RHI 即使打了 NOP 也会在
   `Qt6WebEngineCore.dll+002173bd` 撞访问违例，必须配 `QSG_RHI_BACKEND=opengl`。
3. wine 侧修 `VirtualProtect` 旧保护上报：在 `set_protection()` 里对 image 视图保留显式请求的
   `PAGE_READWRITE`（只改上报值）。最小程序 A/B 验证符合预期（RW 后 `Protect=0x4`、设回 RO 时
   `old=0x4`），3ds Max 里"先显式 RW 再设回 RO"那一处不再崩；但它接着撞第二种情形——页面从未被
   显式设成 RW（映射态 WRITECOPY），Chromium 仍期望 `old == PAGE_READWRITE`。要修这一处得改映射期
   上报（image 可写节报 `PAGE_READWRITE`），影响面大且需要真 Windows 佐证，未做；补丁已回退。
4. 不想改 DLL 的话：Windows VM + GPU 直通（libvirt + Looking Glass），Max 原样跑。