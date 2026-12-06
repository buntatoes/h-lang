# H (`.hl`)

[![CI](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml/badge.svg)](https://github.com/buntatoes/h-lang/actions/workflows/ci.yml)

<img src="logo.png" alt="H" width="128">

**The H Programming Language** — [h-lang.dev](https://h-lang.dev)

The language is **H**. `h-lang` is the name of this repository.

An early-stage compiled language for Linux and Windows x86_64. The syntax is Ruby-inspired. It compiles ahead of time through LLVM, checks `nil` before the program runs, and collects classes and strings with its own collector. A function marked `@[nogc]` is rejected if it allocates. C is a direct call. C++, D, Objective-C, C#, and F# are reached through a C-shaped edge.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Current limits

H is developed on **Linux x86_64**. GitHub also builds and runs it on **Windows x86_64**. A new machine needs GCC or Clang, LLVM 19 or newer, and the checked-in C snapshot in `bootstrap/`. Zig is not required. There is no package manager. `std/net` speaks IPv4 numeric addresses only: no DNS and no TLS. The `.hl` extension is also used by Haxe's HashLink for bytecode, which is a different format.

## Overview

- **Readable syntax:** Clean `def ... end` blocks, `for ... in` loops, string interpolation (`"hello #{name}"`), and UFCS dot-chaining (`value.step_one.step_two`) with uppercase-only type names so parsing stays unambiguous.
- **Compile-time `nil` safety:** Values cannot be `nil` unless their type ends in `?` (like `User?`). The compiler enforces checks, supports flow narrowing, and provides `??`, `&.`, `match`, and `Result[T, E]` with `?`.
- **Ahead-of-time via LLVM:** Compiles `.hl` modules to native x86_64 object files through LLVM-C (`-O0` through `-O3` via `LLVMRunPasses`) and links with `gcc` — no VM or interpreter at runtime. Default collections are bounds-checked and GC-managed; `@[nogc]` functions can avoid GC allocations on hot paths.
- **Hybrid memory control:** Classes, arrays, and strings are collected by `runtime/hl_gc.hl`, a conservative mark-and-sweep collector written in H. Structs, C-ABI `union`s, `@[packed]`/`@[align(N)]` layouts, inline `StaticArray[T, N]`, `with_arena`, `Heap.alloc`/`Heap.alloc_slice`/`Heap.free`/`Heap.free_slice`, and compile-time `Embed.bytes`/`Embed.str` (read-only `.rodata` assets) stay available. `@[nogc]` rejects GC allocation inside a single function (while the collector stays linked in normal builds); passing `--no-gc` (or `nogc = true` in `h.toml`) omits `runtime/hl_gc.hl` across the whole executable, `.so`/`.dll`, or `.a`/`.lib` and rejects `class`, `Array[T]`, and GC `String` construction.
- **Systems & native libraries:** `hlc` builds executables, `--shared` libraries (`.so`/`.dll`, with `--def <file.def>` for Windows PE ordinals), and `--static-lib` archives (`.a`/`.lib`), and accepts external `.s`/`.S` assembly inputs alongside LLVM inline assembly (`asm`, `asm_intel`, `asm_pure`), `global_asm`, `@[callconv("win64" | "sysv64" | "winapi" | "c" | "naked")]`, hardware atomics, `volatile_load`/`volatile_store`, and `@[thread_local]` globals (all lowered through LLVM; `--emit-c` covers only the compiler bootstrap subset).
- **C ABI and foreign bridges:** `extern "C"` (functions and globals), `@[export]`/`@[export("sym")]`, constant COM-style vtables, and runtime `std/ffi` (`dlopen`/`LoadLibraryA`) use direct native calls and raw function pointers. `hl-bindgen-cpp` writes a C wrapper from a C++ header; it is tested on `examples/cpp_real_header/ledger.hpp`, and a C++ exception stops at the wrapper. `hl-bindgen-dotnet` reads a JSON file and writes the C# exports, the F# union mapping, and the H declarations through `hostfxr`. `std/interop/druntime` starts the D runtime and pins pointers. `std/interop/objc` sends messages through GNUstep `libobjc` on Linux.
- **Self-hosted toolchain:** The compiler, standard library, formatter, and language server are written in H. `make bootstrap` compiles `bootstrap/hlc_seed.c` with GCC or Clang, then that program builds `hlc`. `make bootstrap` also checks that a second compile matches the first byte for byte, and that `hlc --emit-c` regenerates the same C file.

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

Day-to-day development is on **Linux x86_64**. The GitHub workflow also runs the Windows job on `windows-latest`.

### Requirements

- **GCC or Clang**, and **LLVM 19 or newer** (`llvm-config` and shared `libLLVM`). The bootstrap script probes `llvm-config-23` down through `llvm-config-19`. This tree is developed with LLVM 23.
- No Zig. No Boehm GC.

### Build & Install

```bash
# gcc compiles bootstrap/hlc_seed.c, then that compiler builds hlc and the tools
make bootstrap

# Install hlc, hlfmt, hl-lsp, hl-bindgen-cpp, hl-bindgen-dotnet, hlcheck, and hlrun to ~/.local
./scripts/install.sh

# Run your first H program from any directory
hlc run examples/hello.hl

# Rebuild the compiler from an installed hlc
./scripts/build-self.sh
```

### Run Tests & Verification

```bash
make test
```

`make test` runs the H test suites, the example programs, the negative spec checks, `--no-gc` shared/static library and inline/external assembly checks, and the C++, D, Objective-C, and .NET examples when those compilers are installed. `make windows` cross-builds Windows executables and a `--no-gc` `.dll` with MinGW and runs a local smoke check under Wine when installed; real Windows verification runs in the `windows-x86_64` GitHub Actions job with Microsoft `cl.exe`/`link.exe` and Windows .NET.

## Microbenchmarks

`benchmarks/run.sh` compiles three small programs at `-O3` with `runtime/hl_gc.hl` and runs each binary once. The times below are one `CLOCK_MONOTONIC` sample. The script does not warm up, repeat, or take a median. Sieve and n-body check the same result as the C programs (664579 primes, energy `-0.169026286`). JSON allocates classes, arrays, and strings through `runtime/hl_gc.hl` and has no C or Ruby program.

| Benchmark | H (`-O3`) | C (`gcc -O3`) | Ruby (MRI) |
| :--- | :---: | :---: | :---: |
| Prime Sieve (10M, `@[nogc]`, raw `Ptr[U8]`) | 14.74 ms | 11.63 ms | 605.91 ms |
| N-Body (2M steps, `@[nogc]`, value structs) | 76.53 ms | 74.66 ms | — |
| JSON parse + stringify (20k, `runtime/hl_gc.hl`) | 194.85 ms | — | — |

See [wiki/Benchmarks.md](wiki/Benchmarks.md) for what each program measures and its limits.

## What's Included

- **Language features:** Monomorphized generics, static `interface` bounds, tagged enums with exhaustive `match`, `Result[T, E]` with `?` error propagation, closures and `do |x| ... end` blocks, `for ... in` ranges and collections, operator overloading, default parameter values, full unsigned `U64` literals, `Embed.bytes`/`Embed.str` compile-time assets, `defer`, C-ABI `union`s, `@[packed]` and `@[align(N)]` byte-aligned layouts (no C bitfields), `sizeof`/`alignof`/`offsetof`/`static_assert`, `bitcast`, `field_parent_ptr`, `&expr` address-of, `@[export]`, cross-ABI `@[callconv]`, LLVM inline/module assembly (`asm`, `asm_intel`, `asm_pure`, `global_asm`, `naked`), hardware atomics, `volatile_load`/`volatile_store`, and `@[thread_local]`.
- **Standard library (`std/`):** 30 modules written in H (plus 3 interop bridges in `std/interop/`): ASCII strings (`std/str`), math (`std/math`), slash/backslash paths (`std/path`), 64-bit chunked/random-access `File` handles and filesystem operations (`std/fs`), buffered I/O and byte buffers (`std/io`), `@[nogc]` little/big-endian binary decoding (`std/binary`), hex (`std/hex`), UTF-16LE/BE with surrogate pairs (`std/utf16`), OS CSPRNG (`std/rand`), CRC-32/Adler-32/SHA-1/SHA-256 (`std/hash/{crc32,adler32,sha1,sha256}`), DEFLATE/gzip/bzip2 decompression/ZIP archives (`std/compress/{flate,gzip,bzip2,zip}`), runtime shared-library loading (`std/ffi`), `@[nogc]` atomics and `SpinLock` (`std/sync`), direct `argv` and piped streaming subprocesses plus interrupt signal watching (`std/process`), FNV-1a string maps plus small linear-scan generic `Map`/`Set` (`std/map`), `Result` (`std/result`), env vars and OS/arch detection (`std/env`), CLI args (`std/args`), monotonic/UTC calendar time (`std/time`), JSON (`std/json`), IPv4 literal-address TCP/UDP with binary byte I/O (no DNS, no IPv6, no TLS: `std/net`), HTTP/1.1 subset with custom headers, query decoding, binary responses, and multi-threaded `accept_conn()` / SSE streaming (no chunked transfer encoding, no TLS: `std/http`), OS threads and `Channel[T]` (`std/thread`), and unit testing (`std/test`).
- **Tools & editors:** Compiler (`hlc` with `--shared`, `--static-lib`, `--no-gc`, `--def`, `.s`/`.S` inputs, and `--version`), formatter (`hlfmt`), zero-`libLLVM` language server (`hl-lsp` with multi-file type diagnostics and single-file hover/definition/symbols/completions), C++ header wrapper (`hl-bindgen-cpp` with Itanium/MSVC ABI & DLL modes), JSON C# and F# generator (`hl-bindgen-dotnet`), standalone apps (`hlcheck`, `hlrun`), basic `-g` DWARF debug info, `h.toml` local path dependencies, plus VS Code and Neovim configs in [editors/](editors/).
- **Examples:** Working programs in [examples/](examples/), including a loopback HTTP JSON example ([examples/http_json_api.hl](examples/http_json_api.hl)) and C / C++ (`counter.hpp` & `ledger.hpp`) / D / GNUstep Objective-C / .NET CoreCLR (hand-written & JSON-generated) interop demos.

## Documentation

- **Wiki ([wiki/Home.md](wiki/Home.md)):** Guides covering installation, language features, memory management, generics, the standard library, foreign interop, editor setup, compiler architecture, and benchmarks.
- **Language Specification ([SPEC.md](SPEC.md)):** Reference of H's grammar, type rules, memory model, ABI notes, and tooling. The spec is the blueprint. A language change starts as a conversation, not a pull request.
- **Contributing ([CONTRIBUTING.md](CONTRIBUTING.md)),** **security reports ([SECURITY.md](SECURITY.md)),** and **conduct ([CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)).** Be nice and respectful.

## License

Copyright 2026 buntatoes. Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
