# .max 内嵌缩略图提取（技术要点）

## 格式

`.max` 是 OLE2 复合文档；缩略图内嵌在 `\x05SummaryInformation` 属性集的 `PIDSI_THUMBNAIL`
（属性 id=`0x11`）里。属性值不是裸 DIB，而是一段 `VT_CF`（`0x47`）剪贴板数据，按 `CLIPDATA`
布局：

| 偏移 | 类型 | 内容 |
| --- | --- | --- |
| `0x00` | WORD × 2 | `vt=0x47`（`VT_CF`）+ 2 字节 padding |
| `0x04` | DWORD | `cbSize` 通常为 WMF 字节数 + 16 |
| `0x08` | DWORD | `ulClipFmt = 0xFFFFFFFF`（-1，自定义格式） |
| `0x0C` | DWORD | `cfFormat = 3` |
| `0x10` | WORD × 4 | `1, width, height, 0`（Max 的 8 字节宽高头） |
| `0x18` | WMF | 长度以 WMF 头的 `mtSize` 为准 |

WMF 是标准 metafile：18 字节 header（`type=1`、`headerSize=9` words、`version=0x300`），
随后是一条 `META_STRETCHDIB`（function=`0x0F43`）记录，最后是 `META_EOF`（function=0）
记录。`META_STRETCHDIB` 的参数区为 `ROP(4) + usage(2) + 源/目标宽高与坐标(16)`，之后是标准
`BITMAPINFOHEADER` + DIB 像素。

- `biSize≥40`、`biPlanes=1`、`biCompression=0`（`BI_RGB`）、`biBitCount∈{24,32}`；
- 24 位是 BGR、32 位是 BGRX；正 `biHeight` 自下而上，负值自上而下；
- 行按 4 字节对齐（24bpp 且 width 不是 4 的倍数时有 padding）；
- 因为 WMF 从属性值 `0x18` 开始，`BITMAPINFOHEADER` 恰好落在属性值 `+0x46`；这是布局推导
  结果，不应把 `0x46` 当格式常量。

宽度 512 是 Max 的默认缩略图尺寸（`MaxThumbnailSaver.dll` 里 `GetThumbnailSize` 的全局默认
`0x200`，`SetThumbnailSize` 可改），不是格式不变量；提取按 DIB 实际宽高和行跨度解码。

## 与官方 DLL 交叉验证

- **写侧 `MaxThumbnailSaver.dll`**：`CreateMetaFileW` → `StretchDIBits`（ROP=`0x00CC0020`，
  SRCCOPY）→ `GetMetaFileBitsEx`；构造 `PROPVARIANT{vt=VT_CF, pclipdata=CLIPDATA{cbSize=wmf+16,
  ulClipFmt=-1, pClipData={cfFormat=3, {1,w,h,0}, WMF}}}`，`PROPSPEC{propid=0x11}` 交给
  `PropertyManager::AddSummaryInformationEntry`。Saver 内不含 SummaryInformation FMTID；其
  ASCII `SummaryInformation` 的唯一命中是导入符号 `AddSummaryInformationEntry` 的子串，不是
  独立的属性集名。
- **读侧 `MaxThumbnailProvider.dll`**（导出 `?LoadThumbnail@Thumbnails@MaxSDK@@...` 与
  `DLLLoadMaxThumbnail`）：`IPropertySetStorage::Open` 使用内嵌的 SummaryInformation FMTID
  常量（RVA `0x3280`）→ `ReadMultiple(propid=0x11)` → 校验 `vt==0x47`、`ulClipFmt==-1`、
  `cfFormat==3`，从 `pClipData+6/+8` 读宽高 → `SetMetaFileBitsEx(cbSize-16, pClipData+12)`
  → `PlayMetaFile` 到 32bpp DIBSection。读侧直接解析 CLIPDATA，DIB 由 GDI 播放 WMF 得到。
