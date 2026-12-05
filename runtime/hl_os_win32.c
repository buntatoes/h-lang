#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0602
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include "hl_runtime.h"

#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------- Files, Directories & Metadata ---------- */

int32_t hl_run_cmd(const char *cmd) {
    if (!cmd) return -1;
    return (int32_t)system(cmd);
}

int32_t hl_file_exists(const char *path) {
    if (!path || path[0] == '\0') return 0;
    return GetFileAttributesA(path) != INVALID_FILE_ATTRIBUTES ? 1 : 0;
}

static int hl_has_exec_ext(const char *path) {
    const char *dot = strrchr(path, '.');
    if (!dot) return 0;
    const char *slash1 = strrchr(path, '/');
    const char *slash2 = strrchr(path, '\\');
    if ((slash1 && dot < slash1) || (slash2 && dot < slash2)) return 0;
    char ext[8];
    size_t i = 0;
    while (dot[i] != '\0' && i + 1 < sizeof(ext)) {
        ext[i] = (char)tolower((unsigned char)dot[i]);
        i++;
    }
    ext[i] = '\0';
    return strcmp(ext, ".exe") == 0 ||
           strcmp(ext, ".bat") == 0 ||
           strcmp(ext, ".cmd") == 0 ||
           strcmp(ext, ".com") == 0;
}

int32_t hl_is_executable(const char *path) {
    if (!path || path[0] == '\0') return 0;
    DWORD attrs = GetFileAttributesA(path);
    if (attrs == INVALID_FILE_ATTRIBUTES) return 0;
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) return 0;
    if (hl_has_exec_ext(path)) return 1;

    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    unsigned char hdr[2] = { 0, 0 };
    size_t got = fread(hdr, 1, 2, f);
    fclose(f);
    return (got == 2 && hdr[0] == 'M' && hdr[1] == 'Z') ? 1 : 0;
}

int32_t hl_path_kind(const char *path) {
    if (!path || path[0] == '\0') return 0;
    DWORD attrs = GetFileAttributesA(path);
    if (attrs == INVALID_FILE_ATTRIBUTES) return 0;
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) return 2;
    if ((attrs & FILE_ATTRIBUTE_DEVICE) != 0) return 4;
    return 1;
}

int32_t hl_lpath_kind(const char *path) {
    if (!path || path[0] == '\0') return 0;
    DWORD attrs = GetFileAttributesA(path);
    if (attrs == INVALID_FILE_ATTRIBUTES) return 0;
    if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return 3;
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) return 2;
    if ((attrs & FILE_ATTRIBUTE_DEVICE) != 0) return 4;
    return 1;
}

int64_t hl_file_size(const char *path) {
    if (!path || path[0] == '\0') return -1;
    WIN32_FILE_ATTRIBUTE_DATA fad;
    if (!GetFileAttributesExA(path, GetFileExInfoStandard, &fad)) {
        return -1;
    }
    return ((int64_t)fad.nFileSizeHigh << 32) | (int64_t)fad.nFileSizeLow;
}

int32_t hl_mkdir(const char *path, int32_t mode) {
    (void)mode;
    if (!path || path[0] == '\0') return -1;
    return CreateDirectoryA(path, NULL) ? 0 : -1;
}

const char **hl_list_dir(const char *path, uint8_t **out_kinds, size_t *out_count) {
    if (!path || path[0] == '\0') return NULL;
    DWORD attrs = GetFileAttributesA(path);
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
        return NULL;
    }

    size_t plen = strlen(path);
    char *pat = (char *)malloc(plen + 4);
    if (!pat) return NULL;
    memcpy(pat, path, plen);
    size_t pos = plen;
    if (pos > 0 && pat[pos - 1] != '\\' && pat[pos - 1] != '/') {
        pat[pos++] = '\\';
    }
    pat[pos++] = '*';
    pat[pos] = '\0';

    size_t cap = 16;
    size_t count = 0;
    const char **names = (const char **)hl_gc_alloc(cap * sizeof(const char *));
    uint8_t *kinds = (uint8_t *)hl_gc_alloc_atomic(cap);

    WIN32_FIND_DATAA fd;
    HANDLE h = FindFirstFileA(pat, &fd);
    free(pat);

    if (h == INVALID_HANDLE_VALUE) {
        if (GetLastError() == ERROR_FILE_NOT_FOUND) {
            if (out_kinds) *out_kinds = kinds;
            if (out_count) *out_count = 0;
            return names;
        }
        return NULL;
    }

    do {
        const char *nm = fd.cFileName;
        if (nm[0] == '.' && (nm[1] == '\0' || (nm[1] == '.' && nm[2] == '\0'))) {
            continue;
        }
        uint8_t k = 1;
        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
            k = 3;
        } else if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
            k = 2;
        } else if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DEVICE) != 0) {
            k = 4;
        }

        if (count >= cap) {
            size_t new_cap = cap * 2;
            const char **new_names = (const char **)hl_gc_alloc(new_cap * sizeof(const char *));
            uint8_t *new_kinds = (uint8_t *)hl_gc_alloc_atomic(new_cap);
            memcpy(new_names, names, count * sizeof(const char *));
            memcpy(new_kinds, kinds, count);
            names = new_names;
            kinds = new_kinds;
            cap = new_cap;
        }
        names[count] = hl_str_from_bytes(nm, strlen(nm));
        kinds[count] = k;
        count += 1;
    } while (FindNextFileA(h, &fd));

    FindClose(h);
    if (out_kinds) *out_kinds = kinds;
    if (out_count) *out_count = count;
    return names;
}

