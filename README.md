# H (`.hl`)

[![CI](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml/badge.svg)](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml)

<img src="logo.png" alt="H" width="128">

**The H Programming Language** — [h-lang.dev](https://h-lang.dev)

The language is **H**. `h-lang` is the name of this repository.

An early-stage, compiled programming language on Linux x86_64 that pairs Ruby-inspired syntax with LLVM ahead-of-time code generation, Boehm GC alongside `@[nogc]` arenas and value structs, compile-time `nil` safety, direct C ABI interop, and helper bridges for C++, D, Objective-C, C#, and F#.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Current limits

H is developed and tested on **Linux x86_64** only. Zig is required once, to build `hlc` on a machine that does not have it yet. After that build, the H compiler can rebuild itself. There is no package manager. `std/net` speaks IPv4 numeric addresses only: no DNS and no TLS. The `.hl` extension is also used by Haxe's HashLink for bytecode, which is a different format.

## Overview

- **Readable syntax:** Clean `def ... end` blocks, `for ... in` loops, string interpolation (`"hello #{name}"`), and UFCS dot-chaining (`value.step_one.step_two`) with uppercase-only type names so parsing stays unambiguous.
- **Compile-time `nil` safety:** Values cannot be `nil` unless their type ends in `?` (like `User?`). The compiler enforces checks, supports flow narrowing, and provides `??`, `&.`, `match`, and `Result[T, E]` with `?`.
- **Ahead-of-time via LLVM:** Compiles `.hl` modules to native x86_64 object files through LLVM-C (`-O0` through `-O3` via `LLVMRunPasses`) and links with `gcc` — no VM or interpreter at runtime. Default collections are bounds-checked and GC-managed; `@[nogc]` functions can avoid GC allocations on hot paths.
- **Hybrid memory control:** Uses Boehm GC (`libgc`, initialized at startup) for `class` instances, `Array[T]`, and dynamic strings, while offering stack `struct` values, inline `StaticArray[T, N]`, scoped `with_arena` buffers, manual `Heap.alloc`/`Heap.free`, and compiler-verified `@[nogc]` functions.
- **C ABI & foreign bridges:** Calls C directly via `extern "C"`, includes a lightweight line-oriented C++ shim generator (`hl-bindgen-cpp`) for straightforward headers, and provides thin `std/interop/` bridges for GC-enabled D (`druntime`), GNUstep/GCC Objective-C (`libobjc`), and .NET CoreCLR (`hostfxr` for C# and F#).
- **Self-hosted toolchain:** The compiler, standard library, formatter, and language server are written in H. The runtime is H that calls Boehm GC and libc. Zig is only required for the first build: `src/` is still a full compiler for the older language, and it does not implement generics or interfaces. `zig build fixed-point` checks that a second compile of `hlc` matches the first byte for byte.

## Quick Taste

```ruby
struct Vec2
  x: F64
  y: F64

  @[nogc]
  def +(other: Vec2) -> Vec2
    Vec2.new(@x + other.x, @y + other.y)
  end

  @[nogc]
  def length_sq() -> F64
    @x * @x + @y * @y
  end
end

def main() -> I32
  pos = Vec2.new(3.0, 4.0) + Vec2.new(1.0, -1.0)
  total = 0
  for i in 1..=5
    total += i
  end
  puts("pos=(#{pos.x}, #{pos.y}) len2=#{pos.length_sq} sum=#{total}")
  0
end
```

## Getting Started

H is currently developed and tested only on **Linux x86_64**.

### Requirements

- **Zig 0.17.1** (only needed once, to compile `compiler/main.hl` on a machine that has no `hlc`)
- **LLVM 19 or newer** (`llvm-config` and shared `libLLVM`). `build.zig` probes `llvm-config-23` down through `llvm-config-19`. This tree is developed with LLVM 23.
- **GCC** and **Boehm GC** (`libgc`)

### Build & Install

```bash
# Build the self-hosted H compiler, the H runtime object, and tools
zig build self-host
zig build tools

# Install hlc, hlfmt, hl-lsp, hl-bindgen-cpp, and std/ to ~/.local
./scripts/install.sh

# Run your first H program from any directory
hlc run examples/hello.hl

# Once hlc is installed, rebuild H, its runtime, and tools without Zig
./scripts/build-self.sh
```

### Run Tests & Verification

```bash
# Run bootstrap, self-hosting, and interop tests
zig build test

# Verify the self-hosted compiler reproduces itself bit-for-bit
zig build fixed-point

# Run the H standard library and language test suite
zig build htest
```

## Microbenchmarks

`benchmarks/run.sh` compiles three small programs at `-O3` and runs each binary once. The times below are that single `CLOCK_MONOTONIC` sample. The script does not warm up, repeat, or take a median. Sieve and n-body check the same result as the C programs (664579 primes, energy `-0.169026286`). JSON has no C or Ruby program.

| Benchmark | H (`-O3`) | C (`gcc -O3`) | Ruby (MRI) |
| :--- | :---: | :---: | :---: |
| Prime Sieve (10M, `@[nogc]`, raw pointer) | 13.75 ms | 11.21 ms | 585.97 ms |
| N-Body (2M steps, `@[nogc]`, value structs) | 75.37 ms | 76.00 ms | — |
| JSON parse + stringify (20k, Boehm GC) | 40.29 ms | — | — |

See [wiki/Benchmarks.md](wiki/Benchmarks.md) for what each program does and what these numbers do not show.

## What's Included

- **Language features:** Monomorphized generics, static `interface` bounds, tagged enums with exhaustive `match`, `Result[T, E]` with `?` error propagation, closures and `do |x| ... end` blocks, `for ... in` ranges and collections, operator overloading, default parameter values, and `defer`.
- **Standard library (`std/`):** Small library written in H: ASCII strings, math, POSIX paths, whole-file I/O, processes, an FNV-1a string map plus a small linear-scan generic `Map`/`Set`, `Result`, env vars, CLI args, timers, JSON, IPv4 numeric-address TCP/UDP (no DNS, no TLS), a single-threaded HTTP/1.1 subset (`std/http`), pthreads and channels, and `std/test`.
- **Tools & editors:** Formatter (`hlfmt`), zero-`libLLVM` language server (`hl-lsp` with multi-file type diagnostics and single-file hover/definition/symbols/completions), lightweight C++ shim generator (`hl-bindgen-cpp`), basic `-g` DWARF debug info, `h.toml` local path dependencies, plus VS Code and Neovim configs in [editors/](editors/).
- **Examples:** Working programs in [examples/](examples/), including a loopback HTTP JSON example ([examples/http_json_api.hl](examples/http_json_api.hl)) and C / C++ / D / GNUstep Objective-C / .NET CoreCLR interop demos.

## Documentation

- **Wiki ([wiki/Home.md](wiki/Home.md)):** Guides covering installation, language features, memory management, generics, the standard library, foreign interop, editor setup, compiler architecture, and benchmarks.
- **Language Specification ([SPEC.md](SPEC.md)):** Reference of H's grammar, type rules, memory model, ABI notes, and tooling. The spec is the blueprint. A language change starts as a conversation, not a pull request.
- **Contributing ([CONTRIBUTING.md](CONTRIBUTING.md))** and **security reports ([SECURITY.md](SECURITY.md)).**

## License

Copyright 2026 buntatoes. Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
