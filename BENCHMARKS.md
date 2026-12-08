# H Synthetic Benchmarks

> **Disclaimer:** These are **synthetic microbenchmarks**, not real-world applications. They are published only to give a rough, reproducible picture of where the **H** compiler (`hlc`) currently sits on single-threaded compute, parsing, compression, hashing, and heap-allocation kernels compared to other compiled and JIT-compiled languages. Numbers come from one Linux `x86_64` machine and one toolchain snapshot; results will differ across CPUs, OSes, compiler versions, flags, and real application workloads.

The full cross-language source code and harness live in [`buntatoes/hbench`](https://github.com/buntatoes/hbench).

---

## Methodology & Caveats

- **Suite:** 15 single-threaded synthetic benchmarks (`01_sieve` through `15_regex_nfa`) implemented with the same algorithms, data structures, and workloads across **C**, **C3**, **Rust**, **D**, **V**, **Go**, **C#**, and **H**.
- **Parity check:** Every binary prints a deterministic `RESULT=...` checksum. The harness verifies 8-way exact output parity before timing and on every timed sample.
- **Sampling:** 3 independent full-suite passes on Linux `x86_64`, each running `python3 scripts/run.py --langs c,c3,rs,d,v,go,cs,h --warmup 1 --runs 5` (1 warmup + 5 timed runs per pass = **15 timed samples** per language per benchmark).
- **Measurement:** Wall-clock process execution time (`time.perf_counter()`), so startup and teardown are included for every binary.
- **Important limits and differences between languages:**
  - **C# (.NET 10):** Process wall-clock time includes .NET host startup and tiered JIT compilation on every invocation; short-running benchmarks (`03_matmul`, `09_json_parse`, `12_raytrace`) are heavily affected by cold-process JIT/startup overhead compared to AOT binaries.
  - **Memory management (`08_binary_trees`):** C and C3 use manual `malloc`/`free`, Rust uses `Box<Node>` with deterministic drop, while H (`runtime/hl_gc.hln`), D, V, Go, and C# rely on garbage collection.
  - **Bounds checking & compiler flags:** Each compiler uses its standard release optimization flags (`gcc -O3 -std=c11 -lm`, `c3c compile -O3`, `rustc -C opt-level=3`, `ldc2 -O3 -release -boundscheck=off`, `v -prod`, `go build`, `dotnet csc.dll -optimize+`, `hlc -O3`). Rust, Go, and C# keep runtime bounds checks on slice/array indexing; D disables them via `-boundscheck=off`; H inserts `hl_bounds_check` on `Array`/`Slice`/`StaticArray` indexing and does not insert it on raw `Ptr` indexing.
  - **Platform & Hardware:** Linux `x86_64` on an AMD Ryzen 9 7950X3D with a Gen5 NVMe SSD.

### Toolchain Versions

| Language | Compiler & Flags | Version |
| :--- | :--- | :--- |
| **C** | `gcc -O3 -std=c11 -lm` | `gcc 16.2.1` |
| **C3** | `c3c compile -O3` | `c3c 0.8.6` |
| **Rust** | `rustc -C opt-level=3` | `rustc 1.100.1` |
| **D** | `ldc2 -O3 -release -boundscheck=off` | `ldc2 1.43.0` |
| **V** | `v -prod` | `V 0.5.3` |
| **Go** | `go build` | `go 1.27.4` |
| **C#** | `csc.dll -optimize+` / `dotnet` | `.NET 10.0.114` |
| **H** | `hlc -O3` | `hlc 0.3.2` |

---

## Combined 15-Sample Medians (3 Passes × 5 Timed Runs, Lower Is Faster)

All values are medians in **milliseconds (ms)** across all 15 timed samples from the 3 passes.

| Benchmark | C (`gcc`) | C3 (`c3c`) | Rust (`rustc`) | D (`ldc2`) | V (`v -prod`) | Go (`go`) | C# (`.NET`) | **H (`hlc`)** |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `01_sieve` | 70.22 ms | 77.48 ms | 67.15 ms | 69.45 ms | 71.32 ms | 112.26 ms | 123.01 ms | **69.86 ms** |
| `02_nbody` | 750.25 ms | 755.87 ms | 880.31 ms | 758.19 ms | 1854.77 ms | 1926.29 ms | 1039.58 ms | **756.22 ms** |
| `03_matmul` | 17.49 ms | 19.63 ms | 18.42 ms | 19.28 ms | 18.75 ms | 56.25 ms | 58.14 ms | **18.89 ms** |
| `04_mandelbrot` | 772.47 ms | 821.22 ms | 821.70 ms | 824.16 ms | 773.90 ms | 777.76 ms | 842.44 ms | **824.07 ms** |
| `05_quicksort` | 93.09 ms | 92.53 ms | 95.66 ms | 93.08 ms | 94.13 ms | 96.75 ms | 151.14 ms | **91.47 ms** |
| `06_sha256` | 297.03 ms | 630.17 ms | 315.89 ms | 329.88 ms | 297.57 ms | 332.29 ms | 399.46 ms | **326.57 ms** |
| `07_hashmap` | 148.71 ms | 149.11 ms | 160.04 ms | 150.12 ms | 153.16 ms | 175.71 ms | 188.73 ms | **150.26 ms** |
| `08_binary_trees` | 181.67 ms | 257.12 ms | 260.21 ms | 303.90 ms | 117.95 ms | 209.07 ms | 172.37 ms | **164.23 ms** |
| `09_json_parse` | 11.60 ms | 11.31 ms | 11.58 ms | 11.48 ms | 12.25 ms | 14.29 ms | 107.19 ms | **11.94 ms** |
| `10_dijkstra` | 88.85 ms | 75.09 ms | 89.35 ms | 89.92 ms | 215.72 ms | 108.18 ms | 143.94 ms | **90.08 ms** |
| `11_fft` | 80.79 ms | 71.26 ms | 71.73 ms | 71.47 ms | 91.00 ms | 78.97 ms | 95.29 ms | **72.07 ms** |
| `12_raytrace` | 16.46 ms | 21.72 ms | 15.56 ms | 20.45 ms | 22.79 ms | 20.21 ms | 202.88 ms | **24.47 ms** |
| `13_lz77` | 45.42 ms | 56.43 ms | 43.58 ms | 42.51 ms | 58.76 ms | 56.09 ms | 90.15 ms | **43.80 ms** |
| `14_blake3` | 132.78 ms | 245.10 ms | 154.92 ms | 146.03 ms | 132.71 ms | 381.84 ms | 1280.71 ms | **142.05 ms** |
| `15_regex_nfa` | 378.80 ms | 279.16 ms | 375.00 ms | 249.99 ms | 380.17 ms | 432.81 ms | 431.65 ms | **340.31 ms** |

---

## H Stability Across the 3 Passes

Per-pass medians (`Run 1`, `Run 2`, `Run 3`) and full min–max range across all 15 samples for `hlc 0.3.2`:

| Benchmark | Run 1 | Run 2 | Run 3 | 15-Sample Median | Min – Max | Parity Checksum |
| :--- | ---: | ---: | ---: | ---: | ---: | :--- |
| `01_sieve` | 69.86 ms | 69.06 ms | 70.24 ms | 69.86 ms | 67.56 – 75.53 ms | `RESULT=5761455:17422162` |
| `02_nbody` | 755.23 ms | 756.49 ms | 756.22 ms | 756.22 ms | 754.87 – 758.15 ms | `RESULT=-169031665` |
| `03_matmul` | 18.94 ms | 18.85 ms | 18.83 ms | 18.89 ms | 18.36 – 19.51 ms | `RESULT=26242188:15750000` |
| `04_mandelbrot` | 823.63 ms | 823.57 ms | 825.11 ms | 824.07 ms | 823.21 – 826.27 ms | `RESULT=1594960:14681621457362101993` |
| `05_quicksort` | 90.36 ms | 91.53 ms | 92.04 ms | 91.47 ms | 90.34 – 92.64 ms | `RESULT=1:19606741146561:9231308693830019223:18446737634249660920` |
| `06_sha256` | 327.26 ms | 326.53 ms | 326.36 ms | 326.57 ms | 325.51 – 329.46 ms | `RESULT=52bc53846995fd9be5576e1806b9aa336ed6c8a7ca6dba6ee19ca791617d1a53` |
| `07_hashmap` | 150.26 ms | 149.33 ms | 150.37 ms | 150.26 ms | 147.19 – 160.06 ms | `RESULT=1500000:1500000:5625008250000` |
| `08_binary_trees` | 164.07 ms | 163.66 ms | 166.27 ms | 164.23 ms | 163.07 – 168.97 ms | `RESULT=262143:14592688:131071` |
| `09_json_parse` | 11.88 ms | 12.03 ms | 11.94 ms | 11.94 ms | 11.57 – 12.24 ms | `RESULT=200000:3250000:4999950000:4999950000:66666` |
| `10_dijkstra` | 88.93 ms | 89.14 ms | 96.77 ms | 90.08 ms | 86.30 – 106.35 ms | `RESULT=1301433947 4191` |
| `11_fft` | 71.24 ms | 71.91 ms | 72.87 ms | 72.07 ms | 70.90 – 74.58 ms | `RESULT=3998720:789757` |
| `12_raytrace` | 24.73 ms | 24.12 ms | 24.54 ms | 24.47 ms | 23.94 – 25.05 ms | `RESULT=9817260:12124669:15460613` |
| `13_lz77` | 43.83 ms | 44.22 ms | 43.66 ms | 43.80 ms | 42.86 – 45.13 ms | `RESULT=1843973:6235489784869813101` |
| `14_blake3` | 140.88 ms | 142.05 ms | 143.73 ms | 142.05 ms | 140.44 – 145.56 ms | `RESULT=4ec337e3aad2c0aaa15e0b62f2e7d10c41aba0c3a4fa48f439e41c686e797ca7` |
| `15_regex_nfa` | 340.31 ms | 341.02 ms | 337.77 ms | 340.31 ms | 329.18 – 348.52 ms | `RESULT=99806:12534607399846086761` |

---

## Workload Descriptions

- `01_sieve` — Odd-only bit-packed Sieve of Eratosthenes up to `100,000,000`.
- `02_nbody` — 5-body gravitational N-body integration over `20,000,000` steps.
- `03_matmul` — Dense `512 × 512` `f64` `i-k-j` matrix multiplication.
- `04_mandelbrot` — `2048 × 2048` Mandelbrot fractal (`max_iter = 256`) with FNV-1a checksum.
- `05_quicksort` — Iterative median-of-3 Hoare quicksort + insertion-sort cutoff over `2,000,000` `u64` values.
- `06_sha256` — Pure-language streaming SHA-256 over `128 MiB`.
- `07_hashmap` — Open-addressing linear-probing hash table (`1.5M` inserts, `500k` deletes, `500k` inserts, `2M` lookups).
- `08_binary_trees` — Heap-allocated binary tree churn up to depth `16` (stretch depth `17`).
- `09_json_parse` — Recursive-descent byte-level JSON parser over `100,000` generated records (`~15 MiB`).
- `10_dijkstra` — Sparse directed graph shortest paths (`200,000` nodes, `1,200,000` edges, 3 sources, binary min-heap).
- `11_fft` — In-place radix-2 Cooley-Tukey 1D FFT (`N = 262,144`, `12` passes).
- `12_raytrace` — `512 × 512` 3D ray tracer (6 spheres + checkerboard plane, shadow rays, up to 4 reflection bounces).
- `13_lz77` — Hash-table LZ77 compression + full round-trip decompression and FNV-1a check over a `16 MiB` corpus.
- `14_blake3` — Pure-language streaming BLAKE3 Merkle-tree hashing over `128 MiB`.
- `15_regex_nfa` — 29-state Thompson NFA bytecode VM (`.*(err|warn)[0-9]+:[a-z]+(dx|vk)[0-9a-f]+`) across `400,000` 64-byte lines.

---

## Reproducing Locally

```bash
git clone https://github.com/buntatoes/hbench.git
cd hbench
python3 scripts/run.py --langs c,c3,rs,d,v,go,cs,h --warmup 1 --runs 5
```

---

## Compile-Time Scaling (C, V, Go, Rust, and H)

Recorded across 3 ascending low-to-high sweeps (`200` to `20,000` LOC) on the same Linux `x86_64` machine (`AMD Ryzen 9 7950X3D`, Gen5 NVMe) with `gcc 16.2.1`, `clang 23.1.5`, `V 0.5.3`, `go 1.27.4`, `rustc 1.100.1`, and `hlc 0.3.3` (both LLVM and `--backend c`). Each unit generates one distinct 3-field `u64` struct, one 4-iteration branching bitwise function, and one call in `main` folded into a verified `RESULT=` checksum.

- **Fairness notes:** Every language seeds the accumulator from runtime `argc` / `os.Args` / `hl_argc()` so `-O3` cannot constant-fold the call chain away. Go's stdlib (`fmt`/`os`/runtime) was pre-warmed once before timing (matching precompiled `libc`, `libstd.rlib`, and H's runtime), while a unique per-run source comment forced a full recompile of the benchmark file each iteration. V was run with `-nocache` to avoid reusing cached builds, which also rebuilds its C builtin layer each run (incremental TCC builds on small edits are faster in daily V use). `hlc --backend c` emits C and invokes `gcc`. In Release at scale, `hlc -O3` tracks right beside `clang -O3` because both run LLVM 23 `-O3`, while Go is much faster thanks to its non-LLVM SSA compiler.

