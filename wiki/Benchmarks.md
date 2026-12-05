# Benchmarks

`benchmarks/` has three small programs. `benchmarks/run.sh` compiles them at `-O3` and runs each binary once. The times below are that one `CLOCK_MONOTONIC` sample from inside the process. The script does not warm up, repeat, or take a median, so a few milliseconds of movement is noise and these figures are not a stable result.

H is compiled with `hlc -O3`, which runs LLVM `LLVMRunPasses("default<O3>")`. The C programs are compiled with `gcc -O3`. Sieve and n-body are `@[nogc]` loops over raw pointers and value structs. They are not the default path (`class`, `Array[T]`, `String`, Boehm GC). JSON is that default path, and it has no C or Ruby program next to it.

---

## Running the Benchmarks

From the repository root (after `zig build self-host`):

```bash
./benchmarks/run.sh
```

`benchmarks/run.sh` compiles with `hlc-pure -O3 --runtime zig-out/lib/libhl_runtime_h.o` and `gcc -O3`, runs the binaries in order, prints each program's own timing line, and deletes the binaries.

---

## Measured Results (Linux x86_64)

| Benchmark | Workload & check | H (`hlc -O3`) | C (`gcc -O3`) | Ruby |
| :--- | :--- | :--- | :--- | :--- |
| **Sieve of Eratosthenes** | `N = 10,000,000`, `count = 664579` | 13.75 ms | 11.21 ms | 585.97 ms |
| **N-body** | 5 bodies, `2,000,000` steps, `energy = -0.169026286` | 75.37 ms | 76.00 ms | — |
| **JSON parse + stringify** | `20,000` roundtrips of `std/json` | 40.29 ms | — | — |

---

## What the programs do

### 1. N-body

`benchmarks/nbody.hl` uses value structs and operator methods:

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

`nbody.hl` and `nbody.c` are the same algorithm: five bodies, the same arithmetic, and `sqrt` from libm. The H side uses unboxed `struct` values and `@[nogc]` methods. The C side uses `static inline` helpers. One sample of that loop landed at 75.37 ms for H and 76.00 ms for gcc. That is one sample of this kernel. The repo has no IR or assembly diff, so it does not show that LLVM inlined the operators or that the machine code matches.

### 2. Sieve

`sieve.hl` runs inside `@[nogc]` `with_arena`, takes `p = is_comp.ptr`, and indexes a `Ptr[U8]`. `compiler/codegen.hl` inserts `hl_bounds_check` for `Array`, `Slice`, and `StaticArray`. It does not insert that check for `Ptr`, so bounds checks are not in this loop.

The setup is different. H allocates with `malloc`, zeroes the block, then walks it again to store zeros. `sieve.c` uses `calloc` and does not do that second pass. On this sample that showed up as 13.75 ms against gcc's 11.21 ms.

The Ruby program is MRI walking a 10-million-element `Array`. It printed 585.97 ms on the same run. That compares an LLVM loop over a byte buffer with an interpreter and a Ruby array. It is not a comparison with another compiled language.

### 3. JSON

`json_bench.hl` parses one nested object and stringifies it 20,000 times through `std/json`, which allocates `class`, `Array[T]`, and `String` values on the Boehm heap. This sample printed 40.29 ms. There is no C or Ruby twin, so the number is only a self-timing.

---

Return to [Wiki Home](Home.md)
