---
name: photocraft-cli
description: >-
  Operate PhotoCraft with photocraft-cli (headless) or the live GUI control port to inspect,
  resize, crop, recompose, move elements, and export raster images and PSDs without non-uniform
  scaling. Use when the user asks to edit/export photos, posters, banners, or PSDs with
  PhotoCraft, needs exact physical dimensions (m/cm at a given PPI), wants flattened-image
  elements moved, or wants every step visible in the open PhotoCraft GUI window.
version: 1.0.0
tags:
  - photocraft
  - image-editing
  - photoshop
  - psd
  - cli
  - gui-automation
---

# PhotoCraft CLI / GUI Control

## 适用场景

- 用 `photocraft-cli` 批处理或离线修改图片、PSD、PNG、JPG。
- 需要按物理尺寸输出（如 3 m × 2 m @ 150 PPI）。
- 用户不允许非等比缩放，要求通过裁切、移动元素、重排来适配画幅。
- 文件已在 GUI 中打开，用户要求“每一步都看得见”。
- 需要在扁平化 JPG/PSD 中移动文字、Logo 等元素。

## 不可违反的原则

1. **绝不非等比缩放。** 不允许把 5:3 直接改成 3:2 的宽高。先统一比例，再等比缩放，再通过裁切/移动元素适配。
2. **先在当前打开的文档上检查，再动手。** 磁盘文件可能落后于 GUI 未保存状态；操作前先 `document.inspect` + `ui.screenshot`。
3. **用户要看过程时，连 GUI 控制端口。** `photocraft-cli run` 是独立 headless 进程，不会显示在 GUI 窗口里。
4. **不要用内容感知移动处理清晰排版文字。** 容易把字抹糊；优先独立图层移动 + 精确补背景。
5. **补背景色从当前文档采样。** `document.pixel` 返回 0–1 浮点值，乘 255 才是像素 RGB。不要拿导出的 JPEG 预览色当准。
6. **不动原始文件。** 输出另存；确认后再覆盖目标文件。用户叫停后立即停止修改。

---

## 1. 两种工作模式

### A. Headless：`photocraft-cli`

适合离线批处理、预览和验证。

```bash
# 看文档信息 / 图层 / 尺寸 / DPI
photocraft-cli info input.jpg

# 查看命令的精确 JSON 参数定义（优先于猜参数）
photocraft-cli commands
photocraft-cli commands image.imageSize
photocraft-cli commands layer.translate

# 打开文件，顺序执行命令并输出
photocraft-cli run input.jpg \
  --cmd image.imageSize \
  --params '{"width":17717,"height":11811,"units":"px","resolution":150,"resample":"lanczos"}' \
  --out output.jpg --quality 100 --jpeg-format optimized
```

`run` 的常用输出参数：

- `--out <file>`：目标文件；拒绝覆盖输入文件，除非 `--in-place`
- `--quality <1-100>`：JPEG/WebP 质量（1–100）
- `--jpeg-format baseline|optimized|progressive`
- `--metadata all|none|scrub`
- `--format <ext>`：显式指定格式（覆盖扩展名）
- `--tiff-compression lzw|zip`
- `--approve-high-memory`：大 PSD/PSB 导入确认

### B. Live GUI：控制正在打开的 PhotoCraft 窗口

需要用户看到每一步时使用。

```bash
# 先确认端口确实在听
lsof -i:9222
ss -ltnp | grep ':9222'

# 推荐：自己启动带控制端口和读写目录的 GUI
photocraft --control 9222 \
  --control-token-file /tmp/photocraft-control.token \
  --automation-read-root /home/lwa/Downloads \
  --automation-write-root /home/lwa/Downloads \
  /home/lwa/Downloads/file.psd
```

如果是用户已经从图形界面启动的 PhotoCraft，检查：

```text
~/.config/photocraft/agent-connection.json
```

其中包含 `pid`、`port`、`tokenFile`。读取 `tokenFile` 内容作为认证 token，不要把 token 写进脚本或文档。

**注意：`~/.config/photocraft/instance.json` 是单实例 IPC，不是自动化控制 API。不要拿它当控制端口。**

---

## 2. GUI 控制协议最小实现

首次请求认证，然后每次一行 JSON：

```json
{"id":"auth","method":"auth","params":{"token":"<64-hex-token>"}}
{"id":1,"method":"engine.execute","params":{"command":"document.inspect"}}
```

通用 Python 客户端模板：