- **`MaxThumbnailShellExt.dll`**：COM 壳（导出 `DllRegisterServer`/`DllGetClassObject` 等），
  导入 `ole32!StringFromGUID2`、`SHELL32!SHChangeNotify`、AdvApi32 等，不含 SummaryInformation
  FMTID。它的宽字符串是 `gMaxThumbnailProvider.dll` 与 `DLLLoadMaxThumbnail`（后者与 Provider
  的导出对应）；安装目录里只有 `MaxThumbnailProvider.dll`、没有 `gMaxThumbnailProvider.dll`，
  所以 ShellExt 只能证明它是动态加载 provider 的 COM 壳，read 路径以 Provider 自身符号为准。

结论：写/读两端对同一套 `\x05SummaryInformation` + propid `0x11` + `VT_CF` + `cfFormat=3`
相互对应；Provider 的 FMTID 是常量（不是运行时传入），可直接按 16 字节搜到。

## 提取算法

1. `cfb`（默认 permissive 校验）只读打开 `.max`，先查根目录 `\x05SummaryInformation` 流的长度
   （`Stream::len()` 读目录项大小，上限 65 MiB），确认后才物化；读取另用 `take(size + 1)` 限流并核对
   实读字节数等于声明长度，不符一律报错。
2. 段 0 偏移取自流内 `0x2c`；属性表从段头（8 字节）之后开始，每项 8 字节（属性 id + 值偏移）。
3. 找 id=`0x11` 得值偏移——**相对段起点，不是流起点**。用下一个属性的起点或段尾限定属性范围。
4. 校验属性值头，读取 Max 宽高。WMF 不能超出属性范围或 `cbSize`，扫描上限用 WMF 自身的
   `mtSize`（字数）。部分 Max 自动备份的 `cbSize` 多计 8 字节，允许这一差值，但绝不读取下一项属性。
5. 在 WMF 里找 `META_STRETCHDIB`（`0x0F43`）。记录头 6 字节、参数 22 字节，
   `BITMAPINFOHEADER` 在记录起点 + 28；DIB 头与像素都不得越过该记录。
6. 校验 `biSize≥40`、`planes=1`、`comp=0`、`bitcnt∈{24,32}`、尺寸合理（≤4096）、
   宽高与 Max 头一致、`biSizeImage`（非 0 时）与行跨度一致；按 `biSize` 和可选调色板算出像素起点。
7. 解码：行跨度 `stride=align4(w*bitcnt/8)`，按 `pixel_off = biSize + clr_used*4` 定位像素，
   把 BGR（24 位）或 BGRX（32 位，丢弃第 4 字节）转为 RGB，正 `biHeight` 倒转行序、负 `biHeight`
   保持原序（输出统一为自上而下）。
8. 用 `png` crate 编码 RGB8 PNG（原生尺寸；不写 `Thumb::Image::Width` tEXt，KIO 的 `matches()`
   不会以「原图更大」为由拒绝）。

实现见 `packages/max-thumbnail-gen/src/`（Rust 单二进制 `max-thumbnail-render`，依赖 `cfb` + `png`）。
只接受上述 `VT_CF`/WMF/STRETCHDIB + 24/32bpp 组合；其他格式报错退出，不猜、不产出假图。

## 自设闸门

Provider 的读路径只校验 `vt==0x47`、`ulClipFmt==-1`、`cfFormat==3` 三项，随后把 `cbSize-16` 整段
交给 `SetMetaFileBitsEx` + `PlayMetaFile`，属性集解析也委托 ole32。下面这些校验本实现额外加码，
Provider 一个都没有，遇到即响亮失败（宁可拒绝，也不把未识别的字节猜成图）：

- `cbSize` 与 WMF `mtSize` 只容 0 或 +8 的差值；其它差值（含负值）一律拒绝；
- DIB 宽高必须等于 Max 宽高头；只接受 24/32bpp `BI_RGB`；边长 ≤4096；
- 属性表**任一项**的值偏移越界即整体失败（含与缩略图无关的属性），`PIDSI_THUMBNAIL` 重复即失败，
  段尾 4 字节对齐填充缺失只在 3 字节内容忍；
- 只读属性集的第 0 段——ole32 按 FMTID 定位，多段属性集可能因此漏读；
- `\x05SummaryInformation` 流上限 65 MiB。

Aldus placeable 头不在此列：Provider 的 `SetMetaFileBitsEx` 不接受它，带该头的输入在 `mtType`
校验处失败，本实现也不为它留分支。

