# H-lang (`.hl`)

A fast, compiled programming language with Ruby-style syntax, C/C++ native speed, both garbage collection and manual memory control, and direct interop with C, C++, Objective-C, D, V, C#, and F#.

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed H-lang and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in building this project.

## Goals

- **Easy to read:** Clean Ruby-style blocks (`def ... end`, `do |x| ... end`) and dot-chaining with compile-time nil safety.
- **Native speed:** Statically typed with type inference and compiled straight to machine code via LLVM.
- **Flexible memory:** Garbage-collected classes by default, plus unboxed structs, arenas, manual allocation, and `@[nogc]` functions when zero pauses matter.
- **Built to connect:** Native `extern "C"` ABI in Stage 0 (C, Zig, D `-betterC`, V, Rust), expanding to C++, Objective-C, C#, and F#.
- **Self-hosted path:** Stage 0 (`hlc`) is bootstrapped in Zig using LLVM-C so H-lang can compile itself in `.hl` next.

## Example (Walking Skeleton)

```ruby
extern "C" def printf(fmt: Ptr[U8], ...) -> I32

@[nogc]
def main() -> I32
  printf("Hello from H-lang! 6 * 7 = %d\n", 6 * 7)
  0
end
```

## Building & Testing (Stage 0 Walking Skeleton)

Requires **Zig 0.17.1+**, **LLVM 23**, **GCC**, and **Boehm GC (`libgc`)**:

```bash
zig build test
zig build
./zig-out/bin/hlc examples/hello.hl -o hello && ./hello
```
