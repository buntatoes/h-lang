# Compiler Architecture

**H** is an early-stage ahead-of-time compiler for **Linux x86_64** and **Windows x86_64**. It emits LLVM IR through LLVM-C and links with the system C compiler. `scripts/bootstrap.sh` probes `llvm-config` from 23 down through 19. This tree is developed with LLVM 23.

`hlc` runs `compiler/typecheck.hln` (no LLVM) and then `compiler/codegen.hln`. `hl-lsp` uses the same `TypeChecker`. `codegen.hln` emits LLVM for a program the typechecker has accepted. The collector is `runtime/hl_gc.hln`. The runtime beside it is `runtime/hl_runtime.hln`. A machine with no `hlc` builds the first one from `bootstrap/hlc_seed.c`.

---

## 1. C Snapshot vs. Self-Hosted Compiler

| Component | C snapshot (`bootstrap/hlc_seed.c`, `runtime/hl_runtime.c`) | Self-hosted toolchain (`compiler/`, `runtime/*.hln`) |
| :--- | :--- | :--- |
| Implementation language | C11 emitted by `hlc --emit-c` | H (`.hln`) |
| Role | Builds the first `hlc` on a machine that has GCC or Clang and LLVM, and no `hlc` | The compiler, the collector, the runtime object, and the tools |
| Language coverage | Whatever subset `compiler/` itself is written in | The current language, including generics and interfaces |
| Semantic analysis | The emitted copy of `compiler/typecheck.hln` | `compiler/typecheck.hln`, then `compiler/codegen.hln` emits LLVM |
| LLVM integration | The same LLVM-C calls, written out as C prototypes | `compiler/llvm_c.hln` |

`scripts/bootstrap.sh` probes `llvm-config-23` through `llvm-config-19`, then `llvm-config`. `-g` uses LLVM debug info, and this tree treats LLVM 19 as the oldest probe.

---

## 2. Compilation Pipeline & Shared Typechecker Architecture

```mermaid
flowchart LR
    Src[".hln Source Modules"] --> Loader["ModuleLoader (main.hln / LspLoader)"]
    Loader --> Lex["Lexer (compiler/lexer.hln)"]
    Lex --> Parse["Parser (compiler/parser.hln)"]
    Parse --> TC["Typechecker (compiler/typecheck.hln)<br/>H, no LLVM"]
    TC -->|"diagnostics, no libLLVM"| LSP["hl-lsp<br/>JSON-RPC 2.0 stdio"]
    TC -->|"accepted program"| CG["Codegen (compiler/codegen.hln)<br/>emits LLVM IR"]
    CG --> Opt["LLVMRunPasses<br/>default&lt;O1|O2|O3&gt;<br/>(skipped at -O0 / -g)"]
    Opt --> Obj["TargetMachine Emit (.o) + gcc Link"]
```

---

## 3. Self-Hosting & Fixed-Point Verification

```mermaid
flowchart LR
    Seed["gcc + bootstrap/hlc_seed.c"] -->|"compile runtime and compiler/"| Hlc["build/bin/hlc"]
    Hlc -->|"compile compiler/ again"| Hlc2["hlc2"]
    Hlc2 -->|"compile compiler/ again"| Hlc3["hlc3"]
    Hlc --> Check{"cmp: the three binaries match"}
    Hlc2 --> Check
    Hlc3 --> Check
```

`make bootstrap` runs that comparison. It also checks that `hlc --emit-c compiler/` writes the same bytes as `bootstrap/hlc_seed.c`. `make test` then runs the example programs, the negative checks, and the interop examples this machine can build.

---

## 4. Runtime (`runtime/hl_runtime.hln`, `runtime/hl_gc.hln` & OS Layer)

`runtime/hl_runtime.hln` and `runtime/hl_gc.hln` export the C ABI in `runtime/hl_runtime.h`, paired with the portable OS layer (`runtime/hl_os.c` on POSIX, `runtime/hl_os_win32.c` on Win32), dynamic shared-library bridge (`runtime/hl_ffi.c`), and dynamic CoreCLR loader (`runtime/hl_hostfxr.c`). Allocation in normal builds goes through `hl_gc_alloc` and `hl_gc_alloc_atomic` in the H collector. `runtime/hl_runtime.c` remains only so `gcc`/`clang` can build the first seed before the H runtime exists. Normal programs built by `hlc` link `libhl_runtime_h.o` (Linux) or `libhl_runtime_win.a`/`libhl_runtime_win.lib` (Windows) and do not link `libgc`; `--no-gc` targets omit `libhl_runtime_h.o` and link `libhl_runtime_nogc.a` / `libhl_runtime_nogc_win.{a,lib}` (`hl_ffi` + `hl_nogc_rt`, zero `hl_gc_*` symbols).

