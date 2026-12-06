# H Programming Language Wiki

Technical documentation for **H** (`.hl`), an early-stage ahead-of-time language on **Linux x86_64** and **Windows x86_64**. It uses Ruby-inspired syntax, static types, nil checks, generics, its own mark-and-sweep collector for classes and arrays, unboxed structs and arenas, and `@[nogc]` as a per-function check. It calls C directly. C++, D, GNUstep Objective-C, C#, and F# are reached through a C-shaped edge. The compiler is written in H. A new machine builds it from `bootstrap/hlc_seed.c` with GCC or Clang and LLVM. Zig is not required.

## Documentation Map

| Page | Topics Covered |
| :--- | :--- |
| [Getting Started](Getting-Started.md) | GCC or Clang, LLVM, `make bootstrap`, the byte-for-byte self-host check, `install.sh`, `make test`, and `h.toml` |
| [Language Guide](Language-Guide.md) | Syntax, casing rules, built-in types, `for .. in` loops & ranges, operator overloading, default parameters, nil safety & `Bool?`, flow narrowing, UFCS chaining, `&fn`, closures, `do` blocks, payload `enum`s, `match`, `defer`, and modules |
| [Memory Model](Memory-Model.md) | GC `class`es vs value `struct`s, `mut def`, LLVM type layouts, `String` `.rodata` coercion, `Embed.bytes`/`Embed.str`, `with_arena`, `Heap.alloc`/`alloc_slice`/`free`/`free_slice`, `@[nogc]` verification, `Ptr[T]` auto-deref, and NPO optionals |
| [Generics and Interfaces](Generics-and-Interfaces.md) | Monomorphized generic types and functions, type argument inference, `interface` declarations, `< Interface` conformance, `[T: Bound]` constraints, and `Result[T, E]` with `?` propagation |
| [Standard Library](Standard-Library.md) | Module-by-module API reference for all 20 `std/` modules: `math`, `str`, `path`, `fs`, `io`, `binary`, `hex`, `utf16`, `rand`, `process`, `map`, `result`, `test`, `env`, `time`, `args`, `json`, `net`, `http`, and `thread` |
| [Foreign Interop](Foreign-Interop.md) | `extern "C"`, `hl-bindgen-cpp` (Itanium & MSVC ABI) for a C++ header, `hl-bindgen-dotnet` from a JSON file, plus the D and Objective-C bridges |
| [Tooling and LSP](Tooling-and-LSP.md) | `hlc` CLI flags (`--target`, `--linker`, `--emit-c`), basic `-g` DWARF debugging, `hlc test`, `hlfmt`, zero-`libLLVM` `hl-lsp`, `hl-bindgen-cpp`, `hl-bindgen-dotnet`, `hlcheck`, `hlrun`, standalone install, editor setup (VS Code & Neovim), and the Makefile |
| [Compiler Architecture](Compiler-Architecture.md) | The C snapshot versus the H compiler, `typecheck.hl` and `codegen.hl`, the H collector, and the byte-for-byte self-host check |
| [Benchmarks](Benchmarks.md) | Three small programs, one timed run each: sieve, n-body, and a JSON self-timing |

## Key Design Characteristics

- **Unambiguous Grammar:** Uppercase identifiers (`[A-Z]`) are reserved strictly for types, while functions, methods, variables, constants, parameters, and fields start with `[a-z_]`. This allows `[...]` to disambiguate generic type arguments, element indexing, and array literals with single-token lookahead.
- **Compile-Time Nil Safety:** All types are non-nullable by default (`T?` opts in to `nil`). Boolean operators and branch conditions reject `Bool?`, flow narrowing refines `T?` to `T` automatically, and pointer-backed optionals use Null-Pointer Optimization (NPO).
- **Hybrid Memory Control:** Collected `class` objects and `Array[T]` values coexist with unboxed `struct` values, inline `StaticArray[T, N]`, scoped bump arenas (`with_arena`), manual `Heap` allocation, and `@[nogc]` checks. The collector is `runtime/hl_gc.hl`. A `@[nogc]` function does not remove that collector from the program.
- **Compiler:** `compiler/*.hl`, `std/*.hl`, `tools/*.hl`, and `runtime/hl_gc.hl` are H. `compiler/typecheck.hl` does not link LLVM and is what `hlc` and `hl-lsp` run first. `compiler/codegen.hl` emits LLVM for a program the typechecker has accepted. The first `hlc` on a new machine comes from `bootstrap/hlc_seed.c`.

## Additional Repository References

- Language specification: `SPEC.md`
- Example programs: `examples/`
- Benchmarks: `benchmarks/`
- Editor integrations: `editors/`
- Test suite written in H: `tests/`