/* ---------- Shell-Free Process Execution & Dual-Pipe Capture ---------- */

typedef struct HlByteBuf {
    uint8_t *data;
    size_t len;
    size_t cap;
} HlByteBuf;

static int hl_buf_append(HlByteBuf *b, const uint8_t *src, size_t n) {
    if (n == 0) return 0;
    if (b->len + n > b->cap) {
        size_t new_cap = b->cap == 0 ? 4096 : b->cap * 2;
        while (new_cap < b->len + n) {
            new_cap *= 2;
        }
        uint8_t *nd = (uint8_t *)realloc(b->data, new_cap);
        if (!nd) return -1;
        b->data = nd;
        b->cap = new_cap;
    }
    memcpy(b->data + b->len, src, n);
    b->len += n;
    return 0;
}

static int hl_buf_push_ch(HlByteBuf *b, char c) {
    uint8_t u = (uint8_t)c;
    return hl_buf_append(b, &u, 1);
}

static int hl_append_win_arg(HlByteBuf *b, const char *arg, int normalize_slashes) {
    if (!arg) arg = "";
    size_t len = strlen(arg);
    int needs_quote = (len == 0);
    for (size_t i = 0; i < len; i++) {
        char c = arg[i];
        if (c == ' ' || c == '\t' || c == '"' || c == '\n' || c == '\r') {
            needs_quote = 1;
            break;
        }
    }

    if (!needs_quote) {
        for (size_t i = 0; i < len; i++) {
            char c = arg[i];
            if (normalize_slashes && c == '/') c = '\\';
            if (hl_buf_push_ch(b, c) != 0) return -1;
        }
        return 0;
    }

    if (hl_buf_push_ch(b, '"') != 0) return -1;
    size_t bs = 0;
    for (size_t i = 0; i < len; i++) {
        char c = arg[i];
        if (normalize_slashes && c == '/') c = '\\';
        if (c == '\\') {
            bs++;
        } else if (c == '"') {
            for (size_t k = 0; k < bs * 2 + 1; k++) {
                if (hl_buf_push_ch(b, '\\') != 0) return -1;
            }
            bs = 0;
            if (hl_buf_push_ch(b, '"') != 0) return -1;
        } else {
            for (size_t k = 0; k < bs; k++) {
                if (hl_buf_push_ch(b, '\\') != 0) return -1;
            }
            bs = 0;
            if (hl_buf_push_ch(b, c) != 0) return -1;
        }
    }
    for (size_t k = 0; k < bs * 2; k++) {
        if (hl_buf_push_ch(b, '\\') != 0) return -1;
    }
    return hl_buf_push_ch(b, '"');
}

static char *hl_build_win_cmdline(const char *prog, const char *const *args, size_t argc) {
    HlByteBuf b = { NULL, 0, 0 };
    if (hl_append_win_arg(&b, prog, 1) != 0) {
        free(b.data);
        return NULL;
    }
    for (size_t i = 0; i < argc; i++) {
        if (hl_buf_push_ch(&b, ' ') != 0 ||
            hl_append_win_arg(&b, (args && args[i]) ? args[i] : "", 0) != 0) {
            free(b.data);
            return NULL;
        }
    }
    if (hl_buf_push_ch(&b, '\0') != 0) {
        free(b.data);
        return NULL;
    }
    return (char *)b.data;
}

static int32_t hl_map_win_spawn_err(DWORD err) {
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) return -ENOENT;
    if (err == ERROR_ACCESS_DENIED) return -EACCES;
    if (err == ERROR_NOT_ENOUGH_MEMORY || err == ERROR_OUTOFMEMORY) return -ENOMEM;
    return -EIO;
}

typedef struct HlProcSlot {
    DWORD pid;
    HANDLE hProcess;
    struct HlProcSlot *next;
} HlProcSlot;

static INIT_ONCE g_proc_lock_once = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_proc_lock;
static HlProcSlot *g_proc_list = NULL;

static BOOL CALLBACK hl_init_proc_lock_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    InitializeCriticalSection(&g_proc_lock);
    return TRUE;
}

static void hl_proc_register(DWORD pid, HANDLE hProcess) {
    InitOnceExecuteOnce(&g_proc_lock_once, hl_init_proc_lock_cb, NULL, NULL);
    HlProcSlot *slot = (HlProcSlot *)malloc(sizeof(HlProcSlot));
    if (!slot) return;
    slot->pid = pid;
    slot->hProcess = hProcess;
    EnterCriticalSection(&g_proc_lock);
    slot->next = g_proc_list;
    g_proc_list = slot;
    LeaveCriticalSection(&g_proc_lock);
}

