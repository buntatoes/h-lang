# Benchmarks

Cross-language runtime and compile-time benchmarks live in [`BENCHMARKS.md`](../BENCHMARKS.md) and the standalone [`buntatoes/hbench`](https://github.com/buntatoes/hbench) repository. This page summarizes the compile-time scaling results, links to the 15-benchmark runtime suite, and documents the smaller in-repository smoke scripts under `benchmarks/`.

---

## Compile-Time Scaling (`hbench`, 3 Ascending Sweeps)

Recorded across 3 ascending sweeps (`200` to `20,000` generated LOC) on Linux `x86_64` (`AMD Ryzen 9 7950X3D`) using [`scripts/bench_compile.py`](https://github.com/buntatoes/hbench/blob/main/scripts/bench_compile.py). Every language generates identical 3-field `u64` structs, 4-iteration branching bitwise functions, and a dispatch loop in `main`, seeded from runtime `argc` / `os.Args` / `hl_argc()` so `-O3` cannot constant-fold the call chain. Every iteration adds a unique comment nonce, disables compiler caches (`v -nocache`, pre-warmed Go stdlib only), and verifies exact `RESULT=` checksum parity.

Compilers: `gcc 16.2.1`, `clang 23.1.5`, `V 0.5.3`, `go 1.27.4`, `rustc 1.100.1`, `hlc 0.3.3` (LLVM and `--backend c`).

### Debug (`-O0` / `v -nocache` / `go -gcflags=all=-N -l`)

| Scale | Units | C (`gcc`) | C (`clang`) | V (`v`) | Go (`go`) | Rust (`rustc`) | **H (`hlc`)** | H (`--backend c`) | H Throughput |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `200 LOC` | 10 | 35.4 ms | 43.2 ms | 301.2 ms | 131.1 ms | 56.9 ms | **28.0 ms** | 54.9 ms | 8,250 LOC/s |
| `1k LOC` | 50 | 53.6 ms | 48.7 ms | 321.9 ms | 137.2 ms | 74.5 ms | **34.9 ms** | 93.4 ms | 31,870 LOC/s |
| `2.5k LOC` | 125 | 94.2 ms | 60.1 ms | 358.4 ms | 151.0 ms | 108.4 ms | **48.7 ms** | 164.7 ms | 56,717 LOC/s |
| `5k LOC` | 250 | 152.9 ms | 76.3 ms | 435.2 ms | 168.8 ms | 162.0 ms | **73.3 ms** | 288.8 ms | 75,163 LOC/s |
| `10k LOC` | 500 | 275.7 ms | 113.1 ms | 578.6 ms | 210.0 ms | 277.3 ms | **129.7 ms** | 548.7 ms | 84,928 LOC/s |
| `20k LOC` | 1000 | 529.1 ms | 187.1 ms | 888.6 ms | 289.6 ms | 507.2 ms | **254.7 ms** | 1075.3 ms | 86,415 LOC/s |

### Release (`-O3` / `v -nocache -prod` / `go build`)

| Scale | Units | C (`gcc`) | C (`clang`) | V (`v`) | Go (`go`) | Rust (`rustc`) | **H (`hlc`)** | H (`--backend c`) | H Throughput |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `200 LOC` | 10 | 62.5 ms | 63.0 ms | 965.7 ms | 136.9 ms | 90.5 ms | **47.6 ms** | 79.6 ms | 4,851 LOC/s |
| `1k LOC` | 50 | 175.1 ms | 131.7 ms | 1109.2 ms | 147.6 ms | 188.1 ms | **127.1 ms** | 198.6 ms | 8,742 LOC/s |
| `2.5k LOC` | 125 | 402.0 ms | 284.7 ms | 1421.2 ms | 176.3 ms | 414.4 ms | **259.3 ms** | 432.6 ms | 10,648 LOC/s |
| `5k LOC` | 250 | 907.6 ms | 588.9 ms | 1991.4 ms | 221.8 ms | 876.5 ms | **553.0 ms** | 956.8 ms | 9,966 LOC/s |
| `10k LOC` | 500 | 1833.7 ms | 1406.0 ms | 3115.1 ms | 342.7 ms | 2366.5 ms | **1356.3 ms** | 1927.2 ms | 8,118 LOC/s |
| `20k LOC` | 1000 | 3911.4 ms | 4098.6 ms | 5726.6 ms | 302.3 ms | 8070.3 ms | **4088.1 ms** | 4105.1 ms | 5,384 LOC/s |

See [`BENCHMARKS.md`](../BENCHMARKS.md) for the full 15-workload cross-language runtime suite (C, C3, Rust, D, V, Go, C#, and H).

---

## In-Repository Smoke Benchmarks (`benchmarks/run.sh`)

`benchmarks/` has three small programs. `benchmarks/run.sh` compiles them at `-O3` against `runtime/hl_gc.hln` and runs each binary once. The times below are one `CLOCK_MONOTONIC` sample. The script does not warm up, repeat, or take a median.

Sieve and n-body are `@[nogc]` loops. JSON allocates classes, arrays, and strings through `runtime/hl_gc.hln` (the standalone stop-the-world conservative mark-and-sweep collector written in H), and it has no C or Ruby program next to it. The JSON time below was measured on the earlier collector before 64 KiB BIBOP slabs, per-thread TLABs, atomic scalar arrays, and field pointer bitmasks were added.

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

`json_bench.hln` parses one nested object and stringifies it 20,000 times through `std/json`, which allocates `class`, `Array[T]`, and `String` values. On that earlier pre-TLAB/pre-BIBOP run of `runtime/hl_gc.hln`, it printed 194.85 ms (still a non-generational stop-the-world conservative collector). There is no C or Ruby twin.

---

Return to [Wiki Home](Home.md)