Exported symbol groups:

- **Initialization & CLI args:** `hl_init`, `hl_init_args` (stores `g_hl_argc`/`g_hl_argv` and calls `hl_gc_init`), `hl_argc`, `hl_argv`, `hl_getpid`, `hl_os_name`, `hl_process_exit`.
- **GC allocation:** `hl_gc_alloc` and `hl_gc_alloc_atomic` in `runtime/hl_gc.hln`, plus stop-the-world stack/register scanning hooks in `hl_os.c` / `hl_os_win32.c`.
- **Growable `Array[T]`:** `hl_array_new`, `hl_array_push_slot` (2x geometric growth starting at capacity 4), `hl_array_pop_slot`, plus `hl_bounds_check` and `hl_slice_check`.
- **Scoped bump arenas & manual heap:** `hl_arena_create`, `hl_arena_alloc`, `hl_arena_destroy`, `hl_manual_alloc` (`calloc`, backing `Heap.alloc` and `Heap.alloc_slice`), `hl_manual_free` (`free`).
- **String & formatting helpers:** `hl_cstr_len`, `hl_str_concat_len`, `hl_str_from_bytes`, `hl_str_eq_len`, `hl_i64_to_str_len`, `hl_u64_to_str_len`, `hl_f64_to_str_len`, `hl_bool_to_str_len`, `hl_puts`, `hl_puts_len`, `hl_eputs`, `hl_os_write_stdout`, `hl_os_flush_stdout`, `hl_panic`.
- **64-bit File I/O, FS, Networking, Signals, CSPRNG & Processes:** `hl_file_*` (`open`/`close`/`read`/`read_at`/`write`/`write_at`/`seek`/`sync`/`handle_size`/`truncate`/`std_handle`/`is_pipe`), `hl_fs_*` (`rename`/`chmod`/`symlink`/`readlink`/`realpath`/`rmdir`/`temp_dir`), `hl_list_dir`, `hl_net_*` (POSIX sockets with `MSG_NOSIGNAL` / Win32 Winsock2), `hl_os_random_bytes`, `hl_signal_*`, `hl_spawn_argv`, `hl_capture_argv`, `hl_spawn_piped`, and `hl_dotnet_*` (`runtime/hl_hostfxr.c`).

---

## 5. Frontend Pipeline (`compiler/`)

### `main.hln`, `os.hln` & `ModuleLoader`

- Detects `H_HOME` via `$H_HOME`, `/proc/self/exe` (`os.exe_path()`), or working directory so `hlc` runs cleanly from any directory.
- Resolves entry points (`.hln` file, `<dir>/main.hln`, or `h.toml` manifest including `[dependencies]`).
- Loads the import graph via depth-first traversal (`load_file`), deduplicating via `loaded_paths`, detecting cycles via `visiting`, and searching `[dependencies]` -> relative dir -> CWD -> `-I` dirs -> `std/` -> `$H_HOME/std/`.
- Populates `ModuleAst` nodes in topological dependency order (imported modules precede importers).

### `lexer.hln` & `token.hln`

- Single-pass scanner classifying uppercase identifiers (`type_ident`), lowercase identifiers/keywords (`ident` / `kw_*`), range tokens (`..`, `..=`), and `@field` (`ivar`) vs `@[` (`attr_open`).
- Tracks nested string interpolation via `interp_depth` and `resume_string`, emitting `str_part`, embedded expression tokens, `interp_end`, and `str_end` while plain strings emit a single `string_lit`.
- Handles multi-line chaining by peeking ahead across whitespace/comments after `\n`: if the next token starts with `.` (not `..`) or `&.`, the newline token is suppressed.

### `parser.hln`, `ast.hln` & `diag.hln`

