# 验证 DSH 是否接受 `file:` 形式的 dsh-purge 依赖

## 为什么需要这份流程

线上症状是"每次插件安装都卡 5.5 分钟后失败"，根因已定位：profile 里 `dsh-purge-community`
的依赖写成浮动的 `releases/latest/download/...`，而 `pnpm-lock.yaml` 钉的是旧版 sha512，
上游一发版就恒不匹配，pnpm 退避重试 6 次后 exit 1。

修法分两层：Nix 侧把 tarball 钉成 `fetchurl` 固定版本，再用 `dsh-profile-sync` 把 profile
里的 spec 收敛成 `file:/nix/store/…-dsh-purge-community-<ver>.tgz`。第二层改的是 DSH 读的
运行时数据，**"DSH 启动时到底认不认 `file:` 依赖"只能实测**——本地已验证到"能解析、能启动"，
换成别的 DSH 版本或别的 harness 时需要重跑本流程。

## 判定标准（三层，任一层失败都不算通过）

| 层 | 判据 |
|---|---|
| L1 解析 | `--dump-config` 退出码 0，输出含 `patched by dsh-purge-community` 与 `- id: dsh-purge` |
| L2 启动 | 宿主打印 `dsh web: http://127.0.0.1:<port>/?token=…`，并有 purge 的兼容性提示行 |
| L3 服务 | 对 L2 的 URL 发 GET，返回 3xx |

## 四条隔离原则（不遵守会污染正在跑的会话，或直接跑不起来）

1. `DSH_HOME` 指到临时目录：否则会和线上会话抢 `sessions/`、`logs/`、`.credentials.yaml`。
2. profile 目录**不能叫 `desktop`**：CLI 直接拒绝（`profile "desktop" is managed exclusively
   by the Electron application`），这也是本流程把副本改名 `probe` 的原因。
3. 首次启动会尝试打开默认浏览器，加 `--no-open`；停进程要用**启动时记下的 PID**，不要用
   `pkill -f '… profile probe'`——该模式也会命中你自己那条 bash 命令行，把自己杀掉。
4. **不要直接 exec 镜像里的 `dsh-desktop-next`**：那份 ELF 从 `/lib` 找系统库，而 `/lib` 只有
   FHS 里才有，普通 shell 会报 `libglib-2.0.so.0: cannot open shared object file`。镜像自带的
   `runtime/x64/primary-runtime/dependencies/node/bin/node` 是同一个毛病（`ldd` 显示
   `libstdc++.so.6 => /lib/libstdc++.so.6`），所以驱动一律用 nixpkgs 的 node。另注意普通 node
   读不了 `app.asar`，要指向镜像里 asar 解包出的 `resources/app/`。

## 准备

```bash
cd /path/to/nix-config
MIRROR=$HOME/.local/state/dsh-desktop-mirror
# 用 nixpkgs 的 node：镜像里的 ELF 都从 /lib 找库，普通 shell 跑不起来
NODE=$(nix build --no-link --print-out-paths nixpkgs#nodejs)/bin/node
CLI=$MIRROR/resources/app/lib/desktop-cli.js   # asar 解包树，普通 node 读不了 app.asar
# 探针放 $HOME 下而不是 /tmp：pnpm 的 store 解析（dist 里 storePathRelativeToHome）先试
# 从项目目录硬链接到 $HOME 的 store；跨设备做不到时改用它算出的 <项目所在挂载点>/.pnpm-store，
# 并每次重跑都 Recreating node_modules。探针落 /tmp 就会走这条路，测到的不是真实 store 行为。
PROBE=$HOME/.dsh/dsh-probe-home

# 固定版本 tarball 的 store 路径；store 名必须保留 .tgz 后缀，
# 否则 pnpm 会把 file: 当目录而不是 tarball
TARBALL=$(nix build --no-link --print-out-paths .#dsh-purge-community)
case "$TARBALL" in
  *.tgz) : ;;
  *) echo "store 名丢了 .tgz 后缀：$TARBALL"; exit 1 ;;
esac

mkdir -p "$PROBE/profiles"
cp -a "$HOME/.dsh/profiles/desktop" "$PROBE/profiles/probe"

# 把 spec 收敛到 file:<store 路径>；lock 的残留旧条目由 install 自行重建，无需手改
DSH_PROFILE_DIR=$PROBE/profiles/probe dsh-profile-sync

# 收窄 bundle：只留 base、web-app 和 purge。
# 全量 bundle 会连带起 agents-anywhere / browser-cdp 等有外部副作用的插件。
python3 - "$PROBE/profiles/probe/package.json" <<'PY'
import json, sys, pathlib
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["dsh"]["profile"]["bundles"] = [
    "@deepseek-ai/dsh-base", "@deepseek-ai/dsh-web-app", "dsh-purge-community",
]
p.write_text(json.dumps(d, indent=2, ensure_ascii=False) + "\n")
PY
```

