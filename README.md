# H (`.hl`)

<img src="logo.png" alt="H" width="128">

**The H Programming language**

A compiled programming language that reads like Ruby, compiles to native machine code through LLVM, lets you mix garbage collection with manual memory control, and connects directly to C, C++, Objective-C, D, C#, and F#.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Why H?

- **Easy to read:** Clean `def ... end` blocks, `for ... in` loops, string interpolation (`"hello #{name}"`), and dot-chaining (`value.step_one.step_two`) without noisy boilerplate.
- **Safe about `nil`:** Values cannot be `nil` unless their type ends in `?` (like `User?`). The compiler makes sure you check or unwrap them with `??` or `?.`-style `&.`.
- **Fast native binaries:** H compiles straight to native code with LLVM optimizations — no virtual machine or interpreter at runtime.
- **Choose your memory style:** Use garbage-collected classes when convenience matters, or use stack-allocated structs, arenas, manual allocation, and `@[nogc]` functions when you want zero GC pauses.
- **Built to talk to other languages:** Call C libraries directly with `extern "C"`, generate C++ wrappers with `hl-bindgen-cpp`, or connect to D, Objective-C, C#, and F#.
- **Self-hosted:** The H compiler, runtime, formatter, and language server are written in H itself. A small Zig seed compiler is kept only to bootstrap H from scratch on a fresh machine.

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

H is currently developed and tested on **Linux x86_64**.

### Requirements

- **Zig 0.17.1** (only needed once to bootstrap the compiler from source)
- **LLVM 19–23** (`llvm-config` and shared `libLLVM`)
- **GCC** and **Boehm GC** (`libgc`)

### Build & Install

```bash
# Build the self-hosted H compiler, pure-H runtime, and tools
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

# Run the pure-H standard library and language test suite
zig build htest
```

## Benchmarks

Measured on Linux x86_64 with `benchmarks/run.sh` (`hlc -O3` vs `gcc -O3` and Ruby, verified against identical outputs):

| Benchmark | H (`-O3`) | C (`gcc -O3`) | Ruby |
| :--- | :---: | :---: | :---: |
| Prime Sieve (10M) | 13.75 ms | 11.21 ms | 585.97 ms |
| N-Body Simulation (2M steps, `@[nogc]`) | 75.37 ms | 76.00 ms | — |
| JSON Parse + Stringify (20k) | 40.29 ms | — | — |

See [wiki/Benchmarks.md](wiki/Benchmarks.md) for methodology, source code, and full notes.

## What's Included

- **Language features:** Generics, interfaces, tagged enums with exhaustive `match`, `Result[T, E]` with `?` error propagation, closures and `do |x| ... end` blocks, `for ... in` ranges and collections, operator overloading, default parameter values, and `defer`.
- **Standard library (`std/`):** Strings, math, paths, files, processes, generic `Map` and `Set`, `Result`, environment variables, CLI args, timers, JSON, TCP/UDP sockets, HTTP server/client (`std/http`), threads/channels, and a built-in test runner (`hlc test`).
- **Tools & editors:** Code formatter (`hlfmt`), editor language server (`hl-lsp`), C++ wrapper generator (`hl-bindgen-cpp`), project manifests (`h.toml` with local dependencies), plus VS Code and Neovim configs in [editors/](editors/).
- **Examples:** Ready-to-run programs in [examples/](examples/), including a JSON HTTP API ([examples/http_json_api.hl](examples/http_json_api.hl)) and C / C++ / D / Objective-C / .NET interop demos.

## Documentation

- **Wiki ([wiki/Home.md](wiki/Home.md)):** Full guides covering installation, language features, memory management, generics, the standard library, calling other languages, editor setup, compiler architecture, and benchmarks.
- **Language Specification ([SPEC.md](SPEC.md)):** Concise reference of H's grammar, type rules, memory model, and tooling.

## License

Copyright 2026 buntatoes. Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
