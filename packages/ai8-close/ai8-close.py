#!/usr/bin/env python3
"""补出经典 AI（Illustrator 8）导出里缺的闭合段。

TraceDraw 的经典 AI 写出器用绘制算子的大小写表达闭合，却不写回到起点的线段；按点列重建
样条的读取器（3ds Max 的 AI 导入就是这样）不看算子大小写，只看首末点，于是把子路径当成
开口的。这里在每个闭合子路径的最后一个点之后补一行 "x y L"（坐标是该子路径自己的起点）：

- f / b：AI 的闭合填充算子，补线就是把 closepath 要画的那条线显式写出来，几何不变；
- s：AI 的闭合描边（AI 算子表里 s = closepath + stroke，与 PLRM 的裸 stroke 不同），
  同理几何不变；
- n：裁剪路径，AI 的 n 也是 closepath + 不绘制，裁剪区不受影响，补线只增字节，故跳过。

文件按字节读写、按原行尾插入，未做任何插入时不重写文件；就地改写保留原权限，符号链接
写回目标本身。

只认文件头声明 TraceDraw 与 AI8 版本 8.0 的产物：本工具只按它的方言（m/L/C，每行一个算子
且在行尾）解析，别家 AI8 用小写 l/c/v/y，或算子不在行尾，撞上就拒绝，不改文件。

用法：
  ai8-close --check a.ai        只统计，有待补的段退出码 1
  ai8-close a.ai                就地补线，原文件留 a.ai.bak
  ai8-close --no-backup a.ai    就地补线，不留备份
  ai8-close -o out.ai a.ai      写到另一文件（只接受一个输入）
  ai8-close --notify ...        结束时弹桌面通知（Dolphin 动作用）
  ai8-close --quiet ...         不打印
选项写在文件前后都可以。

退出码：0 无需改动或已写好；1 待补的段（--check 有发现）；2 参数错误；
3 有文件被跳过或读写失败（--check 与修线共用）。批处理据此区分「有活要干」与「有文件坏了」。
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from decimal import Decimal

KDIALOG = "@KDIALOG@"
NOTIFY_SEND = "@NOTIFY_SEND@"

CREATOR = "%%Creator: TraceDraw"
AI_HEADER = "%!PS-Adobe"
AI8_VERSION = "%%AI8_CreatorVersion: 8.0"
# 小写绘制算子=闭合。n 不绘制（裁剪路径），补线没有收益，故不列。
CLOSED_OPS = frozenset("fsb")
OPEN_OPS = frozenset("FSB")
PAINT_OPS = CLOSED_OPS | OPEN_OPS | frozenset("nN")
# TraceDraw 的写出器只用 m / L / C（crates/io/src/ai.rs）；别家 AI8 用 l / c / v / y，
# 那套方言里没有 "L"，补进去等于改坏几何，故见到就拒绝这个文件。
FOREIGN_OPS = frozenset("lcyv")
# 解析器只认行尾那一个算子：行内再出现路径或绘制算子（含别家的小写算子）说明排版不是
# TraceDraw 的，继续解析会静默给出「已闭合」的错结论，故整份文件拒绝。
KNOWN_OPS = frozenset("mLC") | PAINT_OPS | FOREIGN_OPS
# TraceDraw 把括号和反斜杠转义；图层名里的空格、百分号和算子字样都是普通文本。
LAYER_NAME = re.compile(r"\((?:[^()\\]|\\.)*\)[ \t]+Ln(?:[ \t]*%.*)?")
COORD = re.compile(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
ARITY = {"m": 2, "L": 2, "C": 6} | dict.fromkeys(PAINT_OPS, 0)


class UsageError(Exception):
    pass


class DialectError(Exception):
    pass


def groups(lines):
    """按绘制算子分组：产出 (算子是否闭合, [子路径...])。

    子路径是 [起点原文, 起点坐标, 末点坐标, 末点所在行号]。多个 m 可以共用一个绘制算子，
    故先攒着，遇到算子才结算。
    """
    cur = None
    pending = []
    for i, line in enumerate(lines, 1):
        if LAYER_NAME.fullmatch(line.strip()):
            continue
        t = line.partition("%")[0].split()
        if not t:
            continue
        op = t[-1]
        stray = next((x for x in t[:-1] if x in KNOWN_OPS), None)
        if stray is not None:
            raise DialectError(
                f"第 {i} 行的算子 {stray} 不在行尾：每行只接受一个路径算子"
            )
        if op in FOREIGN_OPS:
            raise DialectError(f"第 {i} 行是路径算子 {op}：TraceDraw 的路径只写 m/L/C")
        if op not in ARITY:
            continue
        if len(t) != ARITY[op] + 1 or any(not COORD.fullmatch(x) for x in t[:-1]):
            raise DialectError(f"第 {i} 行的算子 {op} 需要 {ARITY[op]} 个数值操作数")
        if op != "m" and cur is None:
            raise DialectError(f"第 {i} 行的算子 {op} 前缺少 m 起点")
        if op == "m":
            if cur is not None:
                pending.append(cur)
            # 用十进制数比较首末点，避免 float 舍入把不同坐标误判成相等。
            start = (Decimal(t[0]), Decimal(t[1]))
            cur = [(t[0], t[1]), start, start, i - 1]
        elif op in ("L", "C"):
            cur[2] = (Decimal(t[-3]), Decimal(t[-2]))
            cur[3] = i - 1
        else:
            pending.append(cur)
            yield op in CLOSED_OPS, pending
            cur, pending = None, []
    if cur is not None:
        raise DialectError(f"第 {cur[3] + 1} 行的子路径没有绘制算子")


def is_tracedraw(data):
    """只检查开头的 DSC 字段；正文和其他字段里的同名文本不代表来源。"""
    lines = data[:4096].decode("latin-1").split("\n")[:-1]
    if not lines or not lines[0].startswith(AI_HEADER + "-"):
        return False
    fields = []
    for line in lines[1:]:
        line = line.rstrip("\r")
        if not line.startswith("%%") or line == "%%EndComments":
            break
        fields.append(line)
    return all(
        [line for line in fields if line.startswith(expected.split(":", 1)[0] + ":")]
        == [expected]
        for expected in (CREATOR, AI8_VERSION)
    )


def eol_of(lines):
    """按多数行尾决定插入行的行尾（TraceDraw 写 LF，实测素材里也可能有 CRLF）。"""
    crlf = sum(1 for line in lines if line.endswith("\r"))
    total = sum(1 for line in lines if line.strip())
    return "\r" if crlf * 2 > total else ""


def plan(lines):
    """(要插的行 {行号: [行...]}, 子路径总数)：每个没回到起点的闭合子路径补一条。"""
    add = {}
    count = 0
    for closed, subs in groups(lines):
        count += len(subs)
        if not closed:
            continue
        for start_text, start, last, end in subs:
            if start != last:
                add.setdefault(end, []).append("%s %s L" % start_text)
    return add, count


def close(data):
    """(补线后的内容, 补了几条, 子路径总数)；无需补时原样返回内容。"""
    lines = data.decode("latin-1").split("\n")
    add, count = plan(lines)
    if not add:
        return data, 0, count
    eol = eol_of(lines)
    out = []
    added = 0
    for i, line in enumerate(lines):
        out.append(line)
        for extra in add.get(i, ()):
            out.append(extra + eol)
            added += 1
    return "\n".join(out).encode("latin-1"), added, count


def read_bytes(name):
    with open(name, "rb") as f:
        return f.read()


def write_atomically(path, data, mode):
    """同目录临时文件 + os.replace：写到一半出错不会留下半个文件。

    失败时把 OSError 的文件名换成 path：调用者要看到的是目标路径，不是临时文件名。
    """
    directory = os.path.dirname(os.path.abspath(path))
    try:
        fd, tmp = tempfile.mkstemp(dir=directory, prefix=".ai8-close-")
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(data)
                # 改名先落盘、数据后落盘时（断电）目标会变成空文件，故先把数据刷到盘上再改名
                f.flush()
                os.fsync(f.fileno())
            # mkstemp 一律 0600；不补回原权限会把素材改成别人读不了
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as e:
        raise OSError(e.errno, e.strerror, path) from e


def default_mode():
    """新建文件该有的权限：和 shell 里 touch 一致，由 umask 决定（不硬编码 0644）。

    os.umask 是进程级状态，取值期间窗口极小且脚本单线程，故不动并发保护。
    """
    mask = os.umask(0)
    os.umask(mask)
    return 0o666 & ~mask


def backup_name(path):
    """不覆盖已有的备份：a.ai.bak、a.ai.bak.1、a.ai.bak.2……"""
    name = path + ".bak"
    n = 0
    while os.path.exists(name):
        n += 1
        name = "%s.bak.%d" % (path, n)
    return name


def same_file(source, target):
    if os.path.realpath(source) == os.path.realpath(target):
        return True
    try:
        return os.path.samefile(source, target)
    except FileNotFoundError:
        return False


def write_result(name, fixed, original, added, out, backup):
    """就地（可留备份）或写到 -o 的目标；保留原权限，符号链接写回目标本身。"""
    target = os.path.realpath(out if out is not None else name)
    # 只搬常规 rwx：.ai 是数据文件，setuid/setgid/sticky 跟着走没有意义，反而更开放。
    mode = os.stat(target).st_mode & 0o777 if os.path.exists(target) else default_mode()
    if out is None and backup and added:
        write_atomically(backup_name(target), original, mode)
    write_atomically(target, fixed, mode)


def notify(message):
    """没有终端时用桌面气泡报结果（只在 --notify 时调）。

    kdialog 走 Plasma 自己的通知服务；notify-send 要有 libnotify。store 路径优先，其次是
    PATH 上的同名程序（源码版直接 python3 跑时走这条），同一程序只试一次。
    """
    title = "TraceDraw AI 闭合线"
    kdialog = ["--passivepopup", message, "5"]
    notifier = [title, message]
    # store 路径排前面（Dolphin 启动的环境不一定有 PATH），PATH 上的同名程序只是兜底；
    # 两者可能指向同一个程序，故下面按 realpath 去重。
    candidates = [
        (KDIALOG, kdialog),
        (NOTIFY_SEND, notifier),
        (shutil.which("kdialog"), kdialog),
        (shutil.which("notify-send"), notifier),
    ]
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        # 通知服务靠 D-Bus；没有它时两个程序各自只会吃到超时，右键动作就被吊住几秒。
        return
    seen = set()
    for prog, args in candidates:
        if not prog or not os.path.exists(prog):
            continue
        cmd = [prog] + args
        key = os.path.realpath(cmd[0])
        if key in seen:
            continue
        seen.add(key)
        try:
            done = subprocess.run(
                cmd, check=False, timeout=2, stderr=subprocess.DEVNULL
            )
        except (OSError, subprocess.SubprocessError):
            continue
        if done.returncode == 0:
            return


def parse(args):
    """摘出选项，其余当文件：选项写在文件前后都行。"""
    flags = set()
    out = None
    files = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-o":
            # 空串不是有效路径，不能把它解释成当前目录或就地改写。
            if i + 1 >= len(args) or not args[i + 1] or args[i + 1].startswith("-"):
                raise UsageError("-o 需要一个输出文件名")
            if out is not None:
                raise UsageError("-o 只能给一次")
            out = args[i + 1]
            i += 2
            continue
        if a == "--":
            # 之后一律当文件名：以 - 开头的文件名走这条，或写 ./-x.ai
            files.extend(args[i + 1 :])
            break
        if a in ("-h", "--help", "--check", "--notify", "--quiet", "--no-backup"):
            flags.add(a)
        elif a.startswith("-"):
            raise UsageError("未知选项 %s" % a)
        else:
            files.append(a)
        i += 1
    return flags, out, files


def usage(message=None):
    if message:
        print("ai8-close: %s" % message, file=sys.stderr)
    print(
        "用法：ai8-close [--check] [--no-backup] [--notify] [--quiet] [-o out.ai] a.ai ...",
        file=sys.stderr,
    )
    return 2


def main(argv):
    try:
        flags, out, files = parse(argv[1:])
    except UsageError as e:
        return usage(str(e))
    if flags & {"-h", "--help"}:
        print(__doc__)
        return 0
    check = "--check" in flags
    quiet = "--quiet" in flags
    notify_me = "--notify" in flags
    backup = "--no-backup" not in flags
    if not files:
        return usage("没有输入文件")
    if out is not None and check:
        return usage("-o 不能和 --check 一起用")
    if out is not None and len(files) != 1:
        return usage("-o 只接受一个输入文件")

    if out is not None:
        try:
            if same_file(files[0], out):
                return usage("-o 不能指向输入文件；就地改写请省略 -o")
        except OSError as e:
            print(f"ai8-close: {e.filename or out}: {e.strerror or e}", file=sys.stderr)
            return 3

    report = []
    bad = 0
    failed = 0
    fixed_total = 0
    try:
        for name in files:
            try:
                data = read_bytes(name)
            except OSError as e:
                failed += 1
                report.append("%s: 错误：%s" % (name, e.strerror or e))
                continue
            if not is_tracedraw(data):
                failed += 1
                report.append(
                    f"{name}: 跳过：不是 TraceDraw 写的经典 AI（文件头不匹配）"
                )
                continue
            try:
                fixed, added, subs = close(data)
            except DialectError as e:
                failed += 1
                report.append("%s: 跳过：%s" % (name, e))
                continue
            except ArithmeticError as e:
                failed += 1
                report.append("%s: 跳过：无法解析（%s）" % (name, e))
                continue
            if check:
                bad += added
                report.append("%s: 子路径 %d，缺闭合段 %d" % (name, subs, added))
                continue
            if added == 0 and out is None:
                report.append("%s: 已闭合，无需改动" % name)
                continue
            try:
                write_result(name, fixed, data, added, out, backup)
            except OSError as e:
                failed += 1
                report.append("%s: 错误：%s" % (e.filename or name, e.strerror or e))
                continue
            fixed_total += added
            report.append(
                "%s: 补了 %d 条闭合段" % (name, added)
                if added
                else "%s: 已闭合，写出副本" % name
            )
    finally:
        # 结果一律在这里出：中途抛错也要让人看见气泡，而不是点了没反应。
        # 多文件才加合计行：单个文件看自己那行就够了。
        if len(files) > 1:
            if check:
                report.append(
                    "共 %d 个文件：缺闭合段 %d，失败 %d" % (len(files), bad, failed)
                )
            else:
                report.append(
                    "共 %d 个文件：补了 %d 条，失败 %d"
                    % (len(files), fixed_total, failed)
                )
        summary = "\n".join(report)
        if summary and not quiet:
            print(summary)
        if notify_me:
            notify(summary or "没有可处理的文件")
    if failed:
        return 3
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
