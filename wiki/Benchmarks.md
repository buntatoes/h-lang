# Benchmarks

`benchmarks/` has three small programs. `benchmarks/run.sh` compiles them at `-O3` against `runtime/hl_gc.hln` and runs each binary once. The times below are one `CLOCK_MONOTONIC` sample. The script does not warm up, repeat, or take a median.

Sieve and n-body are `@[nogc]` loops. JSON allocates classes, arrays, and strings through `runtime/hl_gc.hln` (the standalone stop-the-world conservative mark-and-sweep collector written in H), and it has no C or Ruby program next to it.

---

## Running the Benchmarks

From the repository root (after `make bootstrap`):

```bash
./benchmarks/run.sh
```

`benchmarks/run.sh` compiles with `build/bin/hlc -O3` and the H runtime object, and with `gcc -O3`. It runs the binaries in order, prints each program's own timing line, and deletes the binaries.

---

## Measured Results (Linux x86_64, Single Sample)

| Benchmark | Workload & check | H (`hlc -O3`) | C (`gcc -O3`) | Ruby |
| :--- | :--- | :--- | :--- | :--- |
| **Sieve of Eratosthenes** | `N = 10,000,000`, `count = 664579` | 14.74 ms | 11.63 ms | 605.91 ms |
| **N-body** | 5 bodies, `2,000,000` steps, `energy = -0.169026286` | 76.53 ms | 74.66 ms | — |
| **JSON parse + stringify** | `20,000` roundtrips of `std/json` (`runtime/hl_gc.hln`) | 194.85 ms | — | — |

---

## What the programs do

### 1. N-body

`benchmarks/nbody.hln` uses value structs and operator methods:

```ruby
@[repr(C)]
struct Vec3
  x: F64
  y: F64
  z: F64

  @[nogc]
  def +(o: Vec3) -> Vec3
    Vec3.new(@x + o.x, @y + o.y, @z + o.z)
  end

  @[nogc]
  def -(o: Vec3) -> Vec3
    Vec3.new(@x - o.x, @y - o.y, @z - o.z)
  end

  @[nogc]
  def *(s: F64) -> Vec3
    Vec3.new(@x * s, @y * s, @z * s)
  end

  @[nogc]
  def norm2() -> F64
    @x * @x + @y * @y + @z * @z
  end
end
```

`nbody.hln` and `nbody.c` are the same algorithm: five bodies, the same arithmetic, and `sqrt` from libm. The H side uses unboxed `struct` values and `@[nogc]` methods. The C side uses `static inline` helpers. One sample of that loop landed at 76.53 ms for H and 74.66 ms for gcc. That is one sample of this kernel. The repo has no IR or assembly diff, so it does not show that LLVM inlined the operators or that the machine code matches.

### 2. Sieve

`sieve.hln` runs inside `@[nogc]` `with_arena`, takes `p = is_comp.ptr`, and indexes a `Ptr[U8]`. `compiler/codegen.hln` inserts `hl_bounds_check` for `Array`, `Slice`, and `StaticArray`. It does not insert that check for `Ptr`, so bounds checks are not in this loop.

The setup is different. H allocates with `malloc`, zeroes the block, then walks it again to store zeros. `sieve.c` uses `calloc` and does not do that second pass. On this sample that showed up as 14.74 ms against gcc's 11.63 ms.

The Ruby program is MRI walking a 10-million-element `Array`. It printed 605.91 ms on the same run. That compares an LLVM loop over a byte buffer with an interpreter and a Ruby array. It is not a comparison with another compiled language.

### 3. JSON

`json_bench.hln` parses one nested object and stringifies it 20,000 times through `std/json`, which allocates `class`, `Array[T]`, and `String` values. On this single run with `runtime/hl_gc.hln` it printed 194.85 ms (slower than the earlier Boehm sample because `runtime/hl_gc.hln` is a simple conservative mark-and-sweep collector without generational or thread-local arenas). There is no C or Ruby twin.

---

Return to [Wiki Home](Home.md)