## L1：只解析、不启动

```bash
DSH_HOME=$PROBE timeout 90 \
  "$NODE" "$CLI" --profile probe --dump-config \
  > /tmp/probe-dump.txt 2>&1
echo "EXIT=$?"
grep -n 'patched by dsh-purge-community\|id: dsh-purge' /tmp/probe-dump.txt
```

出现 `patch: entry "…" not found` 之类告警属正常：收窄 bundle 后，profile 自带
`cordis.patch.yml` 里指向未启用条目的锚点自然找不到，与 `file:` 无关。

## L2 + L3：真启动

```bash
DSH_HOME=$PROBE timeout 60 \
  "$NODE" "$CLI" --profile probe --no-open \
  > /tmp/probe-boot.log 2>&1 &
HOSTPID=$!
sleep 25

grep -a 'dsh web:\|dsh-purge-community' /tmp/probe-boot.log
PORT=$(grep -o '127.0.0.1:[0-9]*' /tmp/probe-boot.log | head -1 | cut -d: -f2)
if [ -n "$PORT" ]; then curl -s -o /dev/null -w 'http=%{http_code}\n' "http://127.0.0.1:$PORT/"; fi

kill "$HOSTPID" 2>/dev/null || true
```

`--no-open` 之外的参数交给 profile 自己的 app；`--profile` 后的 `probe` 就是
`$DSH_HOME/profiles/probe`。

## 本次实测记录（2026-12-08，redmi，DSH 0.2.2-rc.5 / desktop 2.0.24-next）

- `dsh-profile-sync`：`dsh-purge-community 1.7.20 → 1.7.26`，`Done in 1.9s`
- L1 `--dump-config`：**EXIT=0**，536 行，命中
  `# == @deepseek-ai/dsh-base, patched by dsh-purge-community`、`- id: dsh-purge`、
  `- id: dsh-purge-redteam`
- L2 启动：`[dsh-purge-community] DSH 0.2.2-rc.5 未在已验证清单内：仍可应用…` 与
  `dsh web: http://127.0.0.1:3080/?token=…`
- L3：`http=303`
- 结论：**DSH 接受 `file:` 依赖，purge 1.7.26 可正常加载**

### 踩坑记录：`libglib-2.0.so.0: cannot open shared object file`

第一版 `dsh-profile-sync` 用 `ELECTRON_RUN_AS_NODE=1 <镜像>/dsh-desktop-next …pnpm.mjs install`
调 pnpm，在 agent 沙箱（本身就是 FHS）里跑得通，落到普通 shell 就报上面的错——那份 ELF 靠 FHS
提供系统库。**镜像自带的 node 运行时也是同一个毛病**（`ldd` 显示
`libstdc++.so.6 => /lib/libstdc++.so.6`，`/lib` 只在 FHS 内存在），所以别试图用它绕过：

```bash
# 不可用：镜像自带 node 同样从 /lib 找库，普通 shell 里跑不起来
"$MIRROR/resources/runtime/x64/primary-runtime/dependencies/node/bin/node" --version
```

最终驱动一律用 nixpkgs 的 node（自带 rpath，任何 shell 都能跑），只保留镜像里那份 pnpm：