### Debug Compile Time (3-Sweep Median, Lower Is Faster)

Flags: `gcc -O0`, `clang -O0`, `v -nocache`, `go build -gcflags=all=-N -l`, `rustc -C opt-level=0`, `hlc -O0`, `hlc --backend c -O0`

| Scale | Units | C (`gcc`) | C (`clang`) | V (`v`) | Go (`go`) | Rust (`rustc`) | **H (`hlc`)** | H (`--backend c`) | H Throughput |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `200 LOC` | 10 | 35.4 ms | 43.2 ms | 301.2 ms | 131.1 ms | 56.9 ms | **28.0 ms** | 54.9 ms | 8,250 LOC/s |
| `1k LOC` | 50 | 53.6 ms | 48.7 ms | 321.9 ms | 137.2 ms | 74.5 ms | **34.9 ms** | 93.4 ms | 31,870 LOC/s |
| `2.5k LOC` | 125 | 94.2 ms | 60.1 ms | 358.4 ms | 151.0 ms | 108.4 ms | **48.7 ms** | 164.7 ms | 56,717 LOC/s |
| `5k LOC` | 250 | 152.9 ms | 76.3 ms | 435.2 ms | 168.8 ms | 162.0 ms | **73.3 ms** | 288.8 ms | 75,163 LOC/s |
| `10k LOC` | 500 | 275.7 ms | 113.1 ms | 578.6 ms | 210.0 ms | 277.3 ms | **129.7 ms** | 548.7 ms | 84,928 LOC/s |
| `20k LOC` | 1000 | 529.1 ms | 187.1 ms | 888.6 ms | 289.6 ms | 507.2 ms | **254.7 ms** | 1075.3 ms | 86,415 LOC/s |

