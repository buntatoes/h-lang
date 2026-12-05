#if defined(_WIN32)
#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <sys/stat.h>
#endif

#include "hl_runtime.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Parse up to 3 leading numeric dot-separated version components (major.minor.patch). */
static int hl_parse_semver(const char *s, int *maj, int *min, int *pat) {
    if (!s || s[0] < '0' || s[0] > '9') return 0;
    int nums[3] = { 0, 0, 0 };
    int idx = 0;
    const char *p = s;
    while (*p != '\0' && idx < 3) {
        if (*p < '0' || *p > '9') break;
        int v = 0;
        while (*p >= '0' && *p <= '9') {
            v = v * 10 + (*p - '0');
            p++;
        }
        nums[idx++] = v;
        if (*p == '.') {
            p++;
        } else {
            break;
        }
    }
    if (idx == 0) return 0;
    *maj = nums[0];
    *min = nums[1];
    *pat = nums[2];
    return 1;
}

static int hl_semver_gt(int a0, int a1, int a2, int b0, int b1, int b2) {
    if (a0 != b0) return a0 > b0;
    if (a1 != b1) return a1 > b1;
    return a2 > b2;
}

#if defined(_WIN32)

typedef struct HlHostfxrInitParamsW {
    size_t size;
    const wchar_t *host_path;
    const wchar_t *dotnet_root;
} HlHostfxrInitParamsW;

typedef int32_t (__cdecl *HlFxrInitConfigWFn)(
    const wchar_t *runtime_config_path,
    const HlHostfxrInitParamsW *params,
    void **out_handle
);
typedef int32_t (__cdecl *HlFxrGetDelegateFn)(
    void *handle,
    int32_t delegate_type,
    void **out_delegate
);
typedef int32_t (__cdecl *HlFxrCloseFn)(void *handle);
typedef int32_t (__stdcall *HlLoadAssemblyGetFnW)(
    const wchar_t *assembly_path,
    const wchar_t *type_name,
    const wchar_t *method_name,
    const wchar_t *delegate_type_name,
    void *reserved,
    void **out_delegate
);

typedef struct HlDotNetHost {
    HMODULE lib;
    void *fxr_handle;
    HlLoadAssemblyGetFnW load_fn;
    HlFxrCloseFn close_fn;
} HlDotNetHost;

static wchar_t *hl_utf8_to_wide(const char *s) {
    if (!s) return NULL;
    int need = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
    if (need <= 0) return NULL;
    wchar_t *buf = (wchar_t *)malloc((size_t)need * sizeof(wchar_t));
    if (!buf) return NULL;
    if (MultiByteToWideChar(CP_UTF8, 0, s, -1, buf, need) <= 0) {
        free(buf);
        return NULL;
    }
    return buf;
}

static int hl_find_fxr_in_root_win(const char *root, char *out_path, size_t cap) {
    if (!root || root[0] == '\0') return 0;
    char fxr_dir[2048];
    int n = snprintf(fxr_dir, sizeof(fxr_dir), "%s\\host\\fxr\\*", root);
    if (n <= 0 || (size_t)n >= sizeof(fxr_dir)) return 0;

    WIN32_FIND_DATAA fd;
    HANDLE h = FindFirstFileA(fxr_dir, &fd);
    if (h == INVALID_HANDLE_VALUE) return 0;

    char best_name[264] = "";
    int best_maj = -1, best_min = -1, best_pat = -1;
    do {
        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
        if (fd.cFileName[0] == '.') continue;
        int maj = 0, min = 0, pat = 0;
        if (hl_parse_semver(fd.cFileName, &maj, &min, &pat)) {
            if (best_maj < 0 || hl_semver_gt(maj, min, pat, best_maj, best_min, best_pat)) {
                char cand[2048];
                int cn = snprintf(cand, sizeof(cand), "%s\\host\\fxr\\%s\\hostfxr.dll", root, fd.cFileName);
                if (cn > 0 && (size_t)cn < sizeof(cand) && GetFileAttributesA(cand) != INVALID_FILE_ATTRIBUTES) {
                    best_maj = maj;
                    best_min = min;
                    best_pat = pat;
                    snprintf(best_name, sizeof(best_name), "%s", fd.cFileName);
                }
            }
        }
    } while (FindNextFileA(h, &fd));
    FindClose(h);

    if (best_name[0] == '\0') return 0;
    int on = snprintf(out_path, cap, "%s\\host\\fxr\\%s\\hostfxr.dll", root, best_name);
    return (on > 0 && (size_t)on < cap) ? 1 : 0;
}