static HANDLE hl_proc_take(DWORD pid) {
    InitOnceExecuteOnce(&g_proc_lock_once, hl_init_proc_lock_cb, NULL, NULL);
    HANDLE h = NULL;
    EnterCriticalSection(&g_proc_lock);
    HlProcSlot **pp = &g_proc_list;
    while (*pp != NULL) {
        HlProcSlot *cur = *pp;
        if (cur->pid == pid) {
            *pp = cur->next;
            h = cur->hProcess;
            free(cur);
            break;
        }
        pp = &cur->next;
    }
    LeaveCriticalSection(&g_proc_lock);
    return h;
}

static HANDLE hl_proc_peek(DWORD pid) {
    InitOnceExecuteOnce(&g_proc_lock_once, hl_init_proc_lock_cb, NULL, NULL);
    HANDLE h = NULL;
    EnterCriticalSection(&g_proc_lock);
    for (HlProcSlot *cur = g_proc_list; cur != NULL; cur = cur->next) {
        if (cur->pid == pid) {
            h = cur->hProcess;
            break;
        }
    }
    LeaveCriticalSection(&g_proc_lock);
    return h;
}

int32_t hl_spawn_argv(const char *prog, const char *const *args, size_t argc) {
    if (!prog || prog[0] == '\0') return -EINVAL;
    char *cmdline = hl_build_win_cmdline(prog, args, argc);
    if (!cmdline) return -ENOMEM;

    fflush(NULL);
    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si));
    memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);

    BOOL ok = CreateProcessA(NULL, cmdline, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi);
    DWORD err = ok ? 0 : GetLastError();
    free(cmdline);
    if (!ok) {
        return hl_map_win_spawn_err(err);
    }

    CloseHandle(pi.hThread);
    hl_proc_register(pi.dwProcessId, pi.hProcess);
    return (int32_t)pi.dwProcessId;
}

int32_t hl_wait_pid(int32_t pid, int32_t *out_status) {
    if (pid <= 0) return -1;
    HANDLE h = hl_proc_take((DWORD)pid);
    if (!h) {
        h = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
        if (!h) return -1;
    }
    DWORD wr = WaitForSingleObject(h, INFINITE);
    if (wr != WAIT_OBJECT_0) {
        CloseHandle(h);
        return -1;
    }
    DWORD code = 0;
    if (!GetExitCodeProcess(h, &code)) {
        CloseHandle(h);
        return -1;
    }
    CloseHandle(h);
    if (out_status) *out_status = (int32_t)code;
    return 0;
}

int32_t hl_kill_pid(int32_t pid, int32_t sig) {
    if (pid <= 0) return -1;
    HANDLE h = hl_proc_peek((DWORD)pid);
    int opened = 0;
    if (!h) {
        h = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
        if (!h) return -1;
        opened = 1;
    }
    UINT exit_code = (sig > 0) ? (UINT)(128 + sig) : 1;
    BOOL ok = TerminateProcess(h, exit_code);
    if (opened) CloseHandle(h);
    return ok ? 0 : -1;
}

typedef struct HlPipeReader {
    HANDLE hRead;
    HlByteBuf buf;
} HlPipeReader;

static DWORD WINAPI hl_pipe_reader_thread(LPVOID raw) {
    HlPipeReader *pr = (HlPipeReader *)raw;
    uint8_t chunk[4096];
    for (;;) {
        DWORD got = 0;
        if (!ReadFile(pr->hRead, chunk, (DWORD)sizeof(chunk), &got, NULL) || got == 0) {
            break;
        }
        (void)hl_buf_append(&pr->buf, chunk, (size_t)got);
    }
    return 0;
}

