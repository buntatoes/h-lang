# Memory Tier Examples

These four programs solve the same problem across all four memory tiers in **H**: parsing a 6-record request telemetry batch (`route_id,status,latency_ms`) and computing `count`, `total_ms`, `avg_ms`, `max_ms`, `alerts`, and `penalty`.

Every tier reads the same input dataset and produces the same result:

```text
count=6 total_ms=540 avg_ms=90 max_ms=240 alerts=3 penalty=400
```

## Files

| File | Tier | Memory Model |
| :--- | :--- | :--- |
| `01_stay_on_gc.hln` | Tier 1 (Default GC) | `class`, `Array[T]`, `std/str` splitting, GC `String`, escaping closure |
| `02_hybrid_nogc_hot_loop.hln` | Tier 2 (Hybrid) | GC `main()` calling a `@[nogc]` hot path with value `struct`s, `Slice[U8]`, `with_arena(512)`, and a stack closure |
| `03_full_nogc.hln` | Tier 3 (`--no-gc`) | Whole-target `--no-gc`, `Heap.alloc_slice` + `defer`, `with_arena(512)`, zero-alloc `Interface` dispatch via `&val`, C `printf` |
| `04_freestanding_core.hln` | Tier 4 (`--freestanding`) | Zero-GC, zero-libc object file with `StaticArray`, `@[repr(C)]` bitfields, caller buffers, and C-ABI exports |

## Running the Examples

```bash
# Tier 1: Default GC
hlc run examples/memory_tiers/01_stay_on_gc.hln

# Tier 2: Hybrid (GC outer + @[nogc] hot path)
hlc run examples/memory_tiers/02_hybrid_nogc_hot_loop.hln

# Tier 3: Target-wide --no-gc (zero collector linked)
hlc --no-gc examples/memory_tiers/03_full_nogc.hln -o /tmp/tier3_demo && /tmp/tier3_demo
rm -f /tmp/tier3_demo

# Tier 4: Freestanding native object + C11 header (zero GC, zero libc)
hlc -c --freestanding -O2 --emit-c-header /tmp/tier4_core.h \
  examples/memory_tiers/04_freestanding_core.hln -o /tmp/tier4_core.o
nm /tmp/tier4_core.o
rm -f /tmp/tier4_core.h /tmp/tier4_core.o
```

For the full walkthrough and decision criteria, see `wiki/GC-and-Systems-Guide.md`.