static HMODULE hl_load_hostfxr_win(const char *explicit_root, char *out_root, size_t root_cap) {
    char dll_path[2048];
    if (out_root && root_cap > 0) out_root[0] = '\0';

    if (explicit_root && explicit_root[0] != '\0') {
        if (hl_find_fxr_in_root_win(explicit_root, dll_path, sizeof(dll_path))) {
            wchar_t *wpath = hl_utf8_to_wide(dll_path);
            if (wpath) {
                HMODULE m = LoadLibraryW(wpath);
                free(wpath);
                if (m) {
                    if (out_root && root_cap > 0) snprintf(out_root, root_cap, "%s", explicit_root);
                    return m;
                }
            }
        }
    }

    char env_root[2048];
    DWORD er = GetEnvironmentVariableA("DOTNET_ROOT", env_root, (DWORD)sizeof(env_root));
    if (er > 0 && er < (DWORD)sizeof(env_root)) {
        if (hl_find_fxr_in_root_win(env_root, dll_path, sizeof(dll_path))) {
            wchar_t *wpath = hl_utf8_to_wide(dll_path);
            if (wpath) {
                HMODULE m = LoadLibraryW(wpath);
                free(wpath);
                if (m) {
                    if (out_root && root_cap > 0) snprintf(out_root, root_cap, "%s", env_root);
                    return m;
                }
            }
        }
    }

    char pf_buf[2048];
    DWORD pfr = GetEnvironmentVariableA("ProgramFiles", pf_buf, (DWORD)sizeof(pf_buf));
    if (pfr > 0 && pfr < (DWORD)sizeof(pf_buf)) {
        char pf_dotnet[2048];
        int pn = snprintf(pf_dotnet, sizeof(pf_dotnet), "%s\\dotnet", pf_buf);
        if (pn > 0 && (size_t)pn < sizeof(pf_dotnet) &&
            hl_find_fxr_in_root_win(pf_dotnet, dll_path, sizeof(dll_path))) {
            wchar_t *wpath = hl_utf8_to_wide(dll_path);
            if (wpath) {
                HMODULE m = LoadLibraryW(wpath);
                free(wpath);
                if (m) {
                    if (out_root && root_cap > 0) snprintf(out_root, root_cap, "%s", pf_dotnet);
                    return m;
                }
            }
        }
    }

    const char *fallback_root = "C:\\Program Files\\dotnet";
    if (hl_find_fxr_in_root_win(fallback_root, dll_path, sizeof(dll_path))) {
        wchar_t *wpath = hl_utf8_to_wide(dll_path);
        if (wpath) {
            HMODULE m = LoadLibraryW(wpath);
            free(wpath);
            if (m) {
                if (out_root && root_cap > 0) snprintf(out_root, root_cap, "%s", fallback_root);
                return m;
            }
        }
    }

    return LoadLibraryW(L"hostfxr.dll");
}

void *hl_dotnet_open(const char *runtime_config_path, const char *dotnet_root) {
    if (!runtime_config_path || runtime_config_path[0] == '\0') return NULL;

    char detected_root[2048];
    HMODULE lib = hl_load_hostfxr_win(dotnet_root, detected_root, sizeof(detected_root));
    if (!lib) return NULL;

    HlFxrInitConfigWFn init_fn = (HlFxrInitConfigWFn)(void *)GetProcAddress(lib, "hostfxr_initialize_for_runtime_config");
    HlFxrGetDelegateFn get_del_fn = (HlFxrGetDelegateFn)(void *)GetProcAddress(lib, "hostfxr_get_runtime_delegate");
    HlFxrCloseFn close_fn = (HlFxrCloseFn)(void *)GetProcAddress(lib, "hostfxr_close");
    if (!init_fn || !get_del_fn || !close_fn) return NULL;

    wchar_t *wcfg = hl_utf8_to_wide(runtime_config_path);
    if (!wcfg) return NULL;

    wchar_t full_cfg[4096];
    const wchar_t *cfg_arg = wcfg;
    DWORD cfg_len = GetFullPathNameW(wcfg, (DWORD)(sizeof(full_cfg) / sizeof(full_cfg[0])), full_cfg, NULL);
    if (cfg_len > 0 && cfg_len < (DWORD)(sizeof(full_cfg) / sizeof(full_cfg[0]))) {
        cfg_arg = full_cfg;
    }

    const char *use_root = (dotnet_root && dotnet_root[0] != '\0') ? dotnet_root :
                           (detected_root[0] != '\0' ? detected_root : NULL);
    wchar_t *wroot = use_root ? hl_utf8_to_wide(use_root) : NULL;

    HlHostfxrInitParamsW params;
    HlHostfxrInitParamsW *params_ptr = NULL;
    if (wroot) {
        params.size = sizeof(HlHostfxrInitParamsW);
        params.host_path = NULL;
        params.dotnet_root = wroot;
        params_ptr = &params;
    }

    void *fxr_handle = NULL;
    int32_t rc = init_fn(cfg_arg, params_ptr, &fxr_handle);
    free(wcfg);
    free(wroot);
    if (rc < 0 || !fxr_handle) return NULL;

    void *load_ptr = NULL;
    int32_t drc = get_del_fn(fxr_handle, 5, &load_ptr);
    if (drc < 0 || !load_ptr) {
        (void)close_fn(fxr_handle);
        return NULL;
    }

    HlDotNetHost *host = (HlDotNetHost *)calloc(1, sizeof(HlDotNetHost));
    if (!host) {
        (void)close_fn(fxr_handle);
        return NULL;
    }
    host->lib = lib;
    host->fxr_handle = fxr_handle;
    host->load_fn = (HlLoadAssemblyGetFnW)load_ptr;
    host->close_fn = close_fn;
    return host;
}

