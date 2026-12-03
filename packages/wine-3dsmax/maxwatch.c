/* maxwatch.exe —— 跑在 prefix 里的窗口看门狗（由 wine-3dsmax run 随应用一起拉起）。
 *
 * 为什么放在 Windows 侧：Linux 侧判"3ds Max 还有没有窗口"要经 X（wmctrl 只认 _NET_WM_PID），
 * 还要判进程归属（environ 在 yama ptrace_scope=1 下对非子孙进程读不到，实测；理由见
 * scripts/procscan.sh），两处都是薄冰。这里 EnumWindows 看到的是本 prefix 的窗口，CreateToolhelp32Snapshot 看到的
 * 是本 prefix 的进程表——天然不会误伤别的 prefix。
 *
 * 判据：目标进程有没有"用户能看见的**框架**窗口"，即 visible && 无 owner && 有标题 && 有 WS_CAPTION。
 *   - 不把尺寸算进来：最小化后 client rect 是 0×0（实测），算进去就等于"最小化 = 关窗"。
 *   - 必须要求 WS_CAPTION：3ds Max 关掉主窗口后仍会留下 visible=1 的 Qt 提示窗
 *     （class=Qt…ToolTip…、title=3dsmax；实测），它没有边框/标题栏，一个 caption 位就能把它排除。
 *     IME 影子窗口本来就是 visible=0，visible 已经挡掉。
 * 见过的第一个可见框架窗口之后开始计时，连续 timeout 秒没有就结束目标进程；目标本来就不在则
 * 直接退出，让 wineserver 空闲收摊。
 *
 * 用法：maxwatch.exe [--exe 名字] [--timeout 秒] [--interval 毫秒] [--wait 秒] [--dump] [--list] [--verbose]
 *   --dump  只枚举一帧，打印目标进程的每个顶层窗口（pid/hwnd/类名/标题/visible/owner/尺寸/菜单），
 *           标定判据用：判据要动，先看这一帧。
 *   --list  打印本 prefix 的整张进程表，确认 szExeFile 的写法。
 *
 * 运行期消息一律 ASCII、窗口标题转 UTF-8 再打：wine 控制台对宽字符输出的编码转换不可靠，
 * 中文会变成乱码（实测），而这些消息是给人看日志用的。
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>

#define MAX_TARGETS 4096
#define TEXT_MAX 256

static wchar_t target[MAX_PATH] = L"3dsmax.exe";
static int timeout_s = 15;
static int interval_ms = 1000; /* 与 --timeout 的单位对齐：timeout 10 就是 10 秒，不是 10 拍 */
static int wait_s = 180; /* 等目标进程出现的最长时间（看门狗先于应用启动） */
static int dump = 0;
static int list = 0;
static int verbose = 0;

struct procs {
    DWORD pid[MAX_TARGETS];
    DWORD count;
};

struct probe {
    const struct procs *procs;
    int visible;
};

/* 把宽字符转 UTF-8 打到 stdout：窗口标题/类名可能是中文，wine 下必须自己转。 */
static void print_utf8(const wchar_t *w)
{
    char buf[1024];
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, buf, (int)sizeof(buf) - 1, NULL, NULL);

    if (n > 0) {
        buf[n - 1] = 0;
        fputs(buf, stdout);
    }
}

/* 收集目标进程；all 非 0 时改为打印整张进程表（--list 标定用）。 */
static void collect_procs(struct procs *p, int all)
{
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    PROCESSENTRY32W e;

    p->count = 0;
    if (snap == INVALID_HANDLE_VALUE) return;

    e.dwSize = sizeof(e);
    if (Process32FirstW(snap, &e))
        do {
            if (all) {
                printf("pid=%lu exe=", e.th32ProcessID);
                print_utf8(e.szExeFile);
                printf("\n");
            } else if (!_wcsicmp(e.szExeFile, target) && p->count < MAX_TARGETS) {
                p->pid[p->count++] = e.th32ProcessID;
            }
        } while (Process32NextW(snap, &e));
    CloseHandle(snap);
}

static int owns_pid(const struct procs *p, DWORD pid)
{
    DWORD i;

    for (i = 0; i < p->count; i++)
        if (p->pid[i] == pid) return 1;
    return 0;
}

