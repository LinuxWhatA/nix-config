# 3ds Max 面板空白：QtWebEngine 的 renderer 在 Wine 下起不来

> 对象：3ds Max 2026（`~/.wine-3dsmax`，补丁版 Wine 11.0）。症状是欢迎页/资产浏览器这类
> HTML 面板全黑或全白，宿主窗口自身（viewport、Scene Explorer、菜单）正常。

## 结论

1. 这些面板走的是 **QtWebEngine**，不是 WebView2：随包的是 `QtWebEngineProcess.exe` 与
   `resources/qtwebengine_resources*.pak`，日志里是 Chromium 自己的 `network_change_notifier`
   行；目录里没有 `WebView2Loader.dll`，运行期也没有 `msedgewebview2.exe` 子进程。
2. **renderer 一启动就死**：`wine: Unhandled exception 0x80000003`（Chromium 的 CHECK 断点），
   崩溃前最后两条是 `EtwEventSetInformation ... stub` 与 `GetProcessMitigationPolicy ... stub`。
   用 `WINEDEBUG=+process` 把崩溃线程号对到进程创建记录，死的是 `--type=renderer`。
3. **换参数救不回来**。下面四组都试过，renderer 照样死；`--single-process` 只是把 renderer
   合进 Max，故障直接带走整个应用（真实会话里 `exit 255`，即"闪退"）。
4. 即使 renderer 活了，第二层还挡着：DXVK 下 `createImageResource: Failed to open shared NT
   handle`，wined3d 下 `Unable to create shared handle for DXGIResource 80004001`（E_NOTIMPL）。
   跨进程共享纹理这条链在 Wine 里没通。
5. 另外两条也排除了：DXVK 版本（prefix 里实际是 3.1.1，换回仓库钉的 2.7.1 后照样崩）与
   `GetProcessMitigationPolicy` 置零补丁（照崩，已撤销）。

综上：**这条路线在当前 Wine 上走不通**，不是缺一个环境变量。要吃这些面板，实际可选的只有
Windows VM + GPU 直通（或直接在 Windows 上用），或不用这些面板继续用 Max 的其余功能。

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

## 还剩的技术路线

1. 把 Wine 基线从 11.0 升到 11.2x 再重放 `3dsmax-wine` 的 74 个补丁，看 renderer 是否还死
   （11.23 合入了跨进程 OpenGL 呈现，但那在 GL/CEF 路径上，未必覆盖这里的启动期断点）。
2. Windows VM + GPU 直通（libvirt + Looking Glass），Max 原样跑。