## 关键注意点

- **值偏移相对段起点**：验证锚点——test.max 的 codepage（id=`0x01`）属性值起点在绝对
  `0x78`（`0x78` 是类型 `0x0002`，数值 65001 在 `0x7c`）；locale 属性（id=`0x80000000`）
  值起点在 `0x80`，数值 2052（zh-CN）在 `0x84`。按「相对流起点」解释会全错位。
- **无内嵌图**：无 `\x05SummaryInformation` 流或无属性 `0x11` → 提取失败（非零退出，不产出）。
- **尾随 6 字节是 WMF 的 `META_EOF` 记录**（size=3 words、function=0），不是属性集 footer。
  有些文件后面还有其他属性，所以不能用「流长 − 6」定位像素结束。
- **宽度 512 是默认值**，不是格式常量；解析时以 DIB 的 `biWidth` 为准并处理行 padding。

## KIO 6.32 调用契约

- `FilePreviewJob::standardThumbnailers()` 读取 `MimeType` 和 `Exec`（不读取 `TryExec`）；
  `ThumbnailerExpander` 先拆分命令，再展开 `%i %o %s`，所以带空格的路径仍是单个参数。
- `StandardThumbnailJob::start()` 预建 `%o`，在子进程退出码为 0 后用 `QImage` **按路径重新打开**。
  同目录原子替换符合这个契约；`FilePreviewJob::saveThumbnailData()` 负责最终缓存。
- `StandardThumbnailJob` 不转发子进程 `stderr`，只报告退出码或进程错误。要看提取器的详细诊断，
  可在终端直接运行 `max-thumbnail-render show <源 .max> <输出 .png>`。
- `FilePreviewJob` 有 5 秒超时，`StandardThumbnailJob::doKill()` 调用 `QProcess::kill()`；
  硬终止（SIGKILL）下来不及执行 Rust `Drop` 清理同目录 `.render-*` 暂存文件，它们随 `%o` 落在
  KIO 的临时目录内，由 KIO 在 `FilePreviewJob` 析构时一并清理。正常失败/成功路径都会清理暂存文件。

## CLI 与原子写入契约

`max-thumbnail-render show <源 .max> <输出 .png> [请求边长]`（请求边长忽略）由单个 Rust 进程完成
提取与落盘：先在目标同目录用 `O_EXCL` 创建 `.render-*` 暂存文件，PNG 写完并 flush 后 `fs::rename`
原子替换目标目录项（等价 `mv -fT`，不跟随末级符号链接）。提取或写入失败返回退出码 1、保留已有目标
不变并清理暂存文件；参数错误返回 2。源与目标同一文件（按设备号+inode 判断，跟随符号链接）、目标为
目录或以 `/` 结尾也拒绝写入。

## 实测

- 格式交叉验证：用 Wine 的 `SetMetaFileBitsEx` + `PlayMetaFile` 复刻 Provider 调用，test.max 与
  AutoBackup01 均逐像素一致；KIO 缓存中的 test.max 缩略图也与提取结果逐像素一致。
- 样本覆盖：本机 42 个 `.max`（含 `test.max`、AutoBackup01–10、中文路径 recover 文件与多语言
  StartupTemplates）中 40 个含内嵌图，2 个无 `PIDSI_THUMBNAIL` 的 recover 文件非零退出且不改动
  已有目标文件。
- 提取壁钟（本机无并发构建、`subprocess.run` 端到端计时含进程启动；11 个代表样本各 11 次取中位数）：
  约 8–53 ms（中位 31.5 ms）。
- 包闭包（`nix path-info -Sh`）：47.8 MiB、7 个 store 路径，二进制仅动态链接 libc 与 libgcc_s。
- 测试：`nix build` 在 `checkPhase` 跑 `cargo test`（`src/tests.rs` 覆盖各层边界与 2 万组确定性字节
  扰动防 panic）；`nix flake check` 的 `max-thumbnail-gen` check 验证 `.thumbnailer` 契约、退出码、
  符号链接与原子替换行为，夹具的期望 PNG 与独立实现（olefile + Pillow）逐像素核对过。