- Recursive-descent declaration/statement parser with precedence-climbing expression parsing.
- Parses operator overload method names (`+`, `-`, `*`, `/`, `%`, `==`, `!=`, `<`, `<=`, `>`, `>=`, `[]`, `[]=`) into canonical internal method names (`__op_add`, ..., `__op_index`, `__op_index_set`) and records default parameter expressions on `Param.default_val`.
- Resolves `[...]` ambiguity with single-token lookahead (`type_ident` after `[` in postfix position parses generic type arguments; anything else parses element indexing).
- Represents types via `TypeRef` (`ast.hln`) with structural equality (`type_eql`), deterministic name mangling (`type_mangle`), and recursive generic type substitution (`type_subst`).
- `diag.hln` formats lexer, parser, and typechecker diagnostics with `file:line:col`, source-line extraction, aligned line-number gutter, and caret (`^`) indicator.

---

## 6. Single Zero-LLVM Typechecker (`compiler/typecheck.hln`)

`compiler/typecheck.hln` is the single source of truth for static semantics and has **zero dependency on `llvm_c.hln` or `libLLVM`**. Both `hlc` (`compiler/main.hln`) and `hl-lsp` (`tools/hl_lsp.hln`) invoke `TypeChecker.check_modules(mods)` directly.

Key responsibilities:

- **Multi-diagnostic collection:** Records every error in `diags: Array[TcDiag]` (with `file_path`, `line`, `msg`, and source-formatted output) and uses an internal poison `@err_ty` to recover cleanly without cascading noise.
- **Full semantic enforcement:**
  - Type inference, literal adaptation, explicit numeric casts, and call/default-argument arity validation
  - Compile-time nil safety, strict `Bool?` rejection on branch/logical ops, `??` and `&.` typing, and flow-sensitive narrowing across `if`/`else`/`unless`/`while`/`and`/`or` and post-early-exit statements
  - `@[nogc]` call-graph and allocation verification
  - `const` immutability and `mut def` lvalue checks
  - `for ... in` range and collection typing, plus operator overloading resolution (including auto-derived `!=` from `==` and `[]`/`[]=` indexing)
  - Exhaustive and non-duplicate `enum` `match` verification
  - Generic template instantiation, structural type argument unification, explicit `< Interface` conformance, and `[T: Bound]` constraint verification
  - Postfix `?` validation on `Result[T, E]` enums and `T?` optionals

`hl-lsp` links `compiler/typecheck.hln` and does not link `compiler/codegen.hln` or `libLLVM`. Its diagnostics are the typechecker's. `hlc` runs codegen after that, and codegen can still reject a program. Hover, go-to-definition, document symbols, and completions in `tools/hl_lsp.hln` look at the open file's parsed AST.

---

## 7. LLVM backend (`compiler/codegen.hln`)

`compiler/codegen.hln` assumes `compiler/typecheck.hln` has already validated all types, nil safety, `@[nogc]`, interfaces, and exhaustiveness, and focuses strictly on LLVM IR lowering, DWARF debug info, optimization, and object emission.

### Multi-Pass IR Emission

1. **Target setup & Pass 1a:** Initializes `LLVMTargetMachine` and `LLVMTargetData` upfront (so `sizeof`/`alignof`/`offsetof`/`static_assert` and `@[align(N)]` tail padding match target ABI layout), emits module-level `global_asm` strings, and pre-registers interfaces, generic templates (`gen_enums`, `gen_aggs`, `gen_fns`), concrete enums, and concrete named LLVM structs (`LLVMStructCreateNamed`).
2. **Pass 1b / 1c:** Resolves concrete payload enum layouts (`{ i32, [W x i64] }`) and concrete `struct` / C-ABI `union` / `@[packed]` / `@[align(N)]` bodies (`LLVMStructSetBody`).
3. **Pass 1d:** Declares `extern` functions (applying explicit calling conventions) and concrete methods/functions (applying `@[export]` unmangled names, Windows `dllexport`, and `@[callconv]`).
4. **Pass 1e:** Declares module globals (`extern`, `@[export]`, `@[thread_local]`, `@[align(N)]`), folding constant scalar/array/struct/`&fn` initializers directly into LLVM `constant` globals without runtime constructor code.
5. **Pass 2 & 2b:** Emits non-`yield` concrete method/function bodies (including `naked` assembly functions, inline `asm`/`asm_intel`/`asm_pure`, and volatile/atomic instructions) and drains `pending_mono_fns` until fixpoint.
6. **Entry / library init & DWARF finalization:** Emits `main(argc, argv)` for executables (`hl_init_args` in normal mode, `hl_nogc_set_args` + global inits in `--no-gc`), emits `llvm.global_ctors` for `--shared` libraries only when non-constant runtime global initializers exist, omits entry trampolines for `-c`/`--static-lib`, and calls `LLVMDIBuilderFinalize`.