int32_t hl_capture_argv(
    const char *prog,
    const char *const *args,
    size_t argc,
    const char **out_stdout,
    size_t *out_stdout_len,
    const char **out_stderr,
    size_t *out_stderr_len,
    int32_t *out_status
) {
    if (out_stdout) *out_stdout = "";
    if (out_stdout_len) *out_stdout_len = 0;
    if (out_stderr) *out_stderr = "";
    if (out_stderr_len) *out_stderr_len = 0;
    if (out_status) *out_status = -1;

    if (!prog || prog[0] == '\0') return -EINVAL;
    char *cmdline = hl_build_win_cmdline(prog, args, argc);
    if (!cmdline) return -ENOMEM;

    SECURITY_ATTRIBUTES sa;
    memset(&sa, 0, sizeof(sa));
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE out_rd = NULL, out_wr = NULL;
    HANDLE err_rd = NULL, err_wr = NULL;
    if (!CreatePipe(&out_rd, &out_wr, &sa, 0) || !CreatePipe(&err_rd, &err_wr, &sa, 0)) {
        if (out_rd) CloseHandle(out_rd);
        if (out_wr) CloseHandle(out_wr);
        if (err_rd) CloseHandle(err_rd);
        if (err_wr) CloseHandle(err_wr);
        free(cmdline);
        return -EIO;
    }

    (void)SetHandleInformation(out_rd, HANDLE_FLAG_INHERIT, 0);
    (void)SetHandleInformation(err_rd, HANDLE_FLAG_INHERIT, 0);

    fflush(NULL);
    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si));
    memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    si.hStdOutput = out_wr;
    si.hStdError = err_wr;

    BOOL ok = CreateProcessA(NULL, cmdline, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi);
    DWORD err = ok ? 0 : GetLastError();
    free(cmdline);
    CloseHandle(out_wr);
    CloseHandle(err_wr);

    if (!ok) {
        CloseHandle(out_rd);
        CloseHandle(err_rd);
        return hl_map_win_spawn_err(err);
    }

    HlPipeReader err_reader;
    memset(&err_reader, 0, sizeof(err_reader));
    err_reader.hRead = err_rd;
    HANDLE hErrThread = CreateThread(NULL, 0, hl_pipe_reader_thread, &err_reader, 0, NULL);

    HlPipeReader out_reader;
    memset(&out_reader, 0, sizeof(out_reader));
    out_reader.hRead = out_rd;
    (void)hl_pipe_reader_thread(&out_reader);

    if (hErrThread != NULL) {
        WaitForSingleObject(hErrThread, INFINITE);
        CloseHandle(hErrThread);
    } else {
        (void)hl_pipe_reader_thread(&err_reader);
    }

    CloseHandle(out_rd);
    CloseHandle(err_rd);

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 0;
    (void)GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);

    const char *out_s = hl_str_from_bytes((const char *)out_reader.buf.data, out_reader.buf.len);
    const char *err_s = hl_str_from_bytes((const char *)err_reader.buf.data, err_reader.buf.len);
    size_t out_len = out_reader.buf.len;
    size_t err_len = err_reader.buf.len;
    free(out_reader.buf.data);
    free(err_reader.buf.data);

    if (out_stdout) *out_stdout = out_s;
    if (out_stdout_len) *out_stdout_len = out_len;
    if (out_stderr) *out_stderr = err_s;
    if (out_stderr_len) *out_stderr_len = err_len;
    if (out_status) *out_status = (int32_t)code;
    return 0;
}

/* ---------- Stdio, 64-bit File Size, Formatting & Exe Path ---------- */

void hl_os_write_stderr(const char *data, size_t len) {
    if (!data || len == 0) return;
    HANDLE h = GetStdHandle(STD_ERROR_HANDLE);
    if (h != NULL && h != INVALID_HANDLE_VALUE) {
        size_t sent = 0;
        while (sent < len) {
            DWORD chunk = (len - sent > 65536) ? 65536 : (DWORD)(len - sent);
            DWORD written = 0;
            if (!WriteFile(h, data + sent, chunk, &written, NULL) || written == 0) {
                break;
            }
            sent += (size_t)written;
        }
        return;
    }
    (void)fwrite(data, 1, len, stderr);
    (void)fflush(stderr);
}

void hl_os_write_stdout_line(const char *data, size_t len) {
    if (data && len > 0) {
        (void)fwrite(data, 1, len, stdout);
    }
    (void)fputc('\n', stdout);
    (void)fflush(stdout);
}

int64_t hl_os_file_seek_end_tell(void *file_handle) {
    if (!file_handle) return -1;
    FILE *f = (FILE *)file_handle;
    if (_fseeki64(f, 0, SEEK_END) != 0) return -1;
    __int64 sz = _ftelli64(f);
    if (sz < 0) return -1;
    rewind(f);
    return (int64_t)sz;
}

int32_t hl_os_format_f64(double val, char *buf, size_t cap) {
    if (!buf || cap == 0) return 0;
    int n = snprintf(buf, cap, "%.15g", val);
    if (n < 0) return 0;
    if ((size_t)n >= cap) return (int32_t)(cap - 1);
    return (int32_t)n;
}

int64_t hl_exe_path(char *buf, size_t cap) {
    if (!buf || cap == 0) return -1;
    DWORD n = GetModuleFileNameA(NULL, buf, (DWORD)cap);
    if (n == 0 || n >= (DWORD)cap) return -1;
    buf[n] = '\0';
    return (int64_t)n;
}

int32_t hl_getpid(void) {
    return (int32_t)GetCurrentProcessId();
}

/* ---------- Win32 Environment, Clocks & Winsock2 Networking ---------- */

const char *hl_env_get(const char *name) {
    if (!name || name[0] == '\0') return NULL;
    char small_buf[4096];
    SetLastError(0);
    DWORD n = GetEnvironmentVariableA(name, small_buf, (DWORD)sizeof(small_buf));
    if (n == 0) {
        if (GetLastError() == ERROR_ENVVAR_NOT_FOUND) return NULL;
        return hl_str_from_bytes("", 0);
    }
    if (n < (DWORD)sizeof(small_buf)) {
        return hl_str_from_bytes(small_buf, (size_t)n);
    }
    char *big = (char *)malloc((size_t)n + 1);
    if (!big) return NULL;
    DWORD n2 = GetEnvironmentVariableA(name, big, n + 1);
    const char *res = (n2 > 0 && n2 <= n) ? hl_str_from_bytes(big, (size_t)n2) : NULL;
    free(big);
    return res;
}