void *hl_dotnet_get_fn(
    void *host_handle,
    const char *assembly_path,
    const char *type_name,
    const char *method_name,
    const char *delegate_type_name
) {
    if (!host_handle || !assembly_path || !type_name || !method_name) return NULL;
    HlDotNetHost *host = (HlDotNetHost *)host_handle;
    if (!host->load_fn) return NULL;

    wchar_t *wasm = hl_utf8_to_wide(assembly_path);
    wchar_t *wtype = hl_utf8_to_wide(type_name);
    wchar_t *wmeth = hl_utf8_to_wide(method_name);
    wchar_t *wdel = delegate_type_name ? hl_utf8_to_wide(delegate_type_name) : NULL;
    if (!wasm || !wtype || !wmeth || (delegate_type_name && !wdel)) {
        free(wasm);
        free(wtype);
        free(wmeth);
        free(wdel);
        return NULL;
    }

    wchar_t full_asm[4096];
    const wchar_t *asm_arg = wasm;
    DWORD full_len = GetFullPathNameW(wasm, (DWORD)(sizeof(full_asm) / sizeof(full_asm[0])), full_asm, NULL);
    if (full_len > 0 && full_len < (DWORD)(sizeof(full_asm) / sizeof(full_asm[0]))) {
        asm_arg = full_asm;
    }

    const wchar_t *del_arg = delegate_type_name ? wdel : (const wchar_t *)(intptr_t)-1;
    void *out_fn = NULL;
    int32_t rc = host->load_fn(asm_arg, wtype, wmeth, del_arg, NULL, &out_fn);

    free(wasm);
    free(wtype);
    free(wmeth);
    free(wdel);
    return (rc == 0) ? out_fn : NULL;
}

void hl_dotnet_close(void *host_handle) {
    if (!host_handle) return;
    HlDotNetHost *host = (HlDotNetHost *)host_handle;
    if (host->fxr_handle && host->close_fn) {
        (void)host->close_fn(host->fxr_handle);
        host->fxr_handle = NULL;
    }
    free(host);
}

#else

typedef struct HlHostfxrInitParamsA {
    size_t size;
    const char *host_path;
    const char *dotnet_root;
} HlHostfxrInitParamsA;

typedef int32_t (*HlFxrInitConfigAFn)(
    const char *runtime_config_path,
    const HlHostfxrInitParamsA *params,
    void **out_handle
);
typedef int32_t (*HlFxrGetDelegateFn)(
    void *handle,
    int32_t delegate_type,
    void **out_delegate
);
typedef int32_t (*HlFxrCloseFn)(void *handle);
typedef int32_t (*HlLoadAssemblyGetFnA)(
    const char *assembly_path,
    const char *type_name,
    const char *method_name,
    const char *delegate_type_name,
    void *reserved,
    void **out_delegate
);

typedef struct HlDotNetHost {
    void *lib;
    void *fxr_handle;
    HlLoadAssemblyGetFnA load_fn;
    HlFxrCloseFn close_fn;
} HlDotNetHost;

static int hl_find_fxr_in_root_posix(const char *root, char *out_path, size_t cap) {
    if (!root || root[0] == '\0') return 0;
    char fxr_dir[2048];
    int n = snprintf(fxr_dir, sizeof(fxr_dir), "%s/host/fxr", root);
    if (n <= 0 || (size_t)n >= sizeof(fxr_dir)) return 0;

    DIR *d = opendir(fxr_dir);
    if (!d) return 0;

    char best_name[264] = "";
    int best_maj = -1, best_min = -1, best_pat = -1;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        int maj = 0, min = 0, pat = 0;
        if (hl_parse_semver(ent->d_name, &maj, &min, &pat)) {
            if (best_maj < 0 || hl_semver_gt(maj, min, pat, best_maj, best_min, best_pat)) {
                char cand[2048];
                int cn = snprintf(cand, sizeof(cand), "%s/host/fxr/%s/libhostfxr.so", root, ent->d_name);
                struct stat st;
                if (cn > 0 && (size_t)cn < sizeof(cand) && stat(cand, &st) == 0) {
                    best_maj = maj;
                    best_min = min;
                    best_pat = pat;
                    snprintf(best_name, sizeof(best_name), "%s", ent->d_name);
                }
            }
        }
    }
    closedir(d);

    if (best_name[0] == '\0') return 0;
    int on = snprintf(out_path, cap, "%s/host/fxr/%s/libhostfxr.so", root, best_name);
    return (on > 0 && (size_t)on < cap) ? 1 : 0;
}