### Dual-Builder Stack Slot Allocation

Every function and closure body initializes two basic blocks (`entry` and `body`) with two LLVM builders:

- `@alloca_builder` stays positioned at `entry` so every `alloca` emitted anywhere inside a function is hoisted to the function prologue, guaranteeing SSA dominance and avoiding stack growth inside loops.
- `@builder` emits instructions starting at `body`, and `@alloca_builder` terminates `entry` with a branch to `body` when the function completes.

### Lowering Mechanics

- **Scoped cleanup stack (`@cleanups` with `@scope_depth`):** Tracks `defer` expressions and `with_arena` allocations so normal exits (`pop_and_emit_cleanups`) and early exits (`return`, `break`, `next`, `?` via `emit_cleanups_down_to`) execute cleanups in strict LIFO order.
- **`for ... in` lowering:** Lowers range loops (`start..stop`, `start..=stop`) and collection loops (`Array`, `Slice`, `StaticArray`, `String`) into zero-allocation indexed basic blocks supporting `break`, `next`, and `defer`.
- **`yield` inlining & closure lowering:** Functions containing `yield` inline their AST directly into callers via `@active_yield`. First-class `fn(...)` closures run free-variable analysis (`scan_stmts_free` / `scan_expr_free`): zero-capture closures emit raw LLVM functions (`__hl_fn_N`), while capturing closures allocate a GC environment struct and emit `{ ptr __hl_closure_N, ptr env }` (with `__hl_raw_thunk_N` auto-boxing when coercing raw functions to fat `Fn`).
- **DWARF `DIBuilder` (`-g`):** Sets `Debug Info Version = 3` and `Dwarf Version = 4`, creates per-module `DIFile`s, `DICompileUnit`, `DISubprogram`s, per-statement `DILocation`s, and `LLVMDIBuilderInsertDeclareRecordAtEnd` records for parameters and locals (temporarily clearing debug scope inside synthetic thunks/closures). Basic scalar and pointer types (`I64`, `I32`, `U8`, `F64`, `Bool`, `Ptr`) are emitted; composite struct/class DWARF types are not emitted yet.

### LLVM Optimization Passes (`LLVMRunPasses`) & Object Emission

Note that `hlc --emit-llvm` prints the verified, unoptimized LLVM IR before `LLVMRunPasses` runs.

In `emit_object_file(obj_path, opt_level)`:

1. Initializes X86 and AArch64 LLVM targets (Linux x86_64 ELF and Windows x86_64 COFF are tested), queries the selected target triple (defaulting to `LLVMGetDefaultTargetTriple()` or `--target`), constructs an `LLVMTargetMachine` (PIC on ELF, default relocation on COFF), and sets module target triple and data layout.
2. Runs `LLVMVerifyModule`.
3. When `opt_level > 0`, runs LLVM's new pass manager via `LLVMRunPasses`:
   - `-O1` -> `"default<O1>"`
   - `-O2` -> `"default<O2>"` (default for `hlc build` / `hlc run`)
   - `-O3` -> `"default<O3>"`
   - `-O0` (and `-g` without explicit `-O*`) skips `LLVMRunPasses` to preserve unoptimized debug stepping.
4. Calls `LLVMTargetMachineEmitToFile` to write a native `.o` / `.obj` object file, then archives `--static-lib` outputs (`ar` / `llvm-lib` / `lib.exe`) or invokes the linker directly via shell-free `os.run_argv` (`gcc` on Linux, or MinGW `gcc` / `lld-link` / MSVC `link.exe` on Windows, forwarding `--shared` and `--def` when building shared libraries). Compiled binaries never link `-lgc`; normal builds link `runtime/hl_gc.hln`, while `--no-gc` builds omit it completely.

---

Return to [Wiki Home](Home.md)
