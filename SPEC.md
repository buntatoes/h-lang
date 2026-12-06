# H (`.hln`) Language Specification

**File Extension:** `.hln`
**Compiler Binary:** `hlc`
**Compilation Model:** Ahead-of-time (AOT) native compilation via LLVM-C (`LLVM 19+`)
**Current Platform:** Linux x86_64 (only tested target so far)

---

## 1. Compiler Architecture & Interop Scope

- **Frozen Bootstrap Seed (`src/*.zig`):** Minimal Zig + LLVM-C seed compiler kept strictly so a machine without an existing H binary can compile `compiler/main.hln` once. All new language features and semantic rules live exclusively in the H compiler (`compiler/`).
- **Self-Hosted Compiler (`compiler/*.hln`) & Pure-H Runtime (`runtime/hl_runtime.hln`):**
  - **Single Typechecker (`compiler/typecheck.hln`):** Pure-H static typechecker and semantic verifier with zero LLVM dependency, shared verbatim by both `hlc` and `hl-lsp`.
  - **Trusted LLVM Backend (`compiler/codegen.hln`):** Emits LLVM IR and basic DWARF debug info (`-g`) for programs already accepted by `compiler/typecheck.hln`, runs LLVM's `default<O1|O2|O3>` optimization pipeline via `LLVMRunPasses` when `opt_level > 0` (`LLVM-C 19+`, tested on LLVM 20 and 23), and links the emitted object file with `gcc`.
