# 3ds Max 崩溃排查：MUI 卫星资源未按卫星模块解析（user32!LoadStringW 访问违例）

> 日期：2026-12-18
> 对象：3ds Max 2026（28.3.0.30732，CHS）跑在补丁版 Wine 12.0-rc1 上
> （`WINEPREFIX=~/.wine-3dsmax`）。
> 崩溃日志：[run-20261218-212754.log](/home/lwa/.local/state/wine-3dsmax/logs/run-20261218-212754.log)，
> 崩溃转储：[3dsmax_minidump.dmp](/home/lwa/.wine-3dsmax/drive_c/users/lwa/AppData/Local/Temp/3dsmax_minidump.dmp)。

---

## 1. 问题现象

- 2026-12-18 21:55:38，进程 PID `0x232`（主线程 TID `236`）崩溃；`Max.log` 记录
  `Minidump file written to location 'C:\users\lwa\AppData\Local\Temp\3dsmax_minidump.dmp'`。
- CER 记录：当前文档 `9x6永捷.max`，`current_session_length=1665`，最后命令包含
  `Tools: 材质编辑器切换`、`Render: 渲染设置...`。崩溃发生在打开材质编辑器附近。
- 目标运行日志本身没有异常栈：默认 `WINEDEBUG=-all,err+all,err-dcomp` 不含 `+seh`，
  未处理异常不会写入 `run-*.log`；日志也在崩溃处截断，没有 `exit N`。

## 2. 根因

崩溃点在 Wine 的 `LoadStringW`，由 `Shellac.dlt` 查询自身的字符串资源触发：

```
user32.dll+0x41140: movzwl (%r12), %ebx
异常码 0xc0000005（读），访问地址 0x6f656580a0ee
```

- 调用方：`Shellac.dlt+0x3390` → `LoadStringW(hInstance=Shellac 基址,
  resource_id=3, buffer=Shellac+0xab20, cchBufferMax=0x100)`；返回地址为 `Shellac.dlt+0x33c0`。
- `Shellac.dlt` 主模块没有 `RT_STRING`，语言中性模块的字符串在
  `stdplugs/zh-CN/Shellac.dlt.mui` 中，类型 `6`、名称 `1` 的资源数据 RVA 是 `0x166c`，
  ID 3 的内容是 `Shellac Material (Autodesk)`。
- 仓库给 Wine 打的上游补丁 0004
  （`kernelbase: Fall back to MUI satellite files in FindResourceExW`）让 `FindResourceW`
  成功返回了 MUI 卫星中的资源项；但随后的 `LoadResource(instance=Shellac, hrsrc)` 没有把基址
  切换到 MUI 卫星，仍按 `Shellac 基址 + 0x166c` 计算数据指针。
- 于是 `LoadStringW` 从 `0x6f65657e166c` 开始按资源字符串表的长度字步进，读取到的不是字符串
  长度而是代码/只读数据：

| 步进 | 地址 | 所在模块 | 读到的长度字 |
|---|---|---|---|
| 起点 | `0x6f65657e166c` | `Shellac.dlt+0x166c` | `0xcccc` |
| 1 | `0x6f65657fb006` | `qsvgicon.dll+0x1006` | `0x020d` |
| 2 | `0x6f65657fb422` | `qsvgicon.dll+0xb422` | `0x7665` |
| 3 | `0x6f656580a0ee` | 未映射 | 读取时崩溃 |

用磁盘上的 `Shellac.dlt` 与 `qsvgicon.dll` 字节按相同步进模拟，终点与 minidump 中的
访问地址 `0x6f656580a0ee` 完全一致，确认了错误指针来源。

## 3. 补丁缺陷

问题出在补丁 0004 的 `dlls/kernelbase/loader.c` 中 `get_resource_module()`
（Wine 源码位于 `/nix/store/m3450lhb9phl9xsw9pjri0gqm46a8l2a-source` 的
`patches/wine-11.0/0004-kernelbase-Fall-back-to-MUI-satellite-files-in-FindR.patch`）：