```python
import json, socket

def connect():
    conn = json.load(open('/home/lwa/.config/photocraft/agent-connection.json'))
    token = open(conn['tokenFile']).read().strip()
    s = socket.create_connection(('127.0.0.1', conn['port']), timeout=10)
    s.settimeout(180)
    f = s.makefile('rwb', buffering=0)
    f.write((json.dumps({'id':'auth','method':'auth','params':{'token':token}}) + '\n').encode())
    reply = json.loads(f.readline())
    if not reply.get('ok'):
        raise RuntimeError(reply)
    return s, f

def control(method, params=None):
    s, f = connect()
    try:
        f.write((json.dumps({'id':1,'method':method,'params':params or {}}) + '\n').encode())
        return json.loads(f.readline())
    finally:
        s.close()

def engine(command, params=None, timeout=180):
    return control('engine.execute', {'command': command, 'params': params or {}})
```

常用方法：

| 方法 | 用途 |
| --- | --- |
| `engine.execute {command, params}` | 执行单个引擎/UI 命令 |
| `ui.inspect` | 看当前 UI、文档、活动层、选区、对话框 |
| `ui.screenshot` | 不传 `path` 返回 `{base64,width,height,mime}`；传 `path` 必须位于 automation write root 内 |
| `ui.key {key, ctrl?, shift?, alt?, command?}` | 发送按键 |
| `ui.menu.invoke {id}` | 触发菜单项（可能受 automation path 限制） |
| `app.open {path}` / `app.save {path?}` | 能力范围内的打开/保存 |

桌面 GUI 控制端的兼容性差异：

- `session.list`、`doc.render`、`doc.save` 在桌面控制端可能返回 `unknown method`。
- 读文档状态用 `engine.execute {"command":"document.inspect"}`。
- 读界面状态用 `ui.inspect`。
- 截屏用 `ui.screenshot`（省略 `path` 取 base64）。
- 保存到原目录前，启动 GUI 时就必须把目录放进 `--automation-write-root`；否则 `app.save` 会报 `automation path rejected`，`ui.menu.invoke {"id":"file.save"}` 也可能因 ambient path 被拒绝。此时让用户手动 Ctrl+S，或保存到允许目录。

---

## 3. 物理尺寸与比例计算

```text
像素 = 米 / 0.0254 × PPI
米   = 像素 / PPI × 0.0254
```

示例：3 m × 2 m @ 150 PPI

```text
宽 = 3.0 / 0.0254 × 150 = 17716.535 → 17717 px
高 = 2.0 / 0.0254 × 150 = 11811.024 → 11811 px
```

最终 `17717 × 11811 @150 PPI` ≈ `3.0001 m × 2.0000 m`。

检查输出：

```bash
photocraft-cli info output.jpg
file output.jpg
```

必须核对：`width`、`height`、`resolution`、格式、压缩质量。

整数像素舍入会造成极小的比例误差（例如 3:2 变成 1.50004:1），属于不可避免的舍入；但绝不能让源比例与目标比例明显不同却仍强行拉宽高。

---

## 4. 改画幅的正确流程

### 4.1 规则

1. 先确定目标比例（如 3:2）。
2. 先把源图裁剪成目标比例，再统一等比缩放。
3. 或先统一等比缩放，再扩展画布/移动元素补齐。
4. 检查缩放前后两个方向的比例因子是否近似相等。

### 4.2 示例：5:3 → 3:2

```text
原图      14997 × 8998   (5:3)
目标画幅  13497 × 8998   (3:2，宽少 1500 px)
等比放大  17717 × 11811  (宽高比 ≈ 3:2)
```

裁剪方式取决于主体位置：

- 右侧有机器手/人物等不能切的主体 → **优先从左侧裁**，保留右边缘。
- 左侧有出血文字 → 把文字/Logo 提取成独立层，再整体右移到新画幅内。

移动文字块后必须检查是否碰到右侧主体（蜜蜂、手、花瓣等）。必要时同时上移/下移文字块避让。

---

## 5. 扁平图片移动元素：首选“矩形复制 + 平移 + 补底”

适用于背景为纯色或近似纯色、目标元素在某个矩形范围内的场景。

### 步骤

1. 选中底层可见图层。

```json
{"command":"layer.select","params":{"layer":8}}
```

2. 框选包含目标元素的矩形（不要夹带其他主体）。

```json
{"command":"select.rect","params":{
  "x":350,"y":5900,"width":8870,"height":10250,
  "mode":"replace","antiAlias":false
}}
```

3. 复制为新图层并命名。

```json
{"command":"layer.new.layerViaCopy","params":{}}
```

返回 `{"layer": 14}`，随后：

```json
{"command":"layer.setProps","params":{"layer":14,"name":"中间文字与LOGO"}}
```

4. 平移新图层。

```json
{"command":"layer.translate","params":{"layer":14,"dx":0,"dy":-600}}
```

5. 回到原底层，重新框选同一矩形（`layerViaCopy` 或切换图层后选区通常会丢失）。

```json
{"command":"layer.select","params":{"layer":8}}
{"command":"select.rect","params":{"x":350,"y":5900,"width":8870,"height":10250,"mode":"replace","antiAlias":false}}
```

