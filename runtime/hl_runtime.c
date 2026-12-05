#include "hl_runtime.h"

#include <gc/gc.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static int32_t g_hl_argc = 0;
static char **g_hl_argv = NULL;

void hl_init(void) {
    GC_INIT();
}

void hl_init_args(int32_t argc, char **argv) {
    g_hl_argc = argc;
    g_hl_argv = argv;
    GC_INIT();
}

int32_t hl_argc(void) {
    return g_hl_argc;
}

const char *hl_argv(int32_t idx) {
    if (idx < 0 || idx >= g_hl_argc || !g_hl_argv || !g_hl_argv[idx]) return "";
    return g_hl_argv[idx];
}

size_t hl_cstr_len(const char *s) {
    return s ? strlen(s) : 0;
}

const char *hl_read_file(const char *path, size_t *out_len) {
    if (!path) return NULL;
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return NULL;
    }
    long sz = ftell(f);
    if (sz < 0) {
        fclose(f);
        return NULL;
    }
    rewind(f);
    size_t n = (size_t)sz;
    char *buf = (char *)hl_gc_alloc_atomic(n + 1);
    if (n > 0) {
        size_t got = fread(buf, 1, n, f);
        if (got != n) {
            fclose(f);
            return NULL;
        }
    }
    buf[n] = '\0';
    fclose(f);
    if (out_len) *out_len = n;
    return buf;
}

int32_t hl_write_file(const char *path, const char *data, size_t len) {
    if (!path) return -1;
    FILE *f = fopen(path, "wb");
    if (!f) return -1;
    if (len > 0 && data) {
        if (fwrite(data, 1, len, f) != len) {
            fclose(f);
            return -1;
        }
    }
    return fclose(f) == 0 ? 0 : -1;
}

int32_t hl_run_cmd(const char *cmd) {
    if (!cmd) return -1;
    int status = system(cmd);
    if (status == -1) return -1;
    if (WIFEXITED(status)) return (int32_t)WEXITSTATUS(status);
    return 128;
}

int32_t hl_remove_file(const char *path) {
    if (!path) return -1;
    return remove(path) == 0 ? 0 : -1;
}

void hl_eputs(const char *msg) {
    fprintf(stderr, "%s\n", msg ? msg : "");
}

int32_t hl_getpid(void) {
    return (int32_t)getpid();
}

void *hl_gc_alloc(size_t size) {
    void *ptr = GC_MALLOC(size > 0 ? size : 1);
    if (!ptr) hl_panic("out of GC memory");
    return ptr;
}

void *hl_gc_alloc_atomic(size_t size) {
    size_t n = size > 0 ? size : 1;
    void *ptr = GC_MALLOC_ATOMIC(n);
    if (!ptr) hl_panic("out of GC atomic memory");
    memset(ptr, 0, n);
    return ptr;
}

HlArray *hl_array_new(size_t elem_size, size_t init_len) {
    HlArray *arr = (HlArray *)hl_gc_alloc(sizeof(HlArray));
    arr->len = init_len;
    arr->cap = init_len;
    if (init_len > 0 && elem_size > 0) {
        arr->data = hl_gc_alloc(init_len * elem_size);
    } else {
        arr->data = NULL;
    }
    return arr;
}

void *hl_array_push_slot(HlArray *arr, size_t elem_size) {
    if (!arr) hl_panic("null array in push");
    size_t esz = elem_size > 0 ? elem_size : 1;
    if (arr->len >= arr->cap) {
        size_t new_cap = arr->cap == 0 ? 4 : arr->cap * 2;
        void *new_data = hl_gc_alloc(new_cap * esz);
        if (arr->len > 0 && arr->data != NULL) {
            memcpy(new_data, arr->data, arr->len * esz);
        }
        arr->data = new_data;
        arr->cap = new_cap;
    }
    size_t idx = arr->len;
    arr->len = idx + 1;
    return (uint8_t *)arr->data + idx * esz;
}

void *hl_array_pop_slot(HlArray *arr, size_t elem_size) {
    if (!arr || arr->len == 0) return NULL;
    size_t esz = elem_size > 0 ? elem_size : 1;
    arr->len -= 1;
    return (uint8_t *)arr->data + arr->len * esz;
}

void hl_bounds_check(size_t index, size_t len) {
    if (index >= len) {
        fprintf(stderr, "H runtime panic: index %zu out of bounds for length %zu\n", index, len);
        abort();
    }
}

void hl_slice_check(size_t start, size_t stop, size_t len) {
    if (start > stop || stop > len) {
        fprintf(stderr, "H runtime panic: slice range %zu..%zu out of bounds for length %zu\n", start, stop, len);
        abort();
    }
}

void *hl_manual_alloc(size_t size) {
    void *ptr = calloc(1, size > 0 ? size : 1);
    if (!ptr) hl_panic("out of manual heap memory");
    return ptr;
}

void hl_manual_free(void *ptr) {
    free(ptr);
}