```c
LIST_FOR_EACH_ENTRY( sat, &mui_satellite_list, struct mui_satellite, entry )
{
    if (sat->module != module || !sat->mui) continue;
    if ((void *)((ULONG_PTR)sat->mui & ~3) == mbi.AllocationBase) ret = sat->mui;
    break;
}
```

1. 只比较 `sat->module`，**不比较 `sat->timestamp`**。Wine 会复用已卸载模块的地址，
   同一基址若之前被另一个带 MUI 卫星的模块占用过，链表中会留下旧条目；
2. 找到第一条同基址条目后**无条件 `break`**，即使 `mbi.AllocationBase` 并不匹配，
   导致找不到当前模块真正的卫星，`ret` 保持为原 `module`；
3. `LoadResource()` 随后退回用主模块基址解析卫星资源的 `OffsetToData`，指针越界，
   最终在 `LoadStringW` 里崩溃。

同类隐患：`get_mui_satellite()` 在 `HeapAlloc(sizeof(struct mui_satellite))` 失败时直接
返回刚加载的 `mui` 而不写入链表；此时 `FindResourceW` 能返回卫星资源项，但
`LoadResource` 查不到链表条目，同样会退回主模块基址。

## 4. 复现与验证

- 用当前补丁版 Wine 临时建 prefix，构造语言中性 DLL + `zh-CN\<name>.dll.mui` 卫星，
  正常单模块场景下 `LoadStringW` 能回退到卫星并返回字符串；
- 先加载带卫星的 DLL A（使其加入 `mui_satellite_list`），`FreeLibrary(A)` 释放地址，
  再加载 DLL B 复用同一基址；B 的 `LoadStringW` 因链表先命中 A 的旧条目而失效，
  复现了同样的 `LoadResource` 不切卫星行为；
- 把真实 32 位 `Shellac.dlt.mui` 作为卫星文件测试也正常，排除了 32 位数据文件映射本身
  无法匹配 `VirtualQuery` 的怀疑。

## 5. 尚未闭环

- minidump 只包含线程栈等内存，不含 `kernelbase.dll` 的 `.data` 页，无法直接读出崩溃时的
  `mui_satellite_list`，因此“当时确实存在同基址旧条目”缺少直接内存证据；
- 另一个理论原因是 `get_mui_satellite()` 的 40 字节 `HeapAlloc` 失败导致卫星未入链表，
  但系统/日志没有 OOM 迹象，且 3ds Max 其他分配正常，可能性低；
- `docs/wine-3dsmax-mixed-language.md` 第 7 节里“Wine 不解析应用目录 MUI 卫星”的说法只针对
  3ds Max 自身 resmgr 资源；插件直接调用 `LoadStringW` 的路径现在会走补丁 0004 的 MUI 回退，
  本次崩溃正发生在这条路径上。

## 6. 修复方向（尚未实施）

在 `get_resource_module()` 中按当前模块 `nt->FileHeader.TimeDateStamp` 过滤，并在分配基址
匹配后才返回、不要在第一条同基址条目的不匹配处提前 `break`：

```c
LIST_FOR_EACH_ENTRY( sat, &mui_satellite_list, struct mui_satellite, entry )
{
    if (sat->module != module || sat->timestamp != nt->FileHeader.TimeDateStamp || !sat->mui)
        continue;
    if ((void *)((ULONG_PTR)sat->mui & ~3) == mbi.AllocationBase)
    {
        ret = sat->mui;
        break;
    }
}
```

另外，`get_mui_satellite()` 在 `HeapAlloc` 失败时应释放刚加载的卫星并返回 `0`，让
`FindResourceW` 明确失败，而不是返回一个 `LoadResource` 无法解析的孤立句柄。

实施时建议以本地补丁文件加入 `packages/wine-3dsmax/`（并在 `default.nix` 的 `postPatch`
里按现有 12.0 补丁的方式应用），重建后复跑单模块与同基址重载两个场景再确认。