int32_t hl_env_set(const char *name, const char *val) {
    if (!name || !val) return -1;
    return SetEnvironmentVariableA(name, val) ? 0 : -1;
}

int32_t hl_env_unset(const char *name) {
    if (!name) return -1;
    return SetEnvironmentVariableA(name, NULL) ? 0 : -1;
}

int32_t hl_env_cwd(char *buf, size_t cap) {
    if (!buf || cap == 0) return -1;
    DWORD n = GetCurrentDirectoryA((DWORD)cap, buf);
    return (n > 0 && n < (DWORD)cap) ? 0 : -1;
}

int64_t hl_time_now_ns(void) {
    FILETIME ft;
    GetSystemTimeAsFileTime(&ft);
    uint64_t ticks = ((uint64_t)ft.dwHighDateTime << 32) | (uint64_t)ft.dwLowDateTime;
    const uint64_t unix_epoch_ticks = 116444736000000000ULL;
    if (ticks < unix_epoch_ticks) return 0;
    return (int64_t)((ticks - unix_epoch_ticks) * 100ULL);
}

int64_t hl_time_monotonic_ns(void) {
    LARGE_INTEGER freq;
    LARGE_INTEGER cnt;
    if (!QueryPerformanceFrequency(&freq) || freq.QuadPart <= 0) return 0;
    if (!QueryPerformanceCounter(&cnt)) return 0;
    int64_t sec = cnt.QuadPart / freq.QuadPart;
    int64_t rem = cnt.QuadPart % freq.QuadPart;
    return sec * 1000000000LL + (rem * 1000000000LL) / freq.QuadPart;
}

void hl_time_sleep_ms(int64_t ms) {
    if (ms <= 0) return;
    if (ms > (int64_t)0x7FFFFFFF) ms = (int64_t)0x7FFFFFFF;
    Sleep((DWORD)ms);
}

static INIT_ONCE g_wsa_once = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK hl_wsa_init_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    WSADATA wsa;
    (void)WSAStartup(MAKEWORD(2, 2), &wsa);
    return TRUE;
}

static void hl_ensure_wsa(void) {
    InitOnceExecuteOnce(&g_wsa_once, hl_wsa_init_cb, NULL, NULL);
}

static int hl_parse_ipv4_numeric(const char *host, uint32_t *out_net_order) {
    if (!host || !out_net_order) return 0;
    uint8_t octets[4];
    const char *p = host;
    for (int part = 0; part < 4; part++) {
        if (*p < '0' || *p > '9') return 0;
        if (*p == '0' && p[1] >= '0' && p[1] <= '9') return 0;
        unsigned int val = 0;
        int digits = 0;
        while (*p >= '0' && *p <= '9') {
            val = val * 10 + (unsigned int)(*p - '0');
            if (val > 255) return 0;
            p++;
            digits++;
            if (digits > 3) return 0;
        }
        octets[part] = (uint8_t)val;
        if (part < 3) {
            if (*p != '.') return 0;
            p++;
        }
    }
    if (*p != '\0') return 0;
    memcpy(out_net_order, octets, 4);
    return 1;
}

static int hl_win_make_ipv4(const char *host, uint16_t port, struct sockaddr_in *out) {
    if (!host || !out) return 0;
    memset(out, 0, sizeof(*out));
    out->sin_family = AF_INET;
    out->sin_port = htons(port);
    uint32_t addr_be = 0;
    if (!hl_parse_ipv4_numeric(host, &addr_be)) return 0;
    out->sin_addr.s_addr = addr_be;
    return 1;
}

int64_t hl_net_tcp_listen(const char *host, uint16_t port) {
    hl_ensure_wsa();
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return -1;
    int one = 1;
    (void)setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&one, (int)sizeof(one));
    struct sockaddr_in sa;
    if (!hl_win_make_ipv4(host, port, &sa)) {
        closesocket(s);
        return -2;
    }
    if (bind(s, (struct sockaddr *)&sa, (int)sizeof(sa)) != 0) {
        closesocket(s);
        return -3;
    }
    if (listen(s, 128) != 0) {
        closesocket(s);
        return -4;
    }
    return (int64_t)s;
}

int64_t hl_net_tcp_connect(const char *host, uint16_t port) {
    hl_ensure_wsa();
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return -1;
    struct sockaddr_in sa;
    if (!hl_win_make_ipv4(host, port, &sa)) {
        closesocket(s);
        return -2;
    }
    if (connect(s, (struct sockaddr *)&sa, (int)sizeof(sa)) != 0) {
        closesocket(s);
        return -3;
    }
    return (int64_t)s;
}