static HlArenaBlock *arena_new_block(HlArenaBlock *prev, size_t cap) {
    HlArenaBlock *blk = (HlArenaBlock *)malloc(sizeof(HlArenaBlock) + cap);
    if (!blk) hl_panic("out of arena memory");
    blk->prev = prev;
    blk->cap = cap;
    blk->used = 0;
    return blk;
}

HlArena *hl_arena_create(size_t initial_cap) {
    size_t cap = initial_cap >= 256 ? initial_cap : 4096;
    HlArena *arena = (HlArena *)malloc(sizeof(HlArena));
    if (!arena) hl_panic("out of arena header memory");
    arena->default_block_size = cap;
    arena->current = arena_new_block(NULL, cap);
    return arena;
}

void *hl_arena_alloc(HlArena *arena, size_t size, size_t align) {
    if (!arena) hl_panic("null arena");
    size_t a = align > 0 ? align : 8;
    size_t sz = size > 0 ? size : 1;

    HlArenaBlock *blk = arena->current;
    size_t aligned = (blk->used + (a - 1)) & ~(a - 1);
    if (aligned + sz > blk->cap) {
        size_t next_cap = arena->default_block_size;
        if (sz + a > next_cap) next_cap = sz + a;
        blk = arena_new_block(blk, next_cap);
        arena->current = blk;
        aligned = 0;
    }

    void *out = blk->data + aligned;
    blk->used = aligned + sz;
    memset(out, 0, sz);
    return out;
}

void hl_arena_destroy(HlArena *arena) {
    if (!arena) return;
    HlArenaBlock *blk = arena->current;
    while (blk) {
        HlArenaBlock *prev = blk->prev;
        free(blk);
        blk = prev;
    }
    free(arena);
}

const char *hl_str_concat_len(
    const char *a_ptr,
    size_t a_len,
    const char *b_ptr,
    size_t b_len,
    size_t *out_len
) {
    size_t total = a_len + b_len;
    char *buf = (char *)hl_gc_alloc_atomic(total + 1);
    if (a_len > 0 && a_ptr) memcpy(buf, a_ptr, a_len);
    if (b_len > 0 && b_ptr) memcpy(buf + a_len, b_ptr, b_len);
    buf[total] = '\0';
    if (out_len) *out_len = total;
    return buf;
}

const char *hl_i64_to_str_len(int64_t val, size_t *out_len) {
    char tmp[32];
    int n = snprintf(tmp, sizeof(tmp), "%" PRId64, val);
    if (n < 0) n = 0;
    char *buf = (char *)hl_gc_alloc_atomic((size_t)n + 1);
    if (n > 0) memcpy(buf, tmp, (size_t)n);
    buf[n] = '\0';
    if (out_len) *out_len = (size_t)n;
    return buf;
}

const char *hl_u64_to_str_len(uint64_t val, size_t *out_len) {
    char tmp[32];
    int n = snprintf(tmp, sizeof(tmp), "%" PRIu64, val);
    if (n < 0) n = 0;
    char *buf = (char *)hl_gc_alloc_atomic((size_t)n + 1);
    if (n > 0) memcpy(buf, tmp, (size_t)n);
    buf[n] = '\0';
    if (out_len) *out_len = (size_t)n;
    return buf;
}

const char *hl_f64_to_str_len(double val, size_t *out_len) {
    char tmp[64];
    int n = snprintf(tmp, sizeof(tmp), "%.15g", val);
    if (n < 0) n = 0;
    char *buf = (char *)hl_gc_alloc_atomic((size_t)n + 1);
    if (n > 0) memcpy(buf, tmp, (size_t)n);
    buf[n] = '\0';
    if (out_len) *out_len = (size_t)n;
    return buf;
}

const char *hl_bool_to_str_len(bool val, size_t *out_len) {
    if (val) {
        if (out_len) *out_len = 4;
        return "true";
    }
    if (out_len) *out_len = 5;
    return "false";
}

const char *hl_str_from_bytes(const char *ptr, size_t len) {
    char *buf = (char *)hl_gc_alloc_atomic(len + 1);
    if (len > 0 && ptr) memcpy(buf, ptr, len);
    buf[len] = '\0';
    return buf;
}

bool hl_str_eq_len(const char *a_ptr, size_t a_len, const char *b_ptr, size_t b_len) {
    if (a_len != b_len) return false;
    if (a_len == 0 || a_ptr == b_ptr) return true;
    return memcmp(a_ptr, b_ptr, a_len) == 0;
}

int32_t hl_puts(const char *cstr) {
    return (int32_t)puts(cstr ? cstr : "nil");
}

int32_t hl_puts_len(const char *ptr, size_t len) {
    if (ptr && len > 0) {
        (void)fwrite(ptr, 1, len, stdout);
    }
    return (int32_t)fputc('\n', stdout);
}

void hl_panic(const char *msg) {
    fprintf(stderr, "H runtime panic: %s\n", msg ? msg : "unknown error");
    abort();
}