6. 用从当前文档采样的背景色补掉原位置。

```json
{"command":"document.pixel","params":{"x":3500,"y":6000}}
```

返回值为 0–1 浮点 RGBA，乘 255 得颜色。例如 `[0.545098,0.760784,0.878431,1]` → `#8bc2e0`。

```json
{"command":"edit.fill","params":{"contents":"color","color":"#8bc2e0"}}
```

7. 取消选区并验证。

```json
{"command":"select.deselect","params":{}}
{"command":"document.inspect","params":{}}
```

### 为什么优先用矩形复制

- 文字边缘不会被蒙版/颜色范围误伤。
- 没有抗锯齿残影和蒙版黑边。
- 在纯色背景上补色后接缝完全不可见。

前提：矩形边界必须落在空白背景中，且不能碰到底部草地、机器人等其他元素。

---

## 6. 文字/Logo 位于渐变背景时的抠取方法

### 6.1 用 `select.colorRange` 反选背景，不要用 `select.sky`

`select.sky` 对清晰排版图通常只能得到较粗的区域蒙版，文字边缘会粘连，不适合抠字。

推荐：

1. 在背景的多个位置采样（覆盖左、中、右渐变）。
2. `select.colorRange`，`fuzziness` 约 30–40。
3. `select.inverse`。
4. `select.lasso`（`polygonal:true`, `mode:"intersect"`）限定只保留目标文字区域。
5. `layer.new.layerViaCopy` 复制文字到透明图层。
6. 移动文字层。
7. 原背景上的旧文字用匹配的渐变层或纯色填充补掉。

示例：

```json
{"command":"select.colorRange","params":{
  "select":"sampledColors",
  "points":[[417,417],[5832,417],[7915,417],[8332,417],[8748,417],[9165,417],[9581,417],[13331,417]],
  "fuzziness":35,
  "mode":"replace",
  "sampleAllLayers":false
}}
```

```json
{"command":"select.inverse","params":{}}
{"command":"select.lasso","params":{
  "mode":"intersect","polygonal":true,"antiAlias":true,
  "points":[[792,875],[12498,875],[12498,3041],[8915,3041],[8915,4541],[4916,4541],[4916,7207],[792,7207]]
}}
```

### 6.2 用 Gradient Fill 补洞时要扩蒙版

```json
{"command":"gradient.fill.create","params":{
  "from":[833,0],"to":[13747,0],"style":"linear",
  "stops":[[0.0,"#8bc2e0"],[0.5161,"#8bc2e0"],[0.5806,"#92c5e2"],[0.6452,"#9ecce4"],[1.0,"#9fcbe4"]],
  "dither":true,"opacity":100,"mode":"normal"
}}
```

它会创建一个被当前选区遮罩的纯色/渐变填充层。若只在选区核心区域生效，原文字的抗锯齿边缘会留下淡淡描边。解决：

- 把该图层的蒙版作为选区载入
- `select.modify.expand` 扩展 6–10 px
- 切到该层蒙版并填白

```json
{"command":"select.loadSelection","params":{"channel":"mask","layer":4,"operation":"new"}}
{"command":"select.modify.expand","params":{"radius":8}}
{"command":"layer.select","params":{"layer":4}}
{"command":"channel.target.layerMask","params":{}}
{"command":"edit.fill","params":{"contents":"color","color":"#ffffff","target":"mask"}}
{"command":"channel.target.composite","params":{}}
{"command":"select.deselect","params":{}}
```

### 6.3 不要用 Content-Aware Move 移动清晰文字

`paint.contentAwareMove` 处理文字选区时会把文字重采样成模糊涂抹状；照片杂物可以试，排版文字不要用。

---

## 7. 常用命令速查

### 图像尺寸与画布

```json
{"command":"image.imageSize","params":{
  "width":17717,"height":11811,"units":"px","resolution":150,
  "scaleStyles":true,"resample":"lanczos"
}}
```

`resample` 可选：`automatic|preserveDetails|bicubicSmoother|bicubicSharper|bicubicAutomatic|bicubic|nearest|bilinear|lanczos|none`。

```json
{"command":"image.canvasSize","params":{
  "width":17717,"height":11811,"units":"px",
  "anchor":"center","extensionColor":"transparent"
}}
```

```json
{"command":"image.crop","params":{
  "x":250,"y":0,"width":13497,"height":8998,
  "deleteCroppedPixels":true
}}
```

`image.crop` 还可以同时给 `targetWidth`/`targetHeight` 重采样，但若要求严格比例，通常分开做裁剪和缩放更清晰。

### 选区与图层

