# Changelog

All notable changes to the H compiler (`hlc`), runtime, standard library, and developer tools are documented in this file and in [GitHub Releases](https://github.com/buntatoes/h-lang/releases).

## [0.3.1] - 2026-12-06

### Fixed & Optimized
- **Segregated Slab Garbage Collector (`runtime/hl_gc.hln`):**
  - Replaced per-object `calloc`/`free` and O(N log N) range sorting for small objects (`<= 256` bytes) with segregated `64 KiB` slabs (`16`..`256` bytes, atomic and non-atomic), bump + per-slab free-list allocation, compact `alloc_bits`/`mark_bits` bitmaps, sorted slab binary search (preserving interior-pointer slice survival), and full reclamation of empty slabs.
  - Added a single-threaded fast-path lock bypass in `runtime/hl_os.c` and `runtime/hl_os_win32.c` that switches monotonically to mutex/critical-section locking before the first spawned thread.
- **Win32 Stop-The-World Stack Scanning (`runtime/hl_os_win32.c`):**
  - Enforced 16-byte `CONTEXT` alignment, used `CONTEXT_FULL`, and added a `VirtualQuery`-backed `MEM_COMMIT` readable-page fallback when a suspended thread's `ctx.Rsp` falls outside `[stack_lo, stack_hi)` or `GetThreadContext` fails.
- **Duplicate `extern "C"` Symbol Aliasing (`compiler/ast.hln`, `compiler/typecheck.hln`, `compiler/codegen.hln`):**
  - Tracked unique `fn_id` / `resolved_fn_id` indices so multiple `extern "C"` declarations targeting the same C symbol (such as `"malloc"` with different pointer return types) retain their own H types in LLVM codegen.

---

## [0.3.0] - 2026-12-06

### Breaking Change — `.hln` Source File Extension Cutover
- **Migrated H source files from `.hl` to `.hln` (legacy `.hl` support removed):**
  - The `.hl` extension collided across GitHub with HashLink, Hyperlambda, Hyprlang, HOL Light, and existing GitHub Linguist entries (originally misread as unoccupied). H now uses `.hln` exclusively across `hlc`, `hlfmt`, `hl-lsp`, `hlpkg`, `hlcheck`, `hlrun`, standard library modules, tests, editor integrations, and regenerated `bootstrap/hlc_seed.c`.
  - Earlier pre-`0.3.0` `.hl` releases are superseded by this cutover while retaining all `0.3.0` compiler, runtime, networking, TLS, and package-manager features.

### Added
- **DNS, Dual-Stack IPv4/IPv6, & Socket Timeouts (`std/net`):**
  - `net.resolve(host)` via OS `getaddrinfo` returning IPv4 and IPv6 literal addresses.
  - Dual-stack IPv4/IPv6 support across `tcp_listen`, `tcp_connect`, `udp_bind`, `udp_send_to`, and `local_port`.
  - Connection and stream/listener timeouts via `net.tcp_connect_timeout` and `set_timeout_ms` (`SO_RCVTIMEO` / `SO_SNDTIMEO`).
- **OS-Verified TLS 1.2/1.3 Client (`std/tls`, `runtime/hl_tls.c`):**
  - Outgoing client TLS (`tls.connect`, `tls.wrap_client`, and `tls.connect_insecure` for local testing; server-side TLS is not included in `0.3.0`).
  - POSIX backend dynamically loads system `libssl.so.3` / `libssl.so.1.1` / `libssl.dylib` via `dlopen` (zero `-lssl` build/link dependency) with system CA store verification, SNI, and `SSL_set1_host` X.509 SAN hostname verification.
  - Windows backend uses native Win32 Schannel (`secur32.lib`) against the Windows Root Certificate Store with SNI and TLS 1.3 post-handshake session-ticket (`SEC_I_RENEGOTIATE`) handling.
- **URL Parser, Binary-Safe HTTPS/1.1 Client, `gzip.compress`, & `.tar` Extractor (`std/url`, `std/http`, `std/compress/gzip`, `std/archive/tar`):**
  - `std/url` (`parse` and `resolve_redirect`) for `http://` and `https://` URLs including bracketed IPv6 authorities.
  - Binary-safe `HttpResponse.body_bytes`, `Transfer-Encoding: chunked` decoding, transparent `Content-Encoding: gzip` decompression, `301/302/303/307/308` redirect following (stripping `Authorization` across origin changes; HTTP/1.1 only, no HTTP/2), and `http.get` / `http.get_bytes` / `http.request_url` / `http.post_json_url`.
  - Pure-H `gzip.compress` / `gzip.decompress` helpers in `std/compress/gzip`.
  - Pure-H POSIX USTAR, PAX (`x`/`g` extended headers), and GNU `LongLink` `.tar` / `.tar.gz` reader and extractor (`std/archive/tar`) with path-traversal (`..`), absolute-path, and link-escape guards.
- **Decentralized SHA-256 Package Manager (`hlpkg`, `hlc`, & `hl-lsp`):**
  - Standalone zero-`libLLVM` `hlpkg` CLI with `hlpkg seed [name]`, `hlpkg pin <owner/repo@tag | https://... | ../path> [--name <alias>]`, `hlpkg sync [--locked] [--offline] [dir]`, and `hlpkg drop <name>`, plus `--locked` and `--offline` flags on `hlc build`, `hlc run`, and `hlc test`.
  - Local path dependencies (`mylib = "../mylib"`) remain offline and lockfile-free; remote GitHub/URL `.tar.gz` and `.zip` archives are pinned by 64-hex SHA-256 digest in `h.lock` and cached in `$H_PKG_CACHE` / `~/.cache/h/pkg` / `%LOCALAPPDATA%\h\pkg`.
  - Offline dependency resolution in `hl-lsp` for both local path and cached `h.lock` packages.

### Changed & Fixed
- **Inline Bounds/Slice Fast-Paths & Slab Arenas (`compiler/codegen.hl`, `runtime/hl_runtime.hl`):**
  - Normal builds now emit `alwaysinline` internal bounds-check, slice-check, and arena bump-allocation fast-paths matching `--no-gc`, calling into runtime helpers only on out-of-bounds panics or slab refills.
  - Upgraded `--no-gc` arenas from per-allocation `calloc` nodes to contiguous `HlArenaBlock` bump slabs.
- **Multi-Module & Generic Symbol Isolation (`compiler/ast.hl`, `compiler/typecheck.hl`, `compiler/c_emit.hl`, `compiler/main.hl`, `tools/hl_lsp.hl`):**
  - Disambiguated linker prefixes when multiple modules share a filename stem (such as `src/lib.hl`) and included resolved owner-module IDs in internal generic monomorphization keys so identically named types in separate modules never collide.

---

## [0.2.0] - 2026-12-06

### Added
- **Collector-Free `--no-gc` Mode & Native Library Targets:**
  - `--no-gc` flag (and `nogc = true` in `h.toml`) omitting `runtime/hl_gc.hl` across executables, `--shared` libraries (`.so`/`.dll`, plus `--def <file.def>` ordinal/data exports on Windows), and `--static-lib` archives (`.a`/`.lib`), plus `.s`/`.S` external assembly inputs.
- **Systems Layout, Cross-ABI `callconv`, Inline Assembly, & Atomics:**
  - `@[export]` / `@[export("name")]`, `extern` globals, `@[callconv("win64" | "sysv64" | "winapi" | "stdcall" | "vectorcall" | "c" | "naked")]`, and constant `.rodata` / `.data.rel.ro` struct/vtable folding.
  - C-ABI `union`, `@[packed]`, `@[align(N)]` (no C bitfields), `sizeof`, `alignof`, `offsetof`, `static_assert`, `bitcast`, `field_parent_ptr`, general `&expr` address-of, and `StructOrUnion.zero()`.
  - LLVM inline and module assembly (`asm`, `asm_intel`, `asm_pure`, `global_asm`, `naked`), hardware atomics and `SpinLock` (`std/sync`), `volatile_load`/`volatile_store`, and `@[thread_local]` globals (`--emit-c` covers only the compiler bootstrap subset).
- **Dynamic FFI, Hashing, & Compression (`std/ffi`, `std/hash/*`, `std/compress/*`):**
  - `@[nogc]` `std/ffi` (`dlopen` / `LoadLibraryA`), pure-H `crc32`, `adler32`, `sha1`, `sha256`, and pure-H `flate`, `gzip`, `bzip2`, and `zip` readers.

### Fixed
- Linux virtual filesystem reads (`/proc`, `/sys`) where `st_size == 0` in `hl_read_file`, and compile-time rejection of non-`nil` binary operators on nullable `T?` values.

---

## [0.1.0] - 2026-12-05

### Added
- Initial self-hosted release of the H compiler (`hlc`), C11 cold-start bootstrap snapshot (`bootstrap/hlc_seed.c`), conservative mark-and-sweep collector in H (`runtime/hl_gc.hl`), Linux and Windows x86_64 runtimes, core standard library (`std/`), formatter (`hlfmt`), language server (`hl-lsp`), C++ and .NET binding generators (`hl-bindgen-cpp`, `hl-bindgen-dotnet`), `hlcheck`, and `hlrun`.
