#include "hl_runtime.h"

#include <gc/gc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void hl_init(void) {
    GC_INIT();
}

void *hl_gc_alloc(size_t size) {
    void *ptr = GC_MALLOC(size > 0 ? size : 1);
    if (!ptr) hl_panic("out of GC memory");
    return ptr;
}

void *hl_gc_alloc_atomic(size_t size) {
    void *ptr = GC_MALLOC_ATOMIC(size > 0 ? size : 1);
    if (!ptr) hl_panic("out of GC atomic memory");
    memset(ptr, 0, size > 0 ? size : 1);
    return ptr;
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

const char *hl_str_from_cstr(const char *s) {
    if (!s) return "";
    size_t len = strlen(s);
    char *buf = (char *)hl_gc_alloc_atomic(len + 1);
    memcpy(buf, s, len + 1);
    return buf;
}

const char *hl_str_concat(const char *a, const char *b) {
    const char *sa = a ? a : "";
    const char *sb = b ? b : "";
    size_t la = strlen(sa);
    size_t lb = strlen(sb);
    char *buf = (char *)hl_gc_alloc_atomic(la + lb + 1);
    memcpy(buf, sa, la);
    memcpy(buf + la, sb, lb);
    buf[la + lb] = '\0';
    return buf;
}

const char *hl_i64_to_str(int64_t val) {
    char tmp[32];
    int n = snprintf(tmp, sizeof(tmp), "%lld", (long long)val);
    if (n < 0) return "0";
    char *buf = (char *)hl_gc_alloc_atomic((size_t)n + 1);
    memcpy(buf, tmp, (size_t)n + 1);
    return buf;
}

const char *hl_f64_to_str(double val) {
    char tmp[64];
    int n = snprintf(tmp, sizeof(tmp), "%.15g", val);
    if (n < 0) return "0";
    char *buf = (char *)hl_gc_alloc_atomic((size_t)n + 1);
    memcpy(buf, tmp, (size_t)n + 1);
    return buf;
}

const char *hl_bool_to_str(bool val) {
    return val ? "true" : "false";
}

int32_t hl_puts(const char *s) {
    return (int32_t)puts(s ? s : "nil");
}

void hl_print_i64(int64_t val) {
    printf("%lld\n", (long long)val);
}

void hl_print_f64(double val) {
    printf("%.15g\n", val);
}

void hl_panic(const char *msg) {
    fprintf(stderr, "H-lang runtime panic: %s\n", msg ? msg : "unknown error");
    abort();
}