static BOOL CALLBACK each_window(HWND hwnd, LPARAM lp)
{
    struct probe *pr = (struct probe *)lp;
    DWORD pid = 0;
    LONG style;
    int visible, unowned, titled, framed;

    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == GetCurrentProcessId()) return TRUE; /* 不算自己 */
    if (!owns_pid(pr->procs, pid)) return TRUE;

    visible = IsWindowVisible(hwnd);
    unowned = GetWindow(hwnd, GW_OWNER) == NULL;
    titled = GetWindowTextLengthW(hwnd) > 0;
    style = GetWindowLongW(hwnd, GWL_STYLE);
    framed = (style & WS_CAPTION) == WS_CAPTION;

    if (dump) {
        wchar_t title[TEXT_MAX] = L"";
        wchar_t cls[TEXT_MAX] = L"";
        RECT rc;
        int sized = GetClientRect(hwnd, &rc) && rc.right > rc.left && rc.bottom > rc.top;

        GetWindowTextW(hwnd, title, TEXT_MAX - 1);
        GetClassNameW(hwnd, cls, TEXT_MAX - 1);
        printf("pid=%lu hwnd=%p class=", pid, (void *)hwnd);
        print_utf8(cls);
        printf(" visible=%d unowned=%d titled=%d framed=%d sized=%d menu=%d style=0x%08lx title=",
               visible, unowned, titled, framed, sized, GetMenu(hwnd) != NULL, (unsigned long)style);
        print_utf8(title);
        printf("\n");
    }

    if (visible && unowned && titled && framed) pr->visible++;
    return TRUE;
}

static int visible_windows(const struct procs *p)
{
    struct probe pr = { p, 0 };

    EnumWindows(each_window, (LPARAM)&pr);
    return pr.visible;
}

static void terminate_targets(const struct procs *p)
{
    DWORD i;

    for (i = 0; i < p->count; i++) {
        HANDLE h = OpenProcess(PROCESS_TERMINATE, FALSE, p->pid[i]);

        if (!h) {
            fprintf(stderr, "maxwatch: cannot open pid %lu (skipped)\n", p->pid[i]);
            continue;
        }
        if (!TerminateProcess(h, 1))
            fprintf(stderr, "maxwatch: TerminateProcess(pid %lu) failed: %lu\n", p->pid[i], GetLastError());
        else
            fprintf(stderr, "maxwatch: killed pid %lu (no visible window for %ds)\n",
                    p->pid[i], timeout_s);
        CloseHandle(h);
    }
}

int wmain(int argc, wchar_t **argv)
{
    int i, seen = 0, started = 0, quiet_ms = 0, waited_ms = 0;

    for (i = 1; i < argc; i++) {
        if (!_wcsicmp(argv[i], L"--dump")) dump = 1;
        else if (!_wcsicmp(argv[i], L"--list")) list = 1;
        else if (!_wcsicmp(argv[i], L"--verbose")) verbose = 1;
        else if (!_wcsicmp(argv[i], L"--exe") && i + 1 < argc) wcsncpy(target, argv[++i], MAX_PATH - 1);
        else if (!_wcsicmp(argv[i], L"--timeout") && i + 1 < argc) timeout_s = _wtoi(argv[++i]);
        else if (!_wcsicmp(argv[i], L"--interval") && i + 1 < argc) interval_ms = _wtoi(argv[++i]);
        else if (!_wcsicmp(argv[i], L"--wait") && i + 1 < argc) wait_s = _wtoi(argv[++i]);
        else {
            fprintf(stderr, "maxwatch: unknown argument %ls\n", argv[i]);
            return 2;
        }
    }
    if (list) {
        struct procs p;

        collect_procs(&p, 1);
        return 0;
    }
    if (timeout_s < 1) timeout_s = 1;
    if (interval_ms < 200) interval_ms = 200;
    if (wait_s < 1) wait_s = 1;

    for (;;) {
        struct procs p;

        collect_procs(&p, 0);
        if (!p.count) {
            if (dump) {
                /* 标定命令不该在"应用没开"时默默等 --wait：直接说清楚再退出。 */
                fprintf(stderr, "maxwatch: no target process in this prefix\n");
                return 0;
            }
            if (!started) {
                /* 看门狗比应用先起：等目标进程出现；等不到就自己走，别在 prefix 里赖着。 */
                waited_ms += interval_ms;
                if (waited_ms >= wait_s * 1000) {
                    if (verbose) fprintf(stderr, "maxwatch: target never appeared, exit\n");
                    return 0;
                }
                Sleep((DWORD)interval_ms);
                continue;
            }
            if (verbose) fprintf(stderr, "maxwatch: target process gone, exit\n");
            return 0;
        }
        started = 1;
        if (dump) {
            int n = visible_windows(&p);

            printf("probe: visible_frames=%d (visible && unowned && titled && caption)\n", n);
            return 0;
        }

        if (visible_windows(&p)) {
            seen = 1;
            quiet_ms = 0;
            if (verbose) fprintf(stderr, "maxwatch: visible window present\n");
        } else if (seen) {
            /* 只在见过可见窗口之后才计时：启动期（脚本/许可证对话框之前）本来就没窗口。 */
            quiet_ms += interval_ms;
            if (verbose) fprintf(stderr, "maxwatch: no visible window %dms/%ds\n", quiet_ms, timeout_s);
        }

        if (quiet_ms >= timeout_s * 1000) {
            terminate_targets(&p);
            return 0;
        }
        Sleep((DWORD)interval_ms);
    }
}