```json
{"command":"select.rect","params":{"x":0,"y":0,"width":1000,"height":1000,"mode":"replace","antiAlias":false}}
{"command":"select.inverse","params":{}}
{"command":"select.deselect","params":{}}
{"command":"layer.new.layerViaCopy","params":{}}
{"command":"layer.select","params":{"layer":8}}
{"command":"layer.setProps","params":{"layer":14,"name":"文字与LOGO"}}
{"command":"layer.translate","params":{"layer":14,"dx":0,"dy":-600}}
{"command":"layer.list","params":{}}
```

### 填充与像素读取

```json
{"command":"edit.fill","params":{"contents":"color","color":"#8bc2e0"}}
{"command":"document.pixel","params":{"x":3500,"y":6000}}
{"command":"document.inspect","params":{}}
```

`edit.fill` 需要当前选中 `target` 图层和选区；切换图层后选区可能丢失，需要重新 `select.rect`。

---

## 8. 大尺寸 PSD 的注意事项

### 8.1 内存

例：`9449 × 23622` = 2.23 亿像素，300 PPI，4 通道。

- 文件几百 MB，完整解码可能需要数 GB 内存。
- GUI 已打开该文件时，**不要**再起 headless `photocraft-cli info/run` 解码同一文件，容易 OOM 或严重换页。
- 优先在 GUI 控制端直接操作。
- 检查资源：`free -h`，`ps -p <pid> -o pid,rss,%mem,cmd`。
- 大图层复制/填充后等 1–2 秒再验证。

### 8.2 内存不够时直接读 PSD 头/图层记录

PSD header 前 26 字节即可得到宽高、通道、位深、模式：

```text
8BPS | version | channels | height | width | depth | mode
```

也可以只解析 Layer and Mask Information 段的图层记录（名称、bounds、可见性、混合模式），不需要解码像素。适合在 headless 因内存打不开 PSD 时确认图层结构。

---

## 9. 实战案例

### 案例 A：`签到处5：3.jpg` → 3 m × 2 m

- 原图 `14997 × 8998`，5:3，150 PPI。
- 目标 3:2 → `17717 × 11811 @150 PPI`。
- 错误做法：直接给 `image.imageSize` 同时传目标宽高，导致非等比拉伸。
- 修正做法：
  1. 提取左侧文字/LOGO 为独立图层；
  2. 将文字层移动；
  3. 用匹配天空的渐变层补底，蒙版扩展 8 px 消除描边；
  4. 裁成 3:2（13497 × 8998），再 Lanczos 等比放大到 17717 × 11811；
  5. JPEG 质量 100 导出。
- 后续反馈：右侧机器手被裁太多 → 改为从左侧裁切保留右边缘，并重新安排文字位置。

### 案例 B：`x展架3.psd` 移动中间文字与 Logo

- 文档 `9449 × 23622`，300 PPI，约 223 MP。
- 可见内容基本合并成背景层；天空背景为纯色 `#8bc2e0`。
- 中间主标题、橙色信息条、QSL Logo、主办/承办说明整体上移 600 px：
  - `select.rect` 框选矩形
  - `layer.new.layerViaCopy` 建独立层
  - `layer.translate dy=-600`
  - 底层同矩形 `edit.fill #8bc2e0`
- 又对右上角三个机构 Logo 做同样处理并上移 600 px。
- 结果图层：`中间文字与LOGO`、`右上角LOGO`、`Background copy 2`、隐藏的 `Background`。
- 验证：`document.inspect` 看 bounds、`ui.screenshot` 看构图。
- 保存限制：GUI 启动时未把 Downloads 加入 automation write root，自动化保存被拒绝，最终由用户手动保存。

---

## 10. 验证清单

- [ ] 打开/操作前先 `document.inspect`，确认当前文档、尺寸、活动图层、选区。
- [ ] 用户说“当前打开的文件”时，先从 GUI 控制端读实时文档，不假设磁盘文件与 GUI 同步。
- [ ] 改画幅前计算并核对两个方向的比例因子。
- [ ] 移动元素的矩形不包含其他主体。
- [ ] 补底色从 `document.pixel` 取当前文档真实颜色。
- [ ] 复制/切层后重新建立选区再填充。
- [ ] 渐变填充补洞时扩展蒙版 6–10 px，避免抗锯齿残影。
- [ ] 操作后 `ui.screenshot` 检查整体构图。
- [ ] 输出后 `photocraft-cli info` + `file` 检查宽高、DPI、格式。
- [ ] 大 PSD 不在 GUI 已打开时重复 headless 解码。
- [ ] 不覆盖原始文件；清理临时预览。
- [ ] 用户说停就停，不再改图。

---

## 11. 一句话流程

**判断 headless 还是 GUI → 查实时文档 → 算物理尺寸与比例 → 先统一比例 → 扁平图用矩形复制/平移/精确补色 → 截图与 `document.inspect` 验证 → 合规保存。**
