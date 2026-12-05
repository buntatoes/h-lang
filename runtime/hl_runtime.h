#ifndef HL_RUNTIME_H
#define HL_RUNTIME_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct HlArenaBlock {
    struct HlArenaBlock *prev;
    size_t cap;
    size_t used;
    uint8_t data[];
} HlArenaBlock;

typedef struct HlArena {
    HlArenaBlock *current;
    size_t default_block_size;
} HlArena;

void hl_init(void);

/* GC-managed allocations (Boehm GC) */
void *hl_gc_alloc(size_t size);
void *hl_gc_alloc_atomic(size_t size);

/* Manual heap allocation (zero GC overhead) */
void *hl_manual_alloc(size_t size);
void hl_manual_free(void *ptr);

/* Scoped bump arena allocator */
HlArena *hl_arena_create(size_t initial_cap);
void *hl_arena_alloc(HlArena *arena, size_t size, size_t align);
void hl_arena_destroy(HlArena *arena);

/* Strings and I/O helpers */
const char *hl_str_from_cstr(const char *s);
const char *hl_str_concat(const char *a, const char *b);
const char *hl_i64_to_str(int64_t val);
const char *hl_f64_to_str(double val);
const char *hl_bool_to_str(bool val);
int32_t hl_puts(const char *s);
void hl_print_i64(int64_t val);
void hl_print_f64(double val);
void hl_panic(const char *msg);

#endif
