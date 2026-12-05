# H (`.hl`)

<img src="logo.png" alt="H" width="128">

**The H Programming language**

A fast, compiled programming language with Ruby-style syntax, C/C++ native (ish) speed, both garbage collection and manual memory control, and direct interop with C, C++, Objective-C, D, V, C#, and F#.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Goals

- **Easy to read:** Clean Ruby-style blocks (`def ... end`, `do |x| ... end`) and dot-chaining with compile-time nil safety.
- **Native speed:** Statically typed with type inference and compiled straight to machine code via LLVM.
- **Flexible memory:** Garbage-collected classes by default, plus unboxed structs, arenas, manual allocation, and `@[nogc]` functions when zero pauses matter.
- **Built to connect:** Native `extern "C"` ABI (C, Zig, D `-betterC`, V, Rust), expanding to C++, Objective-C, C#, and F#.
- **Self-hosting:** `hlc` is bootstrapped in Zig using LLVM-C so H can compile itself in `.hl`.

See [SPEC.md](SPEC.md) for the full language specification.

## Example

```ruby
extern "C" def printf(fmt: Ptr[U8], ...) -> I32

@[nogc]
def main() -> I32
  printf("Hello from H! 6 * 7 = %d\n", 6 * 7)
  0
end
```

## Building & Testing

Requires **Zig 0.17.1+**, **LLVM 23**, **GCC**, and **Boehm GC (`libgc`)**:

```bash
# Build bootstrap seed and run full compiler + interop test suite
zig build test

# Build the self-hosted H compiler + pure-H runtime (hlc-pure, libhl_runtime_h.o)
zig build self-host

# Build pure-H developer tools (hl-bindgen-cpp, hlfmt, hl-lsp)
zig build tools

# Run the native pure-H test suite
zig build htest

# Compile and run an H program (with optional -g for DWARF debug info)
./zig-out/bin/hlc-pure run examples/hello.hl
./zig-out/bin/hlc-pure -g examples/chaining_fn.hl -o chaining_fn
```

## Standard Library & Tools

- **Standard Library (`std/`):** `math`, `str`, `path`, `fs`, `process`, `map` (`Map[K, V]`, `StrKeyMap[V]`, `Set[T]`), `result` (`Result[T, E]`), `test`, `env`, `time`, `args`, `json`, `net` (TCP/UDP), `thread` (GC-aware threads, `Mutex`, `CondVar`, `Channel[T]`), plus interop bridges under `std/interop/` (`druntime`, `objc`, `dotnet`).
- **Tools (`tools/`):** `hlfmt` (canonical formatter), `hl-lsp` (LSP language server over stdio), and `hl-bindgen-cpp` (C++ header shim & wrapper generator).
- **Project Manifests:** `hlc-pure build` / `hlc-pure run` automatically read `h.toml` when invoked in a project directory.

## License

Copyright 2026 buntatoes. Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
