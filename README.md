# H (`.hln`)

[![CI](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml/badge.svg)](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml)

<img src="logo.png" alt="H" width="128">

**The H Programming Language** — [h-lang.dev](https://h-lang.dev)

The language is **H**. `h-lang` is the name of this repository.

A compiled systems and application language for Linux and Windows `x86_64` as well as ARM `AARCH64` The syntax is Ruby-inspired. It compiles ahead of time through  LLVM, *optionally* and checks `nil` before the program runs, and pairs an H-written garbage collector with compile-time `@[nogc]` verification and collector-free `--no-gc` builds. C is a direct call; C++, D, Objective-C, C#, and F# are reached through a C-shaped edge.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Scope & Platforms

H targets **Linux x86_64** and **Windows x86_64**. Bootstrapping from source on a new machine requires only a C11 compiler (GCC or Clang), LLVM 19 or newer, and the checked-in C snapshot in `bootstrap/` (no Zig and no Boehm `libgc`). Release-by-release changes and current subsystem limits are tracked in [CHANGELOG.md](CHANGELOG.md) and [GitHub Releases](https://github.com/buntatoes/h-lang/releases). Note that the `.hln` file extension is also used by Haxe's HashLink for bytecode, which is an unrelated format.

## Overview

- **Readable syntax:** Clean `def ... end` blocks, `for ... in` loops, string interpolation (`"hello #{name}"`), and UFCS dot-chaining (`value.step_one.step_two`) with uppercase-only type names so parsing stays unambiguous.
- **Compile-time `nil` safety:** Values cannot be `nil` unless their type ends in `?` (like `User?`). The compiler enforces checks, supports flow narrowing, and provides `??`, `&.`, exhaustive `match`, and `Result[T, E]` with `?`.
- **Ahead-of-time via LLVM:** Compiles `.hln` modules to native object files, executables, and shared or static libraries through LLVM-C (`-O0` through `-O3` via `LLVMRunPasses`) with no VM or interpreter at runtime.
- **Hybrid memory control:** Classes, dynamic arrays, and interpolated strings use `runtime/hl_gc.hln`, a conservative mark-and-sweep collector written in H. Value `struct` and `union` layouts, inline `StaticArray[T, N]`, slab arenas (`with_arena`), manual `Heap` allocation, `@[nogc]` per-function verification, and `--no-gc` collector-free builds remain available for low-level code.
- **C ABI and foreign interop:** Direct `extern "C"` calls, `@[export]` symbols, cross-ABI calling conventions, inline/external assembly, and runtime shared-library loading (`std/ffi`), alongside C-ABI bridges and binding generators for C++, D, Objective-C, C#, and F#.
- **Self-hosted toolchain:** The compiler (`hlc`), standard library (`std/`), package manager (`hlpkg`), formatter (`hlfmt`), language server (`hl-lsp`), and test runner (`hlc test`) are written in H and verified via a two-stage bit-for-bit fixed-point bootstrap.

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

### Requirements

- **GCC or Clang**, and **LLVM 19 or newer** (`llvm-config` and shared `libLLVM`). The bootstrap script probes `llvm-config-23` down through `llvm-config-19`. This tree is developed with LLVM 23.

### Build & Install

```bash
# Compile bootstrap/hlc_seed.c with C11, then build and fixed-point verify hlc and tools
make bootstrap

# Install hlc, hlpkg, hlfmt, hl-lsp, hl-bindgen-cpp, hl-bindgen-dotnet, hlcheck, and hlrun to ~/.local
./scripts/install.sh

# Run an H program or seed a new package
hlc run examples/hello.hln
hlpkg seed my_app
```

### Run Tests & Verification

```bash
make test
```

`make test` runs the self-hosted snapshot check, unit and runtime suites, example programs, negative specification gates, library/ABI/package-manager checks, and available foreign-interop suites. `make windows` cross-builds Windows x86_64 binaries via MinGW-w64 (executing them under Wine when installed), while GitHub Actions runs native MSVC `cl.exe`/`link.exe` verification on `windows-latest`.

## Microbenchmarks

`benchmarks/run.sh` compiles three small programs at `-O3` with `runtime/hl_gc.hln` and runs each binary once. The times below are one `CLOCK_MONOTONIC` sample. The script does not warm up, repeat, or take a median. Sieve and n-body check the same result as the C programs (664579 primes, energy `-0.169026286`). JSON allocates classes, arrays, and strings through `runtime/hl_gc.hln` and has no C or Ruby program.

| Benchmark | H (`-O3`) | C (`gcc -O3`) | Ruby (MRI) |
| :--- | :---: | :---: | :---: |
| Prime Sieve (10M, `@[nogc]`, raw `Ptr[U8]`) | 14.74 ms | 11.63 ms | 605.91 ms |
| N-Body (2M steps, `@[nogc]`, value structs) | 76.53 ms | 74.66 ms | — |
| JSON parse + stringify (20k, `runtime/hl_gc.hln`) | 194.85 ms | — | — |

See [wiki/Benchmarks.md](wiki/Benchmarks.md) for what each program measures and its limits.

## Documentation

- **Changelog & Releases ([CHANGELOG.md](CHANGELOG.md) / [GitHub Releases](https://github.com/buntatoes/h-lang/releases)):** Version-by-version additions, fixes, toolchain archives, and current subsystem limits.
- **Language Specification ([SPEC.md](SPEC.md)):** Core grammar, type rules, memory model, and ABI blueprint. A language change starts as a conversation, not a pull request.
- **Wiki ([wiki/Home.md](wiki/Home.md)) & Examples ([examples/](examples/)):** Guides and working sample programs across systems, networking, and foreign interop.
- **Contributing ([CONTRIBUTING.md](CONTRIBUTING.md)),** **security reports ([SECURITY.md](SECURITY.md)),** and **conduct ([CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)).** Be nice and respectful.

## License

Copyright 2026 buntatoes. Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