int64_t hl_net_tcp_accept(int64_t listen_handle) {
    if (listen_handle < 0) return -1;
    SOCKET cs = accept((SOCKET)listen_handle, NULL, NULL);
    return (cs != INVALID_SOCKET) ? (int64_t)cs : -1;
}

int64_t hl_net_tcp_send(int64_t handle, const uint8_t *buf, size_t len) {
    if (handle < 0 || (!buf && len > 0)) return -1;
    int chunk = (len > (size_t)INT_MAX) ? INT_MAX : (int)len;
    int n = send((SOCKET)handle, (const char *)buf, chunk, 0);
    return (n != SOCKET_ERROR) ? (int64_t)n : -1;
}

int64_t hl_net_tcp_recv(int64_t handle, uint8_t *buf, size_t len) {
    if (handle < 0 || (!buf && len > 0)) return -1;
    int chunk = (len > (size_t)INT_MAX) ? INT_MAX : (int)len;
    int n = recv((SOCKET)handle, (char *)buf, chunk, 0);
    return (n != SOCKET_ERROR) ? (int64_t)n : -1;
}

int64_t hl_net_udp_bind(const char *host, uint16_t port) {
    hl_ensure_wsa();
    SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) return -1;
    struct sockaddr_in sa;
    if (!hl_win_make_ipv4(host, port, &sa)) {
        closesocket(s);
        return -2;
    }
    if (bind(s, (struct sockaddr *)&sa, (int)sizeof(sa)) != 0) {
        closesocket(s);
        return -3;
    }
    return (int64_t)s;
}

int64_t hl_net_udp_send_to(
    int64_t handle,
    const char *host,
    uint16_t port,
    const uint8_t *buf,
    size_t len
) {
    if (handle < 0 || (!buf && len > 0)) return -1;
    struct sockaddr_in sa;
    if (!hl_win_make_ipv4(host, port, &sa)) return -2;
    int chunk = (len > (size_t)INT_MAX) ? INT_MAX : (int)len;
    int n = sendto((SOCKET)handle, (const char *)buf, chunk, 0, (struct sockaddr *)&sa, (int)sizeof(sa));
    return (n != SOCKET_ERROR) ? (int64_t)n : -1;
}

int64_t hl_net_udp_recv(int64_t handle, uint8_t *buf, size_t len) {
    if (handle < 0 || (!buf && len > 0)) return -1;
    int chunk = (len > (size_t)INT_MAX) ? INT_MAX : (int)len;
    int n = recvfrom((SOCKET)handle, (char *)buf, chunk, 0, NULL, NULL);
    return (n != SOCKET_ERROR) ? (int64_t)n : -1;
}

uint16_t hl_net_local_port(int64_t handle) {
    if (handle < 0) return 0;
    struct sockaddr_in sa;
    int slen = (int)sizeof(sa);
    if (getsockname((SOCKET)handle, (struct sockaddr *)&sa, &slen) != 0) return 0;
    return ntohs(sa.sin_port);
}

void hl_net_close(int64_t handle) {
    if (handle >= 0) {
        (void)closesocket((SOCKET)handle);
    }
}

/* ---------- Win32 GC Lock, Thread Registry & Stop-The-World Scan ---------- */

typedef struct HlGcThread {
    DWORD tid;
    HANDLE hThread;
    uintptr_t stack_lo;
    uintptr_t stack_hi;
    int suspended;
    struct HlGcThread *next;
} HlGcThread;

static INIT_ONCE g_gc_lock_once = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_gc_lock;
static int g_os_gc_inited = 0;
static HlGcThread *g_gc_threads = NULL;

static BOOL CALLBACK hl_init_gc_lock_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    InitializeCriticalSection(&g_gc_lock);
    return TRUE;
}

static void hl_query_current_stack(uintptr_t *out_lo, uintptr_t *out_hi) {
    volatile uintptr_t anchor = 0;
    uintptr_t sp = (uintptr_t)&anchor;
    ULONG_PTR low = 0;
    ULONG_PTR high = 0;
    GetCurrentThreadStackLimits(&low, &high);

    uintptr_t lo = (uintptr_t)low;
    uintptr_t hi = (uintptr_t)high;
    if (hi == 0 || sp < lo || sp >= hi) {
        MEMORY_BASIC_INFORMATION mbi;
        if (VirtualQuery((LPCVOID)sp, &mbi, sizeof(mbi)) != 0) {
            lo = (uintptr_t)mbi.AllocationBase;
            hi = (uintptr_t)mbi.BaseAddress + (uintptr_t)mbi.RegionSize;
        } else {
            lo = sp > (1024 * 64) ? (sp - (1024 * 64)) : 0;
            hi = (sp + 4095) & ~(uintptr_t)4095;
        }
    }
    *out_lo = lo;
    *out_hi = hi;
}

static HlGcThread *hl_find_thread_unlocked(DWORD tid) {
    for (HlGcThread *cur = g_gc_threads; cur != NULL; cur = cur->next) {
        if (cur->tid == tid) return cur;
    }
    return NULL;
}

