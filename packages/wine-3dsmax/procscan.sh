# shellcheck shell=bash
# 被 source：按 exe 名字找本机跑着的 3dsmax.exe（wine-3dsmax.sh 的 cleanup/running、
# set-ui-language.sh 等需要判断"Max 是否在跑"的脚本共用这一份实现）。
#
# 为什么只按名字、不判 WINEPREFIX 归属：归属要看 /proc/<pid>/environ，而 yama ptrace_scope=1
# 下非子孙进程的 environ 一律 EACCES（实测），从终端或桌面项起的实例根本读不到，按归属判只会把
# 真实例漏掉。多算不会误伤——调用方唯一的动作是按本 prefix 的 `wineserver -k`（锁按 prefix 目录
# 命名，见 dlls/ntdll/unix/server.c 的 init_server_dir），它天生只作用于 WINEPREFIX 那一个。
#
# 契约：无论有没有命中都返回 0。调用方（各脚本的守卫）在 set -e 下直接
# `pids=$(procscan_pids …)`，返回值一旦变成"没找到就非 0"，各调用点的控制流会静默改变。
procscan_pids() {
  local want=$1 dir a
  for dir in /proc/[0-9]*; do
    a=
    { IFS= read -r -d '' a <"$dir/cmdline"; } 2>/dev/null || continue
    [[ ${a##*[\\/]} == "$want" ]] && printf '%s\n' "${dir#/proc/}"
  done
  return 0
}

# 读 /proc/<pid>/stat 的字段，只用 bash 内建、不引 awk/gawk——wrapProgram 的 PATH 里没带它，
# 宿主缺 awk 时 `$(awk …)` 会整套静默失败，reap 段把每个进程都 `|| continue` 掉、一个也收不掉，
# 反把"收干残留"变成"假装收干"。定位技巧：comm（第 2 字段）括在括号里、本身可能含空格与
# 右括号，故先剥到它之后，此刻行首才是 state（idx 0），其后 ppid（idx 1）……按需取。
procscan_stat_field() {
  local pid=$1 idx=$2 line rest i f=
  # 2>/dev/null 要放在 < 之前：重定向从左到右按序建立，若进程恰好刚退、stat 已消失，打开错误的
  # 那句"没有那个文件或目录"得在 stderr 被吞掉后才发生，否则会漏到 kill 的输出里（等待循环里常见）。
  { IFS= read -r line; } 2>/dev/null <"/proc/$pid/stat" || return 1
  # 贪婪匹配：comm 自身可能含 ") "（实测可构造出 comm='a) b'），用最短匹配会提前截断、
  # 把 state 读成 comm 的尾巴，进程就判不成 T。取最后一个 ") " 之后才是真正的字段起点。
  rest=${line##*) }
  for ((i = 0; i <= idx; i++)); do
    f=${rest%% *}
    rest=${rest#*' '}
  done
  printf '%s\n' "$f"
  return 0
}

# 路径归一：PATH 上命中的常是 ~/.nix-profile/bin/wine-3dsmax 这类 profile 路径，argv[1] 记的是
# "怎么被 exec 的"那一串，不是 store 真路径；只有 readlink -f 才落到同一份。归一后才能放心
# 用相等比较，否则按字符串写死哪个形态都有漏网（实测两种入口的 argv[1] 不同）。
# 这里的路径都来自 $out，正常存在；万一被 GC 掉，readlink -f 对"父目录不存在"的路径会返回 1
# （它只容忍最后一段缺失，这与 realpath -m 的"任何组件都可缺"不同），于是走 || printf 回退成
# 原字符串——对规范 store 路径回退值与真值相同，无害。真正的风险是 readlink 本身不在 PATH，
# 那会让归一静默退化成字符串直比、收干变空，故显式挡住，而不是给了个"看着能跑"的 fallback。
procscan_resolve() {
  command -v readlink >/dev/null || {
    echo "procscan: PATH 里没有 readlink，无法归一启动壳路径" >&2
    return 1
  }
  readlink -f -- "$1" 2>/dev/null || printf '%s\n' "$1"
}

# 按"解释器 + 脚本路径"精确找进程。看整条 cmdline 而不是第一个参数：启动壳都是
# `bash <入口或脚本路径> [参数…]` 起的，路径在 argv[1]。用精确相等而非子串——子串会把 vim
# （参数里带着同一路径）和 `bash -c '<脚本文本>'` 一并算进来，而 `wine-3dsmax kill` 自己的
# 命令行里就带着那个路径，按子串匹配会把自己 TERM 掉（实测）。
# 两边都归一后再比：want 是 store 真路径，argv[1] 却可能是 profile 路径，直接比字符串会漏。
procscan_pids_script() {
  local want=$1 real base dir a0 a1 raw args
  # 归一失败（readlink 不在 PATH）时直接返回 1：继续用空 real 去比，`[[ x == "" ]]` 会漏掉
  # 全部候选，看起来就是"没找到"。reap 那边改用命令替换就是为了接住这个退出码。
  real=$(procscan_resolve "$want") || return 1
  # want 恒为 $root 下的规范路径（$out 本身无符号链接），归一后 basename 不会变，
  # 所以只取一次 base，不必再算 real 的 basename 做第二分支。
  base=${want##*/}
  for dir in /proc/[0-9]*; do
    args=()
    { mapfile -d '' -t args <"$dir/cmdline"; } 2>/dev/null || true
    (( ${#args[@]} >= 2 )) || continue
    a0=${args[0]##*/}
    [[ $a0 == bash* || $a0 == sh ]] || continue
    # 先按 basename 粗筛（纯 bash，不起子进程），再对少数候选做 readlink。逐进程 readlink
    # 会给机器上每个 bash 各起一次外部命令，代价比筛掉 99% 候选值这个便宜。
    a1=${args[1]}
    raw=${a1##*/}
    [[ $raw == "$base" ]] || continue
    [[ $(procscan_resolve "$a1") == "$real" ]] || continue
    printf '%s\n' "${dir#/proc/}"
  done
  return 0
}

# 自身与祖先 pid（每行一个）。收进程前要排除整条链：运行 `wine-3dsmax kill` 的那个进程
# 本身就是启动壳，按路径扫一定会扫到自己。BASHPID 取的是当前 shell 的真 pid，
# $$ 在命令替换的子 shell 里仍是父 shell 的 pid，用前者才不会把链算错。
procscan_self_chain() {
  local p=${BASHPID:-$$} pp
  while [[ -n $p && $p != 0 ]]; do
    printf '%s\n' "$p"
    # 读不到 ppid 是真异常（/proc 读不到或进程刚没），必须上抛：往下走只会得到"只有自己"的
    # 半截链，而调用方据此算 skip，链越短收干范围越大，正是要避免的方向。
    pp=$(procscan_stat_field "$p" 1) || return 1
    # 走到 pid 0（init 的父）或 pid 成环才是正常收尾——那不是失败，别让调用方白放弃。
    [[ -n $pp && $pp != "$p" ]] || return 0
    p=$pp
  done
  return 0
}

# skip 链的成串形式（" 1 2 3 "），供 *" $p "* 做整词匹配。单独成函数是为了让 self_chain 的
# 失败能真的上抛：写在 < <(…) 里时，进程替换的退出码进不了主 shell，失败会被悄悄吞掉，
# 结果是"链只含自己、收干范围变大"却毫无提示。
procscan_self_skip() {
  local chain p out=" "
  # 用命令替换而非 < <( )：进程替换的退出码回不到主 shell，失败会被吞；命令替换的退出码
  # 就是函数返回码，能被调用方 || 接住。读 ppid 失败时 self_chain 返回 1，"半截链"在这一行
  # 就被拦下，不会走到下面。
  # 不在这里比对 BASHPID——self_skip 本身就是经 $( ) 调的，此刻 BASHPID 已是命令替换子壳的
  # pid，拿它跟链首比必然不等，等于把所有正常路径都判成失败（实测 rc=1）。"链首是自己"
  # 由 self_chain 的结构保证：它先打 BASHPID，只在成功读到 ppid 后才往下走。
  chain=$(procscan_self_chain) || return 1
  # 防御性非空检查：self_chain 正常返回时至少含自身，空串只可能是调用被截断。
  [[ -n $chain ]] || return 1
  while IFS= read -r p; do out+="$p "; done <<< "$chain"
  printf '%s\n' "$out"
}

# 收干本包残留的"启动壳"：.wine-3dsmax-wrapped 与 run-3dsmax.sh 两层 bash。
# 为什么要单独收：wineserver -k 只给 wine 名单里的进程发 SIGKILL，这两层 bash 不在名单里；
# 而当它们处于作业控制停止态（T）时——前台按过 Ctrl+Z、或后台作业往 tty 写入触发 SIGTTOU——
# SIGTERM 只在内核里挂起不投递（实测 kill 后 ps 里照样 T），必须先 SIGCONT 才有反应。
# 名字取 .wine-3dsmax-wrapped 而不是入口 bin/wine-3dsmax：makeWrapper 的入口最后一行是
# `exec -a "$0" .../.wine-3dsmax-wrapped`。目标是 shebang 脚本，内核按 binfmt_script 处理时会把
# argv[0]（即 -a 设的那个名字）丢掉、换成语解释器和脚本路径，所以进程表里是
# `bash|.../.wine-3dsmax-wrapped|参数…`（实测），-a 设的入口名在脚本视角下不可见。
# 归属只按包路径判：/proc/<pid>/cwd 与 environ 在 yama ptrace_scope=1 下读不到非子孙进程，
# 判不出 WINEPREFIX，取舍理由同上面 procscan_pids 的注释。同一构建的两个 prefix 都挂起时
# 会一起收掉，代价见下面第 3 条边界。
# 输出"确实结束"的 pid（每行一个）；收不掉的写 stderr，并返回 1 让调用方看得见。
# 三条已知边界（都不影响正常路径，写下来免得日后当 bug 查）：
#  1. names 绑死当前构建的 $root。nixos-rebuild 换代后 store 路径会变，若旧构建的壳还挂在那一代
#     路径上（旧 store 未被 GC 时很常见），新构建的 kill 按新路径去比必然落空——那批壳只能由旧
#     构建自己的 wine-3dsmax kill 收。
#  2. procscan_resolve 的 readlink -f 对相对路径按**当前** CWD 解析。用 `bash ./wine-3dsmax run`
#     起、再从别的目录 kill 时，两边 CWD 不同，归一结果对不上。用绝对入口或 PATH 上的名字不受影响。
#  3. 只收 bash 壳本身，不追壳下面的子孙。同一 prefix 时无所谓——wineserver -k 早先把 wine 杀光了，
#     壳下面已经是空的；但若被挂起的是**另一个 prefix** 的壳，它的 wine 不属于本 prefix，本 prefix
#     的 wineserver -k 不碰它，壳被收掉后那个 wine 会留成 T 态孤儿：被子收割者接管（本机实测是
#     systemd --user，不是 pid 1，照注释去 /proc/1/children 找会扑空），没有壳可 fg 回来，只能手工
#     kill -CONT/-KILL。这里刻意不加"机器上还有 3dsmax.exe 就不收"的守卫：那守卫判的是 wine 进程
#     而不是壳，一旦本 prefix 的 wine 没被杀干净（D 态、或 wineserver -k 返回非 0），它会连本 prefix
#     该收的壳一起放过，等于把这次要修的残留请回来。默认单 prefix 下，无条件收更不容易错。
procscan_reap_launchers() {
  local root=$1 name p s skip
  local -a pids=() names=(
    "$root/bin/.wine-3dsmax-wrapped"
    "$root/share/wine-3dsmax/scripts/run-3dsmax.sh"
  )
  # alive 是等待期的快照、left 是校验段的最终结论，两个数组别混用：混用就得靠"记得复位"
  # 才正确，少一次 left=() 就会把同一条 pid 记两遍。
  local -a gone=() left=() alive=() doomed=()
  # 拼不出 skip 链说明连自己的 pid 都读不到（stat 全失败），这时宁可响亮失败也别放行——
  # 放行等于让"收干范围"变成全机，可能误收别的实例。
  skip=$(procscan_self_skip) || {
    echo "procscan: 取不到自身进程链，放弃收干" >&2
    return 1
  }
  local found
  for name in "${names[@]}"; do
    # 用命令替换而非 < <( )：pids_script 归一失败时会返回 1，进程替换的退出码回不到主 shell，
    # 那样"readlink 不在 PATH"就只剩几行 stderr、reap 照样 return 0——正是要避免的假成功。
    found=$(procscan_pids_script "$name") || {
      echo "procscan: 归一路径失败（$name），放弃收干" >&2
      return 1
    }
    while IFS= read -r p; do
      [[ -n $p ]] || continue
      [[ $skip == *" $p "* ]] && continue
      # 只收停止态（T）：正常在跑的壳等于"另有实例正在用 Max"，动它会打断别人；被挂起的壳才是
      # 收不干净的残留。僵尸（Z）交给父进程回收，不碰。
      # 上面那个 $( ) 子壳不在 skip 链里（self_chain 用的是 BASHPID，只覆盖自身上面那条链），
      # 且它继承了本进程的 cmdline（fork 不换 argv），扫描时也会把自己匹配进 found。但
      # found=$(…) 必须等子壳退出、回收后才返回，while 处理它的 pid 时 /proc/<pid>/stat 已
      # 消失，`|| continue` 直接跳过；极端时序下若它落成僵尸（Z），这层 T 过滤再兜一道。
      s=$(procscan_stat_field "$p" 0) || continue
      [[ $s == T ]] || continue
      pids+=("$p")
    done <<< "$found"
  done
  (( ${#pids[@]} )) || return 0

  # 先唤醒再发 TERM：停止态下 TERM 不投递，不 CONT 会一直"看着没收干"。
  # 发信号前重读一次状态：扫描判 T 到这一刻之间，用户可能已经 fg 把壳恢复成 S（实测可复现），
  # 那样它就是一个正在合法运行的实例，再 TERM 就是打断别人。检查与使用必须是同一个瞬间的状态。
  for p in "${pids[@]}"; do
    s=$(procscan_stat_field "$p" 0) || continue
    [[ $s == T ]] || continue
    doomed+=("$p")
  done
  # 全部被 fg 回去了就没什么可收的，按"没命中"退出（输出已收掉的为空）。
  for p in "${doomed[@]}"; do kill -CONT "$p" 2>/dev/null || true; done
  for p in "${doomed[@]}"; do kill -TERM "$p" 2>/dev/null || true; done
  pids=("${doomed[@]}")
  (( ${#pids[@]} )) || return 0

  # 唤醒后壳里的 wine 已由 wineserver -k 收掉，run-3dsmax.sh 的 `wine …` 当场返回、脚本自然
  # 收尾退出（上游 run-3dsmax.sh 没有 trap，别指望 EXIT 钩子）。最多等 1s。
  for _ in {1..10}; do
    alive=()
    for p in "${pids[@]}"; do
      s=$(procscan_stat_field "$p" 0) || continue
      [[ -n $s && $s != Z ]] && alive+=("$p")
    done
    (( ${#alive[@]} )) || break
    sleep 0.1
  done

  # 还赖着的（卡在不可中断 IO 之类）强杀；僵尸不算，父进程会自己回收。
  for p in "${alive[@]}"; do kill -KILL "$p" 2>/dev/null || true; done

  # SIGKILL 是异步的：kill 返回时内核还没把进程收掉，stat 仍非 Z。直接进校验段会把刚杀掉的
  # 进程误报成"收不掉"，故与上面同样轮询到落定（最多 1s）再下结论。
  for _ in {1..10}; do
    alive=()
    for p in "${pids[@]}"; do
      s=$(procscan_stat_field "$p" 0) || continue
      [[ -n $s && $s != Z ]] && alive+=("$p")
    done
    (( ${#alive[@]} )) || break
    sleep 0.1
  done

  # "结束了"要验，不能拿"试过"充数：KILL 可能 EPERM、进程可能正好变成僵尸。
  for p in "${pids[@]}"; do
    if s=$(procscan_stat_field "$p" 0) && [[ $s != Z ]]; then
      left+=("$p")
    else
      gone+=("$p")
    fi
  done
  # 先把已收掉的报出去：失败时也不该吞掉已经成功的那部分，否则调用方只知道"有没收掉"。
  for p in "${gone[@]}"; do printf '%s\n' "$p"; done
  if (( ${#left[@]} )); then
    printf '收不掉：%s\n' "${left[*]}" >&2
    return 1
  fi
  return 0
}