static void *hl_load_hostfxr_posix(const char *explicit_root, char *out_root, size_t root_cap) {
    char so_path[2048];
    if (out_root && root_cap > 0) out_root[0] = '\0';

    const char *env_root = getenv("DOTNET_ROOT");
    const char *roots[5];
    int nr = 0;
    if (explicit_root && explicit_root[0] != '\0') roots[nr++] = explicit_root;
    if (env_root && env_root[0] != '\0') roots[nr++] = env_root;
    roots[nr++] = "/usr/share/dotnet";
    roots[nr++] = "/usr/lib/dotnet";
    roots[nr++] = "/usr/local/share/dotnet";

    for (int i = 0; i < nr; i++) {
        if (hl_find_fxr_in_root_posix(roots[i], so_path, sizeof(so_path))) {
            void *lib = dlopen(so_path, RTLD_LAZY | RTLD_LOCAL);
            if (lib) {
                if (out_root && root_cap > 0) snprintf(out_root, root_cap, "%s", roots[i]);
                return lib;
            }
        }
    }
    return dlopen("libhostfxr.so", RTLD_LAZY | RTLD_LOCAL);
}

void *hl_dotnet_open(const char *runtime_config_path, const char *dotnet_root) {
    if (!runtime_config_path || runtime_config_path[0] == '\0') return NULL;

    char detected_root[2048];
    void *lib = hl_load_hostfxr_posix(dotnet_root, detected_root, sizeof(detected_root));
    if (!lib) return NULL;

    HlFxrInitConfigAFn init_fn = NULL;
    HlFxrGetDelegateFn get_del_fn = NULL;
    HlFxrCloseFn close_fn = NULL;
    *(void **)(&init_fn) = dlsym(lib, "hostfxr_initialize_for_runtime_config");
    *(void **)(&get_del_fn) = dlsym(lib, "hostfxr_get_runtime_delegate");
    *(void **)(&close_fn) = dlsym(lib, "hostfxr_close");
    if (!init_fn || !get_del_fn || !close_fn) return NULL;

    const char *use_root = (dotnet_root && dotnet_root[0] != '\0') ? dotnet_root :
                           (detected_root[0] != '\0' ? detected_root : NULL);
    HlHostfxrInitParamsA params;
    HlHostfxrInitParamsA *params_ptr = NULL;
    if (use_root) {
        params.size = sizeof(HlHostfxrInitParamsA);
        params.host_path = NULL;
        params.dotnet_root = use_root;
        params_ptr = &params;
    }

    void *fxr_handle = NULL;
    int32_t rc = init_fn(runtime_config_path, params_ptr, &fxr_handle);
    if (rc < 0 || !fxr_handle) return NULL;

    void *load_ptr = NULL;
    int32_t drc = get_del_fn(fxr_handle, 5, &load_ptr);
    if (drc < 0 || !load_ptr) {
        (void)close_fn(fxr_handle);
        return NULL;
    }

    HlDotNetHost *host = (HlDotNetHost *)calloc(1, sizeof(HlDotNetHost));
    if (!host) {
        (void)close_fn(fxr_handle);
        return NULL;
    }
    host->lib = lib;
    host->fxr_handle = fxr_handle;
    *(void **)(&host->load_fn) = load_ptr;
    host->close_fn = close_fn;
    return host;
}

void *hl_dotnet_get_fn(
    void *host_handle,
    const char *assembly_path,
    const char *type_name,
    const char *method_name,
    const char *delegate_type_name
) {
    if (!host_handle || !assembly_path || !type_name || !method_name) return NULL;
    HlDotNetHost *host = (HlDotNetHost *)host_handle;
    if (!host->load_fn) return NULL;

    const char *del_arg = delegate_type_name ? delegate_type_name : (const char *)(intptr_t)-1;
    void *out_fn = NULL;
    int32_t rc = host->load_fn(assembly_path, type_name, method_name, del_arg, NULL, &out_fn);
    return (rc == 0) ? out_fn : NULL;
}

void hl_dotnet_close(void *host_handle) {
    if (!host_handle) return;
    HlDotNetHost *host = (HlDotNetHost *)host_handle;
    if (host->fxr_handle && host->close_fn) {
        (void)host->close_fn(host->fxr_handle);
        host->fxr_handle = NULL;
    }
    free(host);
}

#endif
