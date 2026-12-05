# H Programming Language Wiki

Technical documentation for **H** (`.hl`), an early-stage ahead-of-time language on **Linux x86_64**. It uses Ruby-inspired syntax, static types, nil checks, generics, Boehm GC for classes and arrays, unboxed structs and arenas, and `@[nogc]` as a per-function check. It calls C directly and has small bridges for C++, D, GNUstep Objective-C, C#, and F#. The compiler is written in H. A Zig compiler is required for the first build.

## Documentation Map

| Page | Topics Covered |
| :--- | :--- |
| [Getting Started](Getting-Started.md) | Zig 0.17.1, LLVM, GCC, Boehm GC, the first build, the byte-for-byte self-host check, `install.sh`, `hlc test`, and `h.toml` |
| [Language Guide](Language-Guide.md) | Syntax, casing rules, built-in types, `for .. in` loops & ranges, operator overloading, default parameters, nil safety & `Bool?`, flow narrowing, UFCS chaining, `&fn`, closures, `do` blocks, payload `enum`s, `match`, `defer`, and modules |
| [Memory Model](Memory-Model.md) | GC `class`es vs value `struct`s, `mut def`, LLVM type layouts, `String` `.rodata` coercion, `with_arena`, `Heap.alloc`/`free`, `@[nogc]` verification, `Ptr[T]` auto-deref, and NPO optionals |
| [Generics and Interfaces](Generics-and-Interfaces.md) | Monomorphized generic types and functions, type argument inference, `interface` declarations, `< Interface` conformance, `[T: Bound]` constraints, and `Result[T, E]` with `?` propagation |
| [Standard Library](Standard-Library.md) | Module-by-module API reference for `std/`: `math`, `str`, `path`, `fs`, `process`, `map`, `result`, `test`, `env`, `time`, `args`, `json`, `net`, `http`, and `thread` |
| [Foreign Interop](Foreign-Interop.md) | `extern "C"` ABI (C, Zig, Rust, V, D `-betterC`), `hl-bindgen-cpp` C++ shim helper, `std/interop/druntime`, `std/interop/objc` (GNUstep/GCC `libobjc`), and `std/interop/dotnet` (C# & F# via CoreCLR) |
| [Tooling and LSP](Tooling-and-LSP.md) | `hlc` CLI flags, basic `-g` DWARF debugging, `hlc test`, `hlfmt`, zero-`libLLVM` `hl-lsp`, `hl-bindgen-cpp`, standalone install, editor setup (VS Code & Neovim), and `build.zig` targets |
| [Compiler Architecture](Compiler-Architecture.md) | Zig bootstrap versus the H compiler, `typecheck.hl` and `codegen.hl`, the runtime's calls into Boehm and libc, and the byte-for-byte self-host check |
| [Benchmarks](Benchmarks.md) | Three small programs, one timed run each: sieve, n-body, and a JSON self-timing |

## Key Design Characteristics

- **Unambiguous Grammar:** Uppercase identifiers (`[A-Z]`) are reserved strictly for types, while functions, methods, variables, constants, parameters, and fields start with `[a-z_]`. This allows `[...]` to disambiguate generic type arguments, element indexing, and array literals with single-token lookahead.
- **Compile-Time Nil Safety:** All types are non-nullable by default (`T?` opts in to `nil`). Boolean operators and branch conditions reject `Bool?`, flow narrowing refines `T?` to `T` automatically, and pointer-backed optionals use Null-Pointer Optimization (NPO).
- **Hybrid Memory Control:** Garbage-collected `class` objects and `Array[T]` collections coexist with unboxed `struct` values, inline `StaticArray[T, N]`, scoped bump arenas (`with_arena`), manual `Heap` allocation, and statically verified `@[nogc]` functions. (Compiled binaries currently still link `libgc` and call `GC_init()` at startup.)
- **Compiler:** `compiler/*.hl`, `std/*.hl`, and `tools/*.hl` are H. `runtime/hl_runtime.hl` is H that calls Boehm and libc. `compiler/typecheck.hl` does not link LLVM and is what `hlc` and `hl-lsp` run first. `compiler/codegen.hl` still has its own type resolution.

## Additional Repository References

- Language specification: `SPEC.md`
- Example programs: `examples/`
- Benchmarks: `benchmarks/`
- Editor integrations: `editors/`
- Test suite written in H: `tests/`
