# H Programming Language Wiki

Technical documentation for **H** (`.hln`), an early-stage ahead-of-time language on **Linux x86_64** and **Windows x86_64**. It uses Ruby-inspired syntax, static types, nil checks, generics, its own mark-and-sweep collector for classes and arrays, unboxed structs/unions and arenas, `@[nogc]` per-function checks, and `--no-gc` whole-program or library builds (`--shared`, `--static-lib`). It calls C directly, supports `@[export]`, cross-ABI `@[callconv]`, constant COM vtables, inline/module LLVM assembly, atomics, and `std/ffi`, and ships native C++ and V interop tools (`hl-bindgen-cpp`, `hl-bindgen-v`, and `std/interop/v`). The compiler is written in H and supports LLVM and C backends. A new machine builds it from `bootstrap/hlc_seed.c` with GCC or Clang (and optionally LLVM 19+).

## Documentation Map

| Page | Topics Covered |
| :--- | :--- |
| [Getting Started](Getting-Started.md) | GCC or Clang, LLVM, `make bootstrap`, the byte-for-byte self-host check, `install.sh`, `make test`, and `h.toml` |
| [Language Guide](Language-Guide.md) | Syntax, casing rules, built-in types, `for .. in` loops & ranges, operator overloading, default parameters, nil safety & `Bool?`, flow narrowing, UFCS chaining, `&fn` & `&expr`, closures, `do` blocks, payload `enum`s, `match`, `defer`, modules, `union`s, `@[packed]`/`@[align]`, `sizeof`/`offsetof`/`static_assert`, inline/module `asm`, and atomics/`@[thread_local]` |
| [Memory Model](Memory-Model.md) | GC `class`es vs value `struct`s & `union`s, `@[packed]`/`@[align(N)]`, `mut def`, LLVM type layouts, `String` `.rodata` coercion, `Embed.bytes`/`Embed.str`, `with_arena`, `Heap.alloc`, `@[nogc]` vs whole-binary `--no-gc`, `Ptr[T]` intrinsics (`bitcast`, `field_parent_ptr`, volatile/atomics), and NPO optionals |
| [Generics and Interfaces](Generics-and-Interfaces.md) | Monomorphized generic types and functions, type argument inference, `interface` declarations, `< Interface` conformance, `[T: Bound]` constraints, and `Result[T, E]` with `?` propagation |
| [Standard Library](Standard-Library.md) | Module-by-module API reference for all 30 `std/` modules: `math`, `str`, `path`, `fs`, `io`, `binary`, `hex`, `utf16`, `rand`, `hash/*`, `compress/*`, `ffi`, `sync`, `process`, `map`, `result`, `test`, `env`, `time`, `args`, `json`, `net`, `http`, and `thread` |
| [Foreign Interop](Foreign-Interop.md) | `extern "C"` functions & globals, `@[export]`, cross-ABI `@[callconv]`, constant COM vtables, `std/ffi` (`dlopen`/`LoadLibraryA`), `hl-bindgen-cpp` (Itanium & MSVC ABI), and bidirectional V interop (`std/interop/v`, `hl-bindgen-v`, `--emit-c-header`) |
| [Tooling and LSP](Tooling-and-LSP.md) | `hlc` CLI flags (`--shared`, `--static-lib`, `--no-gc`, `--def`, `.s`/`.S`, `--target`, `--linker`, `--emit-c`, `--emit-c-header`, `--version`), basic `-g` DWARF debugging, `hlc test`, `hlfmt`, zero-`libLLVM` `hl-lsp`, `hl-bindgen-cpp`, `hl-bindgen-v`, `hlcheck`, `hlrun`, standalone install, editor setup, and the Makefile |
| [Compiler Architecture](Compiler-Architecture.md) | The C snapshot versus the H compiler, `typecheck.hln` and `codegen.hln`, the H collector, and the byte-for-byte self-host check |
| [Benchmarks](Benchmarks.md) | Three small programs, one timed run each: sieve, n-body, and a JSON self-timing |

## Key Design Characteristics

- **Unambiguous Grammar:** Uppercase identifiers (`[A-Z]`) are reserved strictly for types, while functions, methods, variables, constants, parameters, and fields start with `[a-z_]`. This allows `[...]` to disambiguate generic type arguments, element indexing, and array literals with single-token lookahead.
- **Compile-Time Nil Safety:** All types are non-nullable by default (`T?` opts in to `nil`). Boolean operators and branch conditions reject `Bool?`, flow narrowing refines `T?` to `T` automatically, and pointer-backed optionals use Null-Pointer Optimization (NPO).
- **Hybrid Memory Control:** Collected `class` objects and `Array[T]` values coexist with unboxed `struct` and `union` values, inline `StaticArray[T, N]`, scoped bump arenas (`with_arena`), manual `Heap` allocation, and `@[nogc]` checks. The collector is `runtime/hl_gc.hln`: `@[nogc]` checks a single function while leaving the collector in normal builds, whereas `--no-gc` omits `runtime/hl_gc.hln` across the entire target (forbidding `class`, `Array[T]`, and GC `String` allocations).
- **Compiler:** `compiler/*.hln`, `std/*.hln`, `tools/*.hln`, and `runtime/hl_gc.hln` are H. `compiler/typecheck.hln` does not link LLVM and is what `hlc` and `hl-lsp` run first. `compiler/codegen.hln` emits LLVM for a program the typechecker has accepted. The first `hlc` on a new machine comes from `bootstrap/hlc_seed.c`.

## Additional Repository References

- Language specification: `SPEC.md`
- Example programs: `examples/`
- Benchmarks: `benchmarks/`
- Editor integrations: `editors/`
- Test suite written in H: `tests/`