```bash
NODE=$(nix build --no-link --print-out-paths nixpkgs#nodejs)/bin/node
"$NODE" "$MIRROR/resources/app.asar.unpacked/node_modules/pnpm/bin/pnpm.mjs" --version  # 11.28.5
```

顺带确认：pnpm 不需要 `--expose-internals`，去掉也能跑。

### 踩坑记录：`ERR_PNPM_ABORTED_REMOVE_MODULES_DIR_NO_TTY`

换成 `file:` 之后，lock 的 importer 与 packages 条目会短暂不一致，pnpm 判定要重建
`node_modules`，而它默认要求 TTY 确认，非交互调用直接中止。非交互脚本必须显式关掉：

```bash
"$NODE" "$PNPM" --config.minimumReleaseAge=0 --config.confirmModulesPurge=false \
  install --no-frozen-lockfile
```

这是换 spec 形式的一次性代价：实测重建后 `Done in 17.8s`（store 已预热），之后命中 lock 是
秒级；store 冷时首次会重下整棵树，耗时取决于带宽与镜像。

### 决策记录：sync 不手写 lock 修补

早期 `dsh-profile-sync` 曾用 awk/sed 删 lock 里旧的 `dsh-purge-community@…` 块、改 importer
两行。源码级实验证明这是多余的——只要 `package.json` 的 spec 指对，`pnpm install --no-frozen-lockfile`
会以 manifest 为权威重建 lock，且**不会重新下载已废弃的 URL**。三个场景（最小 profile +
真实 226 包 profile）均确认：

| 迁移方向 | lock 里旧块 | 结果 |
|---|---|---|
| `file:` → `file:`（升级到新 store 路径） | 旧 file: 块 | 自清理，1.8s，`downloaded 0` |
| http 固定 URL → `file:` | http 块（integrity 正确） | 自清理，`downloaded 0` |
| http `latest` URL → `file:` | http 块（integrity 已失效） | 自清理，**不下载 https**，`downloaded 0` |

第三行正是线上最初的故障现场：之前误以为"残留脏 https 块会让 pnpm 继续下载并重试失败"，
所以写了 awk/sed；实际只有 manifest 还指向 https 时才会下载校验，manifest 改成 `file:` 后
pnpm 直接丢弃残留块。结论：删掉手写锁修补，交给 pnpm，更简单也更不易错。

## 本流程覆盖不到的部分

桌面 Electron 主进程那条链路（market 在 `desktop` profile 上装卸插件）没法在 CLI 里复现，
因为 `desktop` 这个名字被应用独占。要验证它，只能在 `nixos-rebuild switch` 后从 UI 触发一次
插件升级，然后看 `~/.dsh/logs/plugin-operations/operations.jsonl` 里该次操作是否
`exitCode: 0` 且耗时在秒级。

## 清理与回滚

```bash
kill "${HOSTPID:-0}" 2>/dev/null || true
rm -rf "$HOME/.dsh/dsh-probe-home" /tmp/probe-dump.txt /tmp/probe-boot.log
```

探针在 `$HOME/.dsh/dsh-probe-home`。不放 `/tmp` 的理由有两条：pnpm 在项目与 `$HOME` 不同
文件系统时会改用 `<项目挂载点>/.pnpm-store`（`/tmp` 下即 `/tmp/.pnpm-store`，实测会打印
`The store at … is not used because packages cannot be hard linked`），那样测到的不是真实
store 行为；且本仓 `boot.tmp.cleanOnBoot` 会在重启时清空 `/tmp`。日志类临时文件仍留 `/tmp`，
重启自清。

真 profile 的改前备份**由 `dsh-profile-sync` 自己产生**，落在持久路径：

```
~/.dsh/sync-backups/<profile 名>-<UTC 时间戳>/{package.json,pnpm-lock.yaml}
```

只保留最近 5 份。回滚就是把这两个文件拷回 profile 再启动 DSH；`dsh-profile-check` 会重新
报出浮动 spec，等于回到未修状态。**不要把手写备份放 `/tmp`**：`cleanOnBoot` 会在重启时清掉它，
需要回滚时备份已经没了。
