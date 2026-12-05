#ifndef HL_RUNTIME_H
#define HL_RUNTIME_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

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

typedef struct HlArray {
    void *data;
    size_t len;
    size_t cap;
} HlArray;

void hl_init(void);
void hl_init_args(int32_t argc, char **argv);
int32_t hl_argc(void);
const char *hl_argv(int32_t idx);
size_t hl_cstr_len(const char *s);
const char *hl_read_file(const char *path, size_t *out_len);
int32_t hl_write_file(const char *path, const char *data, size_t len);
int32_t hl_run_cmd(const char *cmd);
int32_t hl_remove_file(const char *path);
void hl_eputs(const char *msg);
int32_t hl_getpid(void);

/* GC-managed allocations (Boehm GC) */
void *hl_gc_alloc(size_t size);
void *hl_gc_alloc_atomic(size_t size);

/* GC-managed growable Array[T] helpers */
HlArray *hl_array_new(size_t elem_size, size_t init_len);
void *hl_array_push_slot(HlArray *arr, size_t elem_size);
void *hl_array_pop_slot(HlArray *arr, size_t elem_size);

/* Runtime bounds and slice range checks */
void hl_bounds_check(size_t index, size_t len);
void hl_slice_check(size_t start, size_t stop, size_t len);

/* Manual heap allocation */
void *hl_manual_alloc(size_t size);
void hl_manual_free(void *ptr);

/* Scoped bump arena allocator */
HlArena *hl_arena_create(size_t initial_cap);
void *hl_arena_alloc(HlArena *arena, size_t size, size_t align);
void hl_arena_destroy(HlArena *arena);

/* { ptr, len } NUL-terminated base-pointer String helpers */
const char *hl_str_concat_len(
    const char *a_ptr,
    size_t a_len,
    const char *b_ptr,
    size_t b_len,
    size_t *out_len
);
const char *hl_i64_to_str_len(int64_t val, size_t *out_len);
const char *hl_u64_to_str_len(uint64_t val, size_t *out_len);
const char *hl_f64_to_str_len(double val, size_t *out_len);
const char *hl_bool_to_str_len(bool val, size_t *out_len);
const char *hl_str_from_bytes(const char *ptr, size_t len);
bool hl_str_eq_len(const char *a_ptr, size_t a_len, const char *b_ptr, size_t b_len);

int32_t hl_puts(const char *cstr);
int32_t hl_puts_len(const char *ptr, size_t len);
void hl_panic(const char *msg);

#endif