### Release Compile Time (3-Sweep Median, Lower Is Faster)

Flags: `gcc -O3`, `clang -O3`, `v -nocache -prod`, `go build`, `rustc -C opt-level=3`, `hlc -O3`, `hlc --backend c -O3`

| Scale | Units | C (`gcc`) | C (`clang`) | V (`v`) | Go (`go`) | Rust (`rustc`) | **H (`hlc`)** | H (`--backend c`) | H Throughput |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `200 LOC` | 10 | 62.5 ms | 63.0 ms | 965.7 ms | 136.9 ms | 90.5 ms | **47.6 ms** | 79.6 ms | 4,851 LOC/s |
| `1k LOC` | 50 | 175.1 ms | 131.7 ms | 1109.2 ms | 147.6 ms | 188.1 ms | **127.1 ms** | 198.6 ms | 8,742 LOC/s |
| `2.5k LOC` | 125 | 402.0 ms | 284.7 ms | 1421.2 ms | 176.3 ms | 414.4 ms | **259.3 ms** | 432.6 ms | 10,648 LOC/s |
| `5k LOC` | 250 | 907.6 ms | 588.9 ms | 1991.4 ms | 221.8 ms | 876.5 ms | **553.0 ms** | 956.8 ms | 9,966 LOC/s |
| `10k LOC` | 500 | 1833.7 ms | 1406.0 ms | 3115.1 ms | 342.7 ms | 2366.5 ms | **1356.3 ms** | 1927.2 ms | 8,118 LOC/s |
| `20k LOC` | 1000 | 3911.4 ms | 4098.6 ms | 5726.6 ms | 302.3 ms | 8070.3 ms | **4088.1 ms** | 4105.1 ms | 5,384 LOC/s |

```bash
python3 scripts/bench_compile.py --langs c,clang,v,go,rs,h,h_c --mode both --suite scale --scales 10,50,125,250,500,1000 --warmup 1 --runs 1
```

For the smaller in-repository smoke benchmarks (`benchmarks/sieve.hln`, `benchmarks/nbody.hln`, `benchmarks/json_bench.hln`), see [`benchmarks/run.sh`](benchmarks/run.sh) and [`wiki/Benchmarks.md`](wiki/Benchmarks.md).