static HlGcThread *hl_register_current_thread_locked(uintptr_t lo, uintptr_t hi) {
    DWORD tid = GetCurrentThreadId();
    HlGcThread *existing = hl_find_thread_unlocked(tid);
    if (existing != NULL) return existing;

    HlGcThread *node = (HlGcThread *)calloc(1, sizeof(HlGcThread));
    if (!node) hl_panic("out of memory registering Win32 GC thread");

    HANDLE hDup = NULL;
    (void)DuplicateHandle(
        GetCurrentProcess(),
        GetCurrentThread(),
        GetCurrentProcess(),
        &hDup,
        THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION,
        FALSE,
        0
    );

    node->tid = tid;
    node->hThread = hDup;
    node->stack_lo = lo;
    node->stack_hi = hi;
    node->next = g_gc_threads;
    g_gc_threads = node;
    return node;
}

static void hl_unregister_current_thread_locked(void) {
    DWORD tid = GetCurrentThreadId();
    HlGcThread **pp = &g_gc_threads;
    while (*pp != NULL) {
        HlGcThread *cur = *pp;
        if (cur->tid == tid) {
            *pp = cur->next;
            if (cur->hThread != NULL) CloseHandle(cur->hThread);
            free(cur);
            return;
        }
        pp = &cur->next;
    }
}

void hl_os_gc_init(void) {
    if (g_os_gc_inited) return;
    g_os_gc_inited = 1;
    uintptr_t lo = 0, hi = 0;
    hl_query_current_stack(&lo, &hi);
    (void)hl_register_current_thread_locked(lo, hi);
}

void hl_os_gc_lock(void) {
    InitOnceExecuteOnce(&g_gc_lock_once, hl_init_gc_lock_cb, NULL, NULL);
    EnterCriticalSection(&g_gc_lock);
}

void hl_os_gc_unlock(void) {
    LeaveCriticalSection(&g_gc_lock);
}

static void hl_scan_context_gprs(const CONTEXT *ctx, HlGcMarkFn mark_cb) {
#if defined(_M_X64) || defined(__x86_64__)
    uintptr_t regs[16];
    regs[0] = (uintptr_t)ctx->Rax;
    regs[1] = (uintptr_t)ctx->Rbx;
    regs[2] = (uintptr_t)ctx->Rcx;
    regs[3] = (uintptr_t)ctx->Rdx;
    regs[4] = (uintptr_t)ctx->Rsi;
    regs[5] = (uintptr_t)ctx->Rdi;
    regs[6] = (uintptr_t)ctx->Rbp;
    regs[7] = (uintptr_t)ctx->Rsp;
    regs[8] = (uintptr_t)ctx->R8;
    regs[9] = (uintptr_t)ctx->R9;
    regs[10] = (uintptr_t)ctx->R10;
    regs[11] = (uintptr_t)ctx->R11;
    regs[12] = (uintptr_t)ctx->R12;
    regs[13] = (uintptr_t)ctx->R13;
    regs[14] = (uintptr_t)ctx->R14;
    regs[15] = (uintptr_t)ctx->R15;
    mark_cb((uintptr_t)&regs[0], (uintptr_t)&regs[16]);
#else
    mark_cb((uintptr_t)ctx, (uintptr_t)ctx + sizeof(CONTEXT));
#endif
}

#if defined(_MSC_VER)
__declspec(noinline)
#else
__attribute__((noinline))
#endif
static void hl_os_gc_scan_self(uintptr_t stack_lo, uintptr_t stack_hi, HlGcMarkFn mark_cb) {
    CONTEXT ctx;
    memset(&ctx, 0, sizeof(ctx));
    RtlCaptureContext(&ctx);
    hl_scan_context_gprs(&ctx, mark_cb);

    volatile uintptr_t marker = 0;
    uintptr_t sp = (uintptr_t)&marker;
    if (sp < stack_lo) sp = stack_lo;
    if (sp < stack_hi) {
        mark_cb(sp, stack_hi);
    }
}

void hl_os_gc_stop_and_scan(HlGcMarkFn mark_cb) {
    if (!mark_cb) return;
    hl_os_gc_init();

    DWORD self_tid = GetCurrentThreadId();
    HlGcThread *self_node = hl_find_thread_unlocked(self_tid);
    if (!self_node) {
        uintptr_t lo = 0, hi = 0;
        hl_query_current_stack(&lo, &hi);
        self_node = hl_register_current_thread_locked(lo, hi);
    }

    for (HlGcThread *t = g_gc_threads; t != NULL; t = t->next) {
        t->suspended = 0;
        if (t->tid == self_tid || t->hThread == NULL) continue;
        if (SuspendThread(t->hThread) != (DWORD)-1) {
            t->suspended = 1;
        }
    }

    for (HlGcThread *t = g_gc_threads; t != NULL; t = t->next) {
        if (!t->suspended || t->hThread == NULL) continue;
        CONTEXT ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.ContextFlags = CONTEXT_INTEGER | CONTEXT_CONTROL;
        if (GetThreadContext(t->hThread, &ctx)) {
            hl_scan_context_gprs(&ctx, mark_cb);
#if defined(_M_X64) || defined(__x86_64__)
            uintptr_t sp = (uintptr_t)ctx.Rsp;
#else
            uintptr_t sp = t->stack_lo;
#endif
            if (sp < t->stack_lo) sp = t->stack_lo;
            if (sp < t->stack_hi) {
                mark_cb(sp, t->stack_hi);
            }
        }
    }

    hl_os_gc_scan_self(self_node->stack_lo, self_node->stack_hi, mark_cb);
}

