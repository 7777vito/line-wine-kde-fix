#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <wchar.h>

#define THIN_PX        32
#define SCAN_MS        500
#define STARTUP_WAIT   120000
#define EXIT_GRACE     3000
#define MAX_SEEN       8192

static int   g_debug;
static FILE *g_log;
static HWND  g_seen[MAX_SEEN];
static int   g_nseen;

static void dlog(const char *fmt, ...)
{
    va_list ap;
    if (!g_debug || !g_log) return;
    fprintf(g_log, "[%lu] ", GetTickCount());
    va_start(ap, fmt);
    vfprintf(g_log, fmt, ap);
    va_end(ap);
    fputc('\n', g_log);
    fflush(g_log);
}

static int first_time(HWND h)
{
    int i;
    for (i = 0; i < g_nseen; i++) if (g_seen[i] == h) return 0;
    if (g_nseen < MAX_SEEN) g_seen[g_nseen++] = h;
    return 1;
}

static void try_fix(HWND hwnd)
{
    LONG style = GetWindowLongW(hwnd, GWL_STYLE);
    LONG ex = GetWindowLongW(hwnd, GWL_EXSTYLE);
    RECT rc;
    WCHAR cls[128] = L"", title[64] = L"";
    int w, h, thin, cand;
    HWND owner = GetWindow(hwnd, GW_OWNER);

    GetWindowRect(hwnd, &rc);
    w = rc.right - rc.left;
    h = rc.bottom - rc.top;
    GetClassNameW(hwnd, cls, 128);
    GetWindowTextW(hwnd, title, 64);
    thin = (w <= THIN_PX || h <= THIN_PX);

    cand = (style & WS_POPUP) && !(style & WS_CAPTION) &&
           (ex & WS_EX_LAYERED) && (ex & WS_EX_TOOLWINDOW) &&
           title[0] == 0 && thin;

    if (g_debug && first_time(hwnd))
        dlog("hwnd=%p cls=%ls title=\"%ls\" style=%08lx ex=%08lx rect=%dx%d+%ld+%ld owner=%p vis=%d cand=%d",
             hwnd, cls, title, (unsigned long)style, (unsigned long)ex,
             w, h, rc.left, rc.top, owner, IsWindowVisible(hwnd), cand);

    if (!cand) return;
    if (ex & WS_EX_NOACTIVATE) return;

    if (!(ex & WS_EX_APPWINDOW) || (ex & WS_EX_TOPMOST))
    {
        LONG nex = (ex | WS_EX_APPWINDOW) & ~WS_EX_TOPMOST;
        int was_top = (ex & WS_EX_TOPMOST) != 0;
        SetWindowLongW(hwnd, GWL_EXSTYLE, nex);
        SetWindowPos(hwnd, was_top ? HWND_NOTOPMOST : NULL, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED | (was_top ? 0 : SWP_NOZORDER));
        dlog("PATCHED hwnd=%p cls=%ls %dx%d ex %08lx -> %08lx",
             hwnd, cls, w, h, (unsigned long)ex, (unsigned long)nex);
    }
}

static BOOL CALLBACK enum_proc(HWND hwnd, LPARAM lp)
{
    try_fix(hwnd);
    return TRUE;
}

static void CALLBACK win_event(HWINEVENTHOOK hook, DWORD event, HWND hwnd,
                               LONG idObject, LONG idChild, DWORD thr, DWORD t)
{
    if (idObject != OBJID_WINDOW || !hwnd) return;
    if (GetAncestor(hwnd, GA_PARENT) != GetDesktopWindow()) return;
    try_fix(hwnd);
}

static int line_running(void)
{
    PROCESSENTRY32W pe;
    int found = 0;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 1;
    pe.dwSize = sizeof(pe);
    if (Process32FirstW(snap, &pe))
    {
        do {
            if (!_wcsicmp(pe.szExeFile, L"line.exe")) { found = 1; break; }
        } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
    return found;
}

int WINAPI WinMain(HINSTANCE hi, HINSTANCE hp, LPSTR cmd, int show)
{
    DWORD start = GetTickCount(), gone_since = 0, last_scan = 0;
    int seen_line = 0;
    HANDLE mutex = CreateMutexW(NULL, TRUE, L"line_strip_fixer");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;

    if (cmd && strstr(cmd, "-d"))
    {
        g_debug = 1;
        g_log = fopen("C:\\line_fixer.log", "a");
        dlog("---- start ----");
    }

    SetWinEventHook(EVENT_OBJECT_CREATE, EVENT_OBJECT_SHOW, NULL, win_event,
                    0, 0, WINEVENT_OUTOFCONTEXT);

    for (;;)
    {
        MSG m;
        DWORD now;
        while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE))
        {
            TranslateMessage(&m);
            DispatchMessageW(&m);
        }

        now = GetTickCount();
        if (now - last_scan >= SCAN_MS)
        {
            last_scan = now;
            EnumWindows(enum_proc, 0);

            if (line_running())
            {
                seen_line = 1;
                gone_since = 0;
            }
            else if (seen_line)
            {
                if (!gone_since) gone_since = now;
                if (now - gone_since >= EXIT_GRACE) break;
            }
            else if (now - start >= STARTUP_WAIT)
                break;
        }
        MsgWaitForMultipleObjects(0, NULL, FALSE, 100, QS_ALLINPUT);
    }

    dlog("---- exit ----");
    if (g_log) fclose(g_log);
    if (mutex) CloseHandle(mutex);
    return 0;
}
