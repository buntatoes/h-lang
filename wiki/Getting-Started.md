# Getting Started

This guide covers building the **H** toolchain from source, installing it with `scripts/install.sh`, running tests, and configuring projects with `h.toml`. Day-to-day development is **Linux x86_64**. GitHub also runs the **Windows x86_64** job.

## Prerequisites

### Core Toolchain (Required)

- **GCC or Clang** — compiles `bootstrap/hlc_seed.c` and links the object files `hlc` emits
- **LLVM 19 or newer** (`llvm-config` and shared `libLLVM`) — `LLVMRunPasses`, object emission, and `-g`. `scripts/bootstrap.sh` probes `llvm-config-23` down through `llvm-config-19`, then `llvm-config`. This tree is developed with LLVM 23.
- **pthread** and **libm**, which a normal C toolchain already provides

Zig is not used. Boehm GC is not used. The collector is `runtime/hl_gc.hln`.

### Optional Foreign-Interop Toolchains

Only required if you build and run the corresponding interop examples or projects:

- **C++ (`g++` with C++17 & `libstdc++`, or MSVC `cl.exe` on Windows)** — for `hl-bindgen-cpp` shims (`examples/cpp_interop/`, `examples/cpp_real_header/`)
- **LDC (`ldc2`, `libdruntime-ldc-shared`, `libphobos2-ldc-shared`)** — for GC-enabled D modules (`examples/d_interop/`)
- **GCC / GNUstep Objective-C runtime (`libobjc` providing `objc_msg_lookup`)** — for `std/interop/objc` on Linux (`examples/objc_interop/`)
- **.NET SDK + `libhostfxr` / `hostfxr.dll`** — for dynamic CoreCLR C# and F# hosting (`examples/dotnet_interop/`, `examples/dotnet_bindgen/`)

## Building from Source

```bash
git clone https://github.com/buntatoes/h-lang.git
cd h-lang
make bootstrap
make test
```

`make bootstrap` does five things:

1. Compiles `bootstrap/hlc_seed.c` with the small C runtime into `build/seed/hlc-seed`.
2. Uses that seed to compile `runtime/hl_gc.hln`, `runtime/hl_runtime.hln`, `runtime/hl_os.c`, `runtime/hl_ffi.c`, `runtime/hl_nogc_rt.c`, and `runtime/hl_hostfxr.c` into `build/lib/libhl_runtime_h.o` and `build/lib/libhl_runtime_nogc.a`.
3. Uses the seed to compile `compiler/` into `build/bin/hlc`.
4. Compiles the compiler twice more and checks that the three binaries match, and that `hlc --emit-c` regenerates `bootstrap/hlc_seed.c`.
5. Builds `hlfmt`, `hl-lsp`, `hl-bindgen-cpp`, `hl-bindgen-dotnet`, `hlcheck`, and `hlrun` in `build/bin/`.

`make test` runs the H test suites, the example programs, the negative spec checks, and the interop examples this machine can build.

`make windows` cross-builds Windows executables and a `--no-gc` `.dll` with MinGW and runs them locally under Wine when installed. Wine is only a local smoke check; the `windows-x86_64` GitHub Actions job is the native Windows run using Microsoft `cl.exe`, `link.exe`, and Windows .NET.

## Standalone Installation

Use `scripts/install.sh` to install the self-hosted H toolchain so `hlc`, `hlfmt`, `hl-lsp`, `hl-bindgen-cpp`, and `hl-bindgen-dotnet` work from any directory:

```bash
./scripts/install.sh [--prefix=<dir>] [--no-build]
```

By default `PREFIX` is `$HOME/.local`. Unless `--no-build` is passed, the script runs `scripts/bootstrap.sh` when `build/bin/hlc` is missing, then installs:

- `$PREFIX/bin/hlc` (from `build/bin/hlc`)
- `$PREFIX/bin/hlfmt`
- `$PREFIX/bin/hl-lsp`
- `$PREFIX/bin/hl-bindgen-cpp`
- `$PREFIX/bin/hl-bindgen-dotnet`
- `$PREFIX/bin/hlcheck`
- `$PREFIX/bin/hlrun`
- `$PREFIX/share/h/libhl_runtime_h.o`
- `$PREFIX/share/h/libhl_runtime_nogc.a`
- `$PREFIX/share/h/std/` (all 30 standard library modules plus `std/interop/`)

Ensure `$PREFIX/bin` is on your `PATH`.

### How `hlc` Finds `std/` and `libhl_runtime_h.o` Anywhere

`hlc` does not require running from the repository root. At startup it resolves `H_HOME` in order:

1. `$H_HOME` environment variable (if it contains `std/math.hln` or `libhl_runtime_h.o`)
2. Relative to the running binary's own path via `/proc/self/exe`:
   - `<exe_dir>/../share/h` (installed layout from `install.sh`)
   - `<exe_dir>/../..` (a `build/bin/hlc` checkout layout)
   - `<exe_dir>`
3. Current working directory (`.`)

Additional module search directories can always be passed with `-I <dir>`.

## Writing and Running Your First Program

Create `hello.hln`:

```ruby
def main() -> I32
  name = "H"
  puts("Hello from #{name}!")
  0
end
```

Compile and run immediately (using installed `hlc`, or `./build/bin/hlc` from a repo checkout):

```bash
hlc run hello.hln
```

Compile to a standalone native binary:

```bash
hlc hello.hln -o hello
./hello
```

Inspect the generated unoptimized LLVM IR without linking:

```bash
hlc --emit-llvm hello.hln
```

Compile with DWARF debug information (defaults to `-O0` when `-g` is passed without an explicit `-O*` flag):

```bash
hlc -g hello.hln -o hello_dbg
```

Compile a multi-file directory containing `main.hln`:

```bash
hlc examples/modules/ -o modules_demo
```

When given a directory path, `hlc` checks for `<dir>/h.toml` first and otherwise resolves `<dir>/main.hln`.

## Running Native Unit Tests

The `hlc test` subcommand discovers `*_test.hln` files in a directory (or compiles a single `.hln` test file), finds every zero-parameter non-generic function whose name begins with `test_`, generates a temporary harness importing `std/test`, compiles and executes it, and reports per-test pass/fail status.

Example `math_test.hln`:

```ruby
import test
import math

def test_gcd_and_pow() -> Void
  test.assert_eq(math.gcd(84, 36), 12, "gcd(84, 36)")
  test.assert_eq(math.pow_i64(2, 10), 1024, "2^10")
end
```

Run it:

```bash
hlc test math_test.hln
hlc test tests/
```

## Project Manifests (`h.toml`)

When `hlc build` or `hlc run` is invoked with no file argument (or with a directory path containing `h.toml`), the compiler reads `h.toml` from that directory.

### Supported Keys & Sections

| Key / Section | Type | Description |
| :--- | :--- | :--- |
| `name` | String | Default output binary name for `hlc build` (ignored if `-o` is passed or during `hlc run`) |
| `entry` | String | Relative path to the entry `.hln` source file (resolved relative to the manifest directory) |
| `opt` | Integer (`0`–`3`) | Default optimization level (`-O0` through `-O3`) unless overridden on the CLI |
| `debug` | Boolean (`true` / `false`) | Enables `-g` DWARF debug emission when `true` |
| `nogc` | Boolean (`true` / `false`) | Enables whole-target `--no-gc` mode when `true` (omitting `runtime/hl_gc.hln` and rejecting `class`, `Array[T]`, and GC `String` construction) |
| `libs` | String | Space-separated libraries or linker flags (bare names like `sqlite3` become `-lsqlite3`; flags starting with `-` such as `-L/opt/lib` are passed verbatim) |
| `[dependencies]` | Section | Maps package names to local directory paths (`mylib = "../mylib"`), resolved relative to the manifest directory |

For a dependency `mylib = "../mylib"`, `import mylib` checks `../mylib/lib.hln`, then `../mylib/mylib.hln`, then `../mylib/main.hln`; submodule imports such as `import "mylib/util" as util` resolve `../mylib/util.hln`.

### Example `h.toml`

```toml
[package]
name = "myapp"
entry = "src/main.hln"
opt = 2
debug = false
libs = "z curl"

[dependencies]
mylib = "../mylib"
```

With `h.toml` in the current directory:

```bash
# Compiles src/main.hln at -O2, resolves [dependencies], links -lz -lcurl, outputs ./myapp
hlc build

# Compiles to a temporary binary and runs it immediately
hlc run

# CLI flags override manifest defaults
hlc build -g -O0 -o myapp_dbg
```

## Editor Setup

Ready-to-use editor configurations are provided under `editors/` for **VS Code** (`editors/vscode/`) and **Neovim** (`editors/neovim/h.lua`), integrating `.hln` syntax highlighting, `hlfmt`, and `hl-lsp` (multi-file semantic diagnostics plus single-file hover/definition/symbols/completions). See [Tooling and LSP](Tooling-and-LSP.md#6-standalone-installation--editor-integrations) for installation steps.

---

Next: [Language Guide](Language-Guide.md)