void hl_os_gc_resume_world(void) {
    for (HlGcThread *t = g_gc_threads; t != NULL; t = t->next) {
        if (t->suspended && t->hThread != NULL) {
            t->suspended = 0;
            (void)ResumeThread(t->hThread);
        }
    }
}

/* ---------- Portable Win32 Threading Primitives ---------- */

typedef struct HlWinThreadStart {
    HlThreadStartFn fn;
    void *arg;
    HANDLE ready_event;
} HlWinThreadStart;

static DWORD WINAPI hl_win_thread_trampoline(LPVOID raw) {
    HlWinThreadStart *st = (HlWinThreadStart *)raw;
    HlThreadStartFn fn = st->fn;
    void *volatile arg_keep = st->arg;
    HANDLE ready_ev = st->ready_event;

    uintptr_t lo = 0, hi = 0;
    hl_query_current_stack(&lo, &hi);

    hl_os_gc_lock();
    hl_os_gc_init();
    (void)hl_register_current_thread_locked(lo, hi);
    hl_os_gc_unlock();

    (void)SetEvent(ready_ev);

    (void)fn((void *)arg_keep);

    hl_os_gc_lock();
    hl_unregister_current_thread_locked();
    hl_os_gc_unlock();
    return 0;
}

int32_t hl_thread_spawn(HlThreadStartFn fn, void *arg, uint64_t *out_handle) {
    if (!fn || !out_handle) return -1;
    *out_handle = 0;

    uintptr_t parent_lo = 0, parent_hi = 0;
    hl_query_current_stack(&parent_lo, &parent_hi);
    hl_os_gc_lock();
    hl_os_gc_init();
    (void)hl_register_current_thread_locked(parent_lo, parent_hi);
    hl_os_gc_unlock();

    HlWinThreadStart *st = (HlWinThreadStart *)malloc(sizeof(HlWinThreadStart));
    if (!st) return -1;
    st->fn = fn;
    st->arg = arg;
    st->ready_event = CreateEventA(NULL, TRUE, FALSE, NULL);
    if (!st->ready_event) {
        free(st);
        return -1;
    }

    HANDLE h = CreateThread(NULL, 0, hl_win_thread_trampoline, st, 0, NULL);
    if (!h) {
        CloseHandle(st->ready_event);
        free(st);
        return -1;
    }

    WaitForSingleObject(st->ready_event, INFINITE);
    CloseHandle(st->ready_event);
    free(st);

    *out_handle = (uint64_t)(uintptr_t)h;
    return 0;
}

int32_t hl_thread_join(uint64_t handle) {
    if (handle == 0) return -1;
    HANDLE h = (HANDLE)(uintptr_t)handle;
    DWORD wr = WaitForSingleObject(h, INFINITE);
    CloseHandle(h);
    return wr == WAIT_OBJECT_0 ? 0 : -1;
}

void *hl_mutex_new(void) {
    CRITICAL_SECTION *cs = (CRITICAL_SECTION *)malloc(sizeof(CRITICAL_SECTION));
    if (!cs) hl_panic("out of memory allocating mutex");
    InitializeCriticalSection(cs);
    return cs;
}

void hl_mutex_lock(void *mtx) {
    if (mtx) EnterCriticalSection((CRITICAL_SECTION *)mtx);
}

void hl_mutex_unlock(void *mtx) {
    if (mtx) LeaveCriticalSection((CRITICAL_SECTION *)mtx);
}

void hl_mutex_destroy(void *mtx) {
    if (!mtx) return;
    DeleteCriticalSection((CRITICAL_SECTION *)mtx);
    free(mtx);
}

void *hl_cond_new(void) {
    CONDITION_VARIABLE *cv = (CONDITION_VARIABLE *)malloc(sizeof(CONDITION_VARIABLE));
    if (!cv) hl_panic("out of memory allocating condvar");
    InitializeConditionVariable(cv);
    return cv;
}

void hl_cond_wait(void *cv, void *mtx) {
    if (cv && mtx) {
        (void)SleepConditionVariableCS((CONDITION_VARIABLE *)cv, (CRITICAL_SECTION *)mtx, INFINITE);
    }
}

void hl_cond_signal(void *cv) {
    if (cv) WakeConditionVariable((CONDITION_VARIABLE *)cv);
}

void hl_cond_broadcast(void *cv) {
    if (cv) WakeAllConditionVariable((CONDITION_VARIABLE *)cv);
}

void hl_cond_destroy(void *cv) {
    free(cv);
}
