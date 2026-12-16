# Hybrid Memory Examples (GC Shell + `@[nogc]` Arena Hot Path)

Most standalone **H** programs work best in a hybrid split: keep the outer application shell on the garbage collector (`class`, `Array[T]`, `String` formatting, configuration, and reporting) while isolating the single throughput- or latency-critical loop behind `@[nogc]` and `with_arena`.

This gives you concise application code outside the loop and a compiler-checked guarantee that the inner loop performs zero GC allocations.

## The Pattern

1. **High-level GC shell:** Load configuration, build route tables or scene graphs, format human-readable output, and hold coarse-grained state in `class` objects and `Array[T]`.
2. **Slice and value boundary:** Pass raw byte views (`s.slice(0, s.len)` / `Slice[T]`) into the `@[nogc]` entry point and return unboxed value `struct` results (counts, metrics, or offset spans).
3. **Scoped `with_arena` scratch:** Allocate temporary per-batch or per-frame buffers inside `with_arena(N) do |scratch| ... end`. Requests up to 512 bytes start on the caller's stack frame; larger scratch blocks are freed in bulk on scope exit, and `compiler/region.hln` prevents arena pointers from escaping.
4. **Persistent off-GC state when needed:** For large arrays that live across many ticks (such as simulation buffers), allocate once with `Heap.alloc_slice[T](n)` paired with `defer Heap.free_slice(...)`, while still using `with_arena` for per-tick scratch work.

## Examples

| File | Outer GC Shell | `@[nogc]` Hot Path |
| :--- | :--- | :--- |
| `01_log_analytics_arena.hln` | `class ServiceSummary`, `Array[ServiceSummary]`, formatted multi-row report | 20,000-record CSV telemetry parser & per-service aggregator running in 256-record `with_arena(8192)` windows |
| `02_http_frame_parser_hybrid.hln` | `class RouteEndpoint`, route table, selective `String` promotion & response rendering | Batched HTTP request-line, query-param, and header parser in a 512-byte inline stack `with_arena(512)` returning `ByteSpan` offsets |
| `03_game_frame_arena_scratch.hln` | `class WorldSpec` & `class EmitterConfig` level loader | 60-tick particle step over persistent `Heap.alloc_slice` SOA arrays + per-tick `with_arena(4096)` CSR spatial grid binning |

## Running the Examples

```bash
hlc run examples/hybrid/01_log_analytics_arena.hln
hlc run examples/hybrid/02_http_frame_parser_hybrid.hln
hlc run examples/hybrid/03_game_frame_arena_scratch.hln
```

For the full 4-tier progression (Default GC -> Hybrid `@[nogc]` -> `--no-gc` -> `--freestanding`), see `examples/memory_tiers/` and `wiki/GC-and-Systems-Guide.md`.