- **Native & Managed Runtime Bridges:**
  - **`extern "C"` ABI:** Direct interop with C and C-ABI exports from Zig, D `-betterC`, V `@[export]`, and Rust `extern "C"`.
  - **C++ Interop:** Lightweight line-oriented pure-H header shim generator (`hl-bindgen-cpp`) wrapping straightforward C++ classes, methods, exceptions, and explicitly annotated templates behind `extern "C"`.
  - **Objective-C Interop:** GCC / GNUstep `libobjc` (`objc_msg_lookup`) dynamic class registration and message dispatch (`std/interop/objc`) on Linux.
  - **.NET Interop (C# & F#):** CoreCLR `hostfxr` bridge (`std/interop/dotnet`) calling C# `[UnmanagedCallersOnly]` exports and managed delegate entry points over C-ABI types.
  - **Full D Runtime Bridge:** `druntime` initialization and GC root pinning (`std/interop/druntime`) for GC-enabled D modules.

---

## 2. Lexical & Grammar Disambiguation Rules

### 2.1 Mandatory Identifier Casing
- **Types** MUST start with an ASCII uppercase letter (`[A-Z][A-Za-z0-9_]*`): `I32`, `F64`, `Bool`, `String`, `Ptr`, `StaticArray`, `Vec2`, `Packet`.
- **Functions, methods, variables, constants, parameters, and fields** MUST start with an ASCII lowercase letter (`[a-z][A-Za-z0-9_]*`, or `_` for intentionally unused bindings): `main`, `dot`, `max_items`, `pkt`, `@x`.
  - Keeping `const max_items = 64` lowercase ensures only type names ever begin with `[A-Z]`.

### 2.2 Attributes (`@[...]`) vs. Instance Fields (`@field`)
- **Attributes / Annotations** use `@[...]` brackets before declarations: `@[nogc]`, `@[repr(C)]`.
- **Instance Fields** inside `struct` or `class` methods use `@` followed immediately by a lowercase identifier: `@x`, `@y`, `@score`.

### 2.3 Generics (`[...]`) vs. Indexing & Array Literals
Because only types begin with `[A-Z]` and all value identifiers/constants begin with `[a-z_]`, `[...]` is resolved with single-token lookahead:
- **Type Contexts** (after `:`, `->`, or an uppercase `TypeIdent` such as `Ptr[U8]`, `Slice[Vec2]`, `StaticArray[I32, 4]`): `[...]` is always a generic type-argument list (allowing compile-time integer sizes inside `StaticArray[T, N]`).
- **Postfix Expression Contexts (`expr[...]`):**
  - If the token immediately after `[` is an uppercase `TypeIdent` (e.g., `scratch.alloc[Packet]()`), `[...]` parses as generic type arguments and **must** be followed by `(...)`.
  - Otherwise (e.g., `arr[0]`, `arr[i]`, `arr[max_items]`), `[...]` parses as an element/slice index expression.
- **Primary Expression Context (`[a, b, c]`):** A leading `[` starts a GC-managed `Array[T]` literal.

### 2.4 Comments, Blocks & Line Continuation
- **Comments:** `#` starts a single-line comment.
- **Blocks:** `def ... end`, `mut def ... end`, `struct ... end`, `class ... end`, `enum ... end`, `interface ... end`, `match ... end`, `if ... elsif ... else ... end`, `unless ... end`, `while ... end`, `for ... in ... end`, `do |x| ... end`.
- **Implicit Return:** The final expression in a non-`Void` function is returned automatically (or early via `return`).
- **Multi-Line Chains & `\` Continuation:**
  - Any line starting with `.` or `&.` automatically continues the expression from the previous line.
  - Any non-dot line wraps onto the next line with a trailing `\`, keeping `>` strictly as the greater-than operator:
    ```ruby
    is_valid = score > high_score \
      and lives_left > 0
    ```

---

## 3. Types, Memory, Nil Safety & Chaining

### 3.1 Builtin Types

| Category | Types | Notes |
| :--- | :--- | :--- |
| Signed Integers | `I8`, `I16`, `I32`, `I64` | Unannotated integer literals default to `I64` (or adapt to expected integer type) |
| Unsigned Integers | `U8`, `U16`, `U32`, `U64`, `Usize` | `Usize` is pointer-sized |
| Floating Point | `F32`, `F64` | Unannotated float literals default to `F64` (or adapt to expected float type) |
| Boolean & Void | `Bool`, `Void` | `true`, `false` |
| Text & Collections | `String`, `Array[T]`, `StaticArray[T, N]` | `Array[T]` is GC-backed; `StaticArray[T, N]` is inline/unboxed |
| Pointers & Views | `Ptr[T]`, `Slice[T]`, `Arena`, `Fn(...) -> R` | `Ptr[T]` is non-nullable (`Ptr[T]?` for nullable C pointers) |
| Nullable | `T?` | Non-nullable by default; `nil` is only assignable to `T?` |

### 3.2 Mutability & Parameter Passing
- **Local Bindings:** `x = 10` declares a mutable local variable by default (Ruby style); `const limit = 100` declares an immutable binding that cannot be reassigned or mutated.
- **Struct Parameters:** Parameters of `struct` type (`other: Vec2`) are immutable by default. The self-hosted compiler (`compiler/codegen.hln`) passes immutable structs directly as LLVM aggregate values (leaving register/stack ABI lowering to LLVM); the frozen Zig bootstrap seed (`src/codegen.zig`) passes structs `<= 16` bytes by value and larger structs by hidden const-pointer.
- **Mutating Struct Methods (`mut def`):**
  - `struct` methods cannot assign to `@field` unless declared `mut def reset()`.
  - `mut def` passes `self` as a hidden `Ptr[T]` and **cannot** be called on `const` bindings or temporary rvalues (e.g., `Vec2.new(1.0, 2.0).normalize()` is a compile-time error if `normalize` is `mut def`).
  - `class` methods always receive a GC reference pointer and may mutate `@field` without `mut def`.

### 3.3 Nil Safety, `??`, and the `Bool?` Rule
- **Nil-Coalescing (`??`):** `expr ?? fallback` unwraps `expr: T?` to `T` **strictly when `expr != nil`**; only `nil` triggers `fallback`.
  - For `flag: Bool? = false`, `flag ?? true` evaluates to **`false`** (unwrapping the non-nil `false`), whereas `(nil : Bool?) ?? true` evaluates to **`true`**.
- **Boolean Operators (`||`, `&&`, `or`, `and`, `!`):** Accept **only non-nullable `Bool`**. Passing `Bool?` to `||` or bare `if flag` is a compile-time error; write `if flag == true`, `if flag != nil`, or `(flag ?? false) || other`.
- **Flow Narrowing:** Checking `if x != nil` narrows `x` from `T?` to `T` inside that branch (`x&.member` provides safe navigation returning a nullable result). Narrowing also flows across compound `and`/`or` expressions (`if a != nil and b != nil`, `if a != nil and a.len > 0`, `if a == nil or a.len == 0`), `while x != nil` loops, negated conditions (`unless x == nil`), and post-early-exit statements (`if x == nil return end` narrows `x` for the rest of the enclosing block).

### 3.4 `String` Internal Representation & Literal Coercion
- **Memory Layout:** `String` is an immutable 16-byte value `{ ptr: Ptr[U8], len: Usize }` passed in two registers:
  - `ptr` **always** points to the base address of either a static `.rodata` literal or a NUL-terminated `GC_malloc_atomic(len + 1)` byte buffer (`ptr[len] == 0`). Because `ptr` is never an interior offset and the buffer contains no pointers, conservative/precise GC scanning is exact and free of interior-pointer hazards.
  - Zero-copy substrings (`s.slice(start, stop)`) return `Slice[U8]` (`{ ptr, len }`, non-NUL-terminated) rather than shifting `String.ptr` into the middle of a GC block.
- **Plain String Literals (`"hello\n"`):** Contain no `#{...}` interpolation, live in `.rodata`, work inside `@[nogc]`, and **implicitly coerce to `Ptr[U8]` at compile time** for C APIs.
- **Interpolated / Dynamic Strings (`"hello #{name}"`):** Allocate on the GC heap at runtime, are forbidden in `@[nogc]`, and **never** implicitly coerce to `Ptr[U8]`. Passing a dynamic `String` to C uses explicit `s.cstr` (an `O(1)` read of `s.ptr` while `s` stays live in scope).

### 3.5 `@[nogc]` Enforcement Rules
A function or method marked `@[nogc]` is statically verified at compile time to perform zero GC allocations. Inside `@[nogc]`, the compiler rejects:
1. **Non-`@[nogc]` Calls:** Calling any H function, method, or `Fn` callback not marked `@[nogc]` (`extern "C"` calls are permitted).
2. **Class Allocation:** Instantiating any `class` (`MyClass.new(...)`).
3. **GC String Allocation:** String interpolation (`"#{...}"`) or `String` concatenation (`+`).
4. **GC Collection Literals:** Heap array literals (`[1, 2, 3]`; use `StaticArray[T, N]` or `arena.alloc_slice[T](n)` instead).
5. **Escaping Closures:** First-class `fn(...) do ... end` closures that capture outer variables on the GC heap (inlined `do |x| ... end` blocks and stateless `&fn_name` pointers are allowed).

### 3.6 Dot-Chaining (UFCS), Auto-Deref & Function References
- **Resolution Precedence (`recv.name`):**
  1. Field or member method declared directly on `recv`'s type (member methods always shadow free functions).
  2. Top-level free function `def name(first: T, ...)` in scope (ambiguous multi-module matches are a compile error requiring `module.name(recv)`).
- **Single-Level Pointer Auto-Deref:** On `p: Ptr[T]`, `p.field` and `p.method(...)` automatically dereference **one** pointer level (`(*p).field`). Explicit dereference uses `p.*`; nested `Ptr[Ptr[T]]` does not chain implicit dereferences.
- **Optional `()` vs. Function Values (`&fn_name`):**
  - Chained calls with zero extra arguments may omit `()` (`msg.trim.lowercase`).
  - Taking a function as a value uses prefix `&` (`&double`, producing type `Fn(I64) -> I64`, ABI-compatible with C function pointers when stateless).
  - Invoking a local `Fn` variable **requires** parentheses (`cb(10)`), so referencing `cb` by name never accidentally calls it.
  - Non-escaping blocks use `call(...) do |x| ... end`; first-class closures use `fn(x: I64) -> I64 do x * 2 end`.

### 3.7 User-Defined Generics, Interfaces & Error Propagation (`?`)
- **Monomorphized Generics:** `struct`, `class`, `enum`, and `def` declarations accept uppercase type parameters in brackets (`struct Pair[A, B]`, `class Box[T]`, `enum Result[T, E]`, `def map[T, U](...)`). Each concrete instantiation specializes at compile time into native LLVM code with zero boxing overhead. Generic function calls support both explicit type arguments (`identity[I64](42)`) and automatic type argument inference (`identity(42)`, `nums.map_vec(f)`).
- **Interfaces & Conformance Bounds:** `interface Name ... end` declares required method signatures (including optional `mut def` and `@[nogc]` qualifiers).
  - Types may declare explicit conformance via `<` (`struct Point < Display`), which is statically verified at declaration time.
  - Generic type parameters accept interface bounds (`def render[T: Display](x: T) -> String`), verified statically at every instantiation site.
- **`Result[T, E]` & Postfix `?` Propagation:**
  - `std/result` defines `enum Result[T, E]` with variants `ok(T)` and `err(E)`.
  - Applying postfix `?` to a `Result[T, E]` value inside a function returning `Result[U, E]` unwraps `.ok(v)` to `v: T` or runs pending `defer` / `with_arena` cleanups and returns `.err(e)`.
  - Applying postfix `?` to a nullable `T?` inside a function returning `U?` unwraps non-nil values or runs pending cleanups and returns `nil`.

### 3.8 Loops, Operator Overloading & Default Parameters
- **`for ... in` Loops & Ranges:**
  - Integer ranges: `for i in start..stop` (exclusive upper bound) and `for i in start..=stop` (inclusive upper bound). Plain numeric literal bounds adapt to the opposite bound's integer type (e.g., `for i in 0..arr.len`).
  - Collection iteration: `for x in expr` iterates `Array[T]`, `Slice[T]`, `StaticArray[T, N]` (yielding `T`), and `String` (yielding `U8` bytes).
  - All `for ... in` forms lower to indexed loops with zero GC allocation (`@[nogc]`-safe) and support `break`, `next`, and `defer`.
- **Operator Overloading:** `struct` and `class` types may define operator methods `def +`, `-`, `*`, `/`, `%`, `==`, `<`, `<=`, `>`, `>=`, `def [](key)`, and `mut def []=(key, val)` (supporting arbitrary key types such as `String`). When `==` is defined on a type, `!=` is derived automatically by negating `==`. Operators work inside `@[nogc]` when marked `@[nogc]`.
- **Default Parameter Values:** Functions, methods, and `initialize` constructors accept trailing default expressions (`def connect(host: String, port: I64 = 8080)`). Omitted trailing arguments are filled in at call sites during type checking and code generation.

### 3.9 Tooling, Debugging, Installs & Project Manifests
- **DWARF Debug Info (`-g`):** Emits DWARF compile unit, file/line tables, subprograms, and scalar/pointer parameter and local variable records via LLVM `DIBuilder` (`LLVMDIBuilderInsertDeclareRecordAtEnd`, requiring LLVM 19+). Composite DWARF types for structs/classes are not emitted yet.
- **Native Test Runner (`hlc test`):** Discovers `*_test.hln` files and `def test_*()` functions, compiles them with `std/test`, and reports per-test `PASS` / `FAIL` status.
- **Project Manifest (`h.toml`):** `hlc build` and `hlc run` read `h.toml` (`name`, `entry`, `opt`, `debug`, `libs`, and `[dependencies]` mapping package names to local directory paths).
- **Standalone Installation & Import Resolution:** `hlc` resolves `std/` and `libhl_runtime_h.o` relative to its own executable location (`/proc/self/exe` on Linux), via `$H_HOME`, or via `-I <dir>`. `scripts/install.sh` installs the self-hosted toolchain (`hlc`, `hlfmt`, `hl-lsp`, `hl-bindgen-cpp`, `std/`, and `libhl_runtime_h.o`) to `$PREFIX` (default `$HOME/.local`).
- **Developer Tools (`tools/` & `editors/`):** Pure-H source formatter (`hlfmt`), zero-`libLLVM` JSON-RPC 2.0 Language Server (`hl-lsp`, sharing `compiler/typecheck.hln` for multi-file diagnostics with single-file AST hover/definition/symbols/completions), lightweight C++ shim generator (`hl-bindgen-cpp`), plus VS Code and Neovim editor configs under `editors/`.

---

## 4. Short `.hln` Example Programs

### Example 1: `main` Function, Multi-Line `.` Chaining & `&fn` Reference

```ruby
def double(n: I64) -> I64
  n * 2
end

def add_offset(n: I64, offset: I64) -> I64
  n + offset
end

def apply_twice(n: I64, op: Fn(I64) -> I64) -> I64
  op(op(n))
end

def main() -> I32
  total = 10
    .double
    .add_offset(5)
    .apply_twice(&double)

  in_bounds = total > 0 \
    and total < 500

  puts("total=#{total}, in_bounds=#{in_bounds}")
  0
end
```

### Example 2: Value `struct` (`@[repr(C)]`, `@[nogc]` & `mut def`)

```ruby
@[repr(C)]
struct Vec2
  x: F64
  y: F64

  @[nogc]
  def dot(other: Vec2) -> F64
    @x * other.x + @y * other.y
  end

  @[nogc]
  mut def scale(factor: F64) -> Void
    @x *= factor
    @y *= factor
  end
end

def main() -> I32
  a = Vec2.new(3.0, 4.0)
  a.scale(2.0)
  b = Vec2.new(1.0, 2.0)
  puts("a . b = #{a.dot(b)}")
  0
end
```

### Example 3: `if` / `while` Loop, `I64?` & `Bool?` Nil Unwrapping

```ruby
def find_even_above(limit: I64) -> I64?
  i = 1
  while i <= limit
    if i % 2 == 0 and i > 6
      return i
    end
    i += 1
  end
  nil
end

def main() -> I32
  found = find_even_above(10)
  if found != nil
    puts("found=#{found}")
  else
    puts("none found")
  end

  fallback = find_even_above(4) ?? -1
  flag: Bool? = false
  resolved_flag = flag ?? true   # unwraps to false (not nil)
  puts("fallback=#{fallback}, resolved_flag=#{resolved_flag}")
  0
end
```

### Example 4: Calling C `printf` (`extern "C"`) with `@[nogc]`, Auto-Deref & `.rodata` `Ptr[U8]`

```ruby
extern "C" def printf(fmt: Ptr[U8], ...) -> I32

@[repr(C)]
struct Packet
  id: I32
  score: F64
end

@[nogc]
def log_packet() -> I32
  with_arena(1024) do |scratch|
    pkt = scratch.alloc[Packet]()   # Ptr[Packet], auto-dereferenced by '.'
    pkt.id = 7
    pkt.score = 98.5
    # Plain literal coerces to NUL-terminated Ptr[U8] in .rodata at compile time:
    printf("packet id=%d score=%.1f\n", pkt.id, pkt.score)
  end
  0
end

def main() -> I32
  log_packet()
end
```
