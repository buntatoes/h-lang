# Standard Library

The **H** standard library lives in `std/` (and installs to `$PREFIX/share/h/std/` via `scripts/install.sh`) and is written in H on top of the portable C-ABI OS layer (`runtime/hl_os.c` on POSIX, `runtime/hl_os_win32.c` on Win32). Because the module loader searches `std/<name>.hln` and `$H_HOME/std/<name>.hln` automatically, standard modules can be imported concisely or with explicit paths:

```ruby
import math
import "std/str" as str
import fs
import io
import json
import net
import http
import thread
```

For foreign runtime bridges (`std/interop/druntime`, `std/interop/objc`, `std/interop/dotnet`), see [Foreign Interop](Foreign-Interop.md).

---

## Module Overview

| Module | Purpose |
| :--- | :--- |
| `std/math` | C `libm` floating-point math plus `@[nogc]` integer/float helpers (`pow_i64`, `gcd`, `lcm`, `clamp`) |
| `std/str` | ASCII string inspection, trimming, splitting, joining, case-folding, replacement, and `I64`/`U64` parsing |
| `std/path` | Slash and backslash path manipulation (`dirname`, `basename`, `extension`, `stem`, `join`, `has_ext`) |
| `std/fs` | 64-bit chunked/random-access `File` handles, whole-file text/byte helpers, directory listing, metadata, symlinks, temp dir, and recursive mkdir/remove |
| `std/io` | Growable `ByteBuf`, cursor-based `SliceReader`, buffered `BufReader` (with `read_line`), and `copy_chunked` |
| `std/binary` | `@[nogc]` little-endian and big-endian `U16`/`U32`/`U64` readers and writers over `Slice[U8]` and `Ptr[U8]` |
| `std/hex` | Hexadecimal encoding (lower/upper) and strict `Result`-returning decoding |
| `std/utf16` | UTF-8 to/from UTF-16LE, UTF-16BE, and `U16` code-unit arrays with surrogate-pair support |
| `std/rand` | OS CSPRNG (`getrandom` on Linux, dynamic `BCryptGenRandom` on Windows): `fill_bytes`, `bytes`, `u64`, `hex_token` |
| `std/process` | CLI args, shell-free `spawn_argv`/`run_argv`/`capture`, piped streaming `spawn_piped`, `exe_path`, `look_path`, `print`/`flush_stdout`, `exit`, and interrupt signal watching |
| `std/map` | FNV-1a string hash maps (`StrIntMap`, `StrMap`, `StrKeyMap[V]` with `all_keys`), small linear-scan generic `Map[K, V]` / `Set[T]`, and `fnv1a` |
| `std/result` | Generic `Result[T, E]` enum and combinators (`is_ok`, `is_err`, `unwrap_or`) |
| `std/test` | Native unit-test assertion library integrated with `hlc test` |
| `std/env` | Environment variables (`get`, `get_or`, `set`, `unset`), `cwd`, `args`, `os_name`, `arch_name`, and `home_dir` |
| `std/time` | `@[nogc]` wall-clock and monotonic timers, `sleep_ms`, `Stopwatch`, and UTC calendar `DateTime` |
| `std/args` | Command-line flag, option, and positional argument parser (`ArgParser`) |
| `std/json` | Recursive-descent JSON parser (`JsonValue`, `parse`) and serializer (`stringify`) |
| `std/net` | IPv4 numeric-address TCP and UDP (POSIX sockets on Linux, Winsock2 on Windows) with string and binary byte I/O. No DNS, no IPv6, and no TLS |
| `std/http` | HTTP/1.1 subset built on `std/net` + `std/json`: custom headers, query decoding, binary responses, `HttpConn`, multi-threaded `accept_conn()`, and Server-Sent Events (SSE). No chunked transfer encoding and no TLS |
| `std/thread` | OS threads registered with the H collector (POSIX pthreads / Win32 threads), plus `Mutex`, `CondVar`, and generic `Channel[T]` |

---

## `std/math`

All functions in `std/math` are `@[nogc]` (including the `extern "C"` bindings to `libm`).

### `libm` Bindings

- `sqrt(x: F64) -> F64`
- `floor(x: F64) -> F64`
- `ceil(x: F64) -> F64`
- `sin(x: F64) -> F64`
- `cos(x: F64) -> F64`
- `pow_f64(base: F64, exp: F64) -> F64`

### Integer & Float Helpers (`@[nogc]`)

- `abs_i64(x: I64) -> I64`, `abs_f64(x: F64) -> F64`
- `min_i64(a: I64, b: I64) -> I64`, `min_f64(a: F64, b: F64) -> F64`
- `max_i64(a: I64, b: I64) -> I64`, `max_f64(a: F64, b: F64) -> F64`
- `clamp_i64(x: I64, lo: I64, hi: I64) -> I64`, `clamp_f64(x: F64, lo: F64, hi: F64) -> F64`
- `pow_i64(base: I64, exp: I64) -> I64` — binary exponentiation (returns `1` for `exp <= 0`)
- `gcd(a: I64, b: I64) -> I64` — Euclidean greatest common divisor
- `lcm(a: I64, b: I64) -> I64` — least common multiple (`0` if `gcd == 0`)

---

## `std/str`

### `@[nogc]` Inspection & Parsing

- `is_space(c: U8) -> Bool` — matches `' '`, `'\t'`, `'\n'`, `'\r'`
- `starts_with(s: String, prefix: String) -> Bool`
- `ends_with(s: String, suffix: String) -> Bool`
- `index_of(s: String, needle: String) -> Usize?` — byte offset of first match or `nil`
- `contains(s: String, needle: String) -> Bool`
- `equal_fold(a: String, b: String) -> Bool` — ASCII case-insensitive equality
- `parse_i64(s: String) -> I64?` — parses optional leading `+`/`-` and decimal digits, returning `nil` on empty or invalid input
- `parse_u64(s: String) -> U64?` — parses unsigned decimal up to `18446744073709551615`, returning `nil` on overflow or invalid input

### Allocating Transformations

- `trim(s: String) -> String` — strips leading and trailing ASCII whitespace
- `trim_right(s: String, cutset: String) -> String` — strips trailing bytes belonging to `cutset`
- `split(s: String, sep: U8) -> Array[String]` — splits on single-byte delimiter
- `fields(s: String) -> Array[String]` — splits on runs of ASCII whitespace
- `join(parts: Array[String], sep: String) -> String`
- `replace_all(s: String, old: String, rep: String) -> String`
- `repeat(s: String, count: I64) -> String`
- `to_upper(s: String) -> String` — ASCII lowercase to uppercase
- `to_lower(s: String) -> String` — ASCII uppercase to lowercase

---

## `std/path`

Cross-platform `/` and `\` path utilities:

- `@[nogc] is_sep(ch: U8) -> Bool`
- `dirname(path: String) -> String` — parent directory (`"."` if no separator, `"/"` for POSIX root)
- `basename(path: String) -> String` — final path component
- `extension(path: String) -> String` — extension including leading `.` (e.g. `".hln"`, or `""` for dotfiles/no extension)
- `stem(path: String) -> String` — basename without extension
- `join(a: String, b: String) -> String` — joins without duplicating trailing separators
- `has_ext(path: String, ext: String) -> Bool`

---

## `std/fs`

Portable 64-bit file handles, whole-file convenience helpers, metadata queries, and filesystem manipulation backed by POSIX (`open`/`pread`/`pwrite`/`lseek`/`fsync`/`ftruncate`) on Linux and Win32 (`CreateFileW`/`ReadFile`/`WriteFile`/`SetFilePointerEx`/`FlushFileBuffers`/`SetEndOfFile`) on Windows.

### Seek Constants (`@[nogc]`)

- `seek_set() -> I32` (`0`), `seek_cur() -> I32` (`1`), `seek_end() -> I32` (`2`)

### 64-Bit Streaming & Random-Access `class File`

- Openers:
  - `open_read(p: String) -> Result[File, String]`
  - `open_write(p: String) -> Result[File, String]`
  - `open_rw(p: String) -> Result[File, String]`
  - `open_create(p: String, mode: I32 = 420) -> Result[File, String]` — creates or truncates
  - `open_append(p: String, mode: I32 = 420) -> Result[File, String]`
  - `open_flags(p: String, flags: I32, mode: I32 = 420) -> Result[File, String]`
  - `from_raw_handle(h: I64, owns: Bool = true) -> File`
  - `stdin_file() -> File`, `stdout_file() -> File`, `stderr_file() -> File` (non-owning wrappers around standard handles)
- Methods on `File`:
  - `raw_handle() -> I64`, `is_pipe() -> Bool`
  - `read(buf: Slice[U8]) -> Result[Usize, String]` — reads up to `buf.len` bytes (`0` at EOF)
  - `read_full(buf: Slice[U8]) -> Result[Usize, String]` — loops until `buf` is filled or EOF
  - `read_at(buf: Slice[U8], offset: I64) -> Result[Usize, String]` — positional 64-bit read without disturbing sequential cursor
  - `read_exact_at(buf: Slice[U8], offset: I64) -> Result[Usize, String]` — errors on short read
  - `write(buf: Slice[U8]) -> Result[Usize, String]`, `write_all(buf: Slice[U8]) -> Result[Usize, String]`, `write_str(s: String) -> Result[Usize, String]`
  - `write_at(buf: Slice[U8], offset: I64) -> Result[Usize, String]`, `write_all_at(buf: Slice[U8], offset: I64) -> Result[Usize, String]`
  - `seek(offset: I64, whence: I32 = 0) -> Result[I64, String]`
  - `sync() -> Result[Bool, String]`, `size() -> Result[I64, String]`, `truncate(new_size: I64) -> Result[Bool, String]`
  - `close() -> Void` (pair with `defer f.close()`)

### Whole-File, Metadata & Directory Operations

- `read_file(path: String) -> String?`, `write_file(path: String, content: String) -> Bool`
- `read_bytes(p: String) -> Result[Array[U8], String]`, `write_bytes(p: String, data: Slice[U8]) -> Bool`
- `exists(path: String) -> Bool`, `is_file(path: String) -> Bool`, `is_dir(path: String) -> Bool`, `is_symlink(path: String) -> Bool`, `is_executable(path: String) -> Bool`
- `file_size(path: String) -> I64?`
- `enum DirEntryKind` (`file`, `dir`, `symlink`, `other`), `struct DirEntry { name: String, kind: DirEntryKind }`
- `list_dir(path: String) -> Result[Array[DirEntry], String]`, `list_names(path: String) -> Result[Array[String], String]` (lexicographically sorted)
- `mkdir(path: String) -> Bool`, `mkdir_all(dir_path: String) -> Bool`
- `remove(path: String) -> Bool`, `rmdir(p: String) -> Bool`, `remove_all(target_path: String) -> Bool`
- `rename(old_path: String, new_path: String) -> Bool`, `chmod(p: String, mode: I32) -> Bool`
- `symlink(target: String, link_path: String) -> Bool`, `readlink(p: String) -> Result[String, String]`, `realpath(p: String) -> Result[String, String]`
- `temp_dir() -> String`

---

## `std/io`

Byte buffers, in-memory readers, buffered line reading, and chunked copying:

- `class ByteBuf`:
  - `ByteBuf.new()`, `len() -> Usize`, `is_empty() -> Bool`, `clear() -> Void`
  - `write_byte(b: U8)`, `write_slice(sl: Slice[U8])`, `write_str(s: String)`, `write_zeros(count: Usize)`
  - `as_slice() -> Slice[U8]`, `to_string() -> String`
- `class SliceReader`:
  - `SliceReader.new(data: Slice[U8])`
  - `remaining() -> Usize`, `read(dst: Slice[U8]) -> Usize`, `read_at(dst: Slice[U8], offset: Usize) -> Usize`
- `class BufReader`:
  - `BufReader.new(file: File, buf_size: Usize = 4096)` (uses an off-GC `Heap.alloc_slice[U8]` buffer; pair with `defer br.close()`)
  - `refill() -> Result[Usize, String]`
  - `read(dst: Slice[U8]) -> Result[Usize, String]`
  - `read_line() -> Result[String?, String]` — reads next line stripping `\n` and trailing `\r`, returning `nil` at EOF
  - `close() -> Void`
- `copy_chunked(src: File, dst: File, chunk_size: Usize = 65536) -> Result[U64, String]` — streams `src` into `dst` using an off-GC buffer without loading the whole file into memory

---

## `std/binary`

All functions in `std/binary` are `@[nogc]` and perform explicit byte-order encoding/decoding (no unaligned pointer casts):

- Bounds-checked `Slice[U8]` helpers:
  - `get_u16_le(buf, off) -> U16`, `get_u16_be(buf, off) -> U16`
  - `get_u32_le(buf, off) -> U32`, `get_u32_be(buf, off) -> U32`
  - `get_u64_le(buf, off) -> U64`, `get_u64_be(buf, off) -> U64`
  - `put_u16_le(buf, off, val)`, `put_u16_be(buf, off, val)`
  - `put_u32_le(buf, off, val)`, `put_u32_be(buf, off, val)`
  - `put_u64_le(buf, off, val)`, `put_u64_be(buf, off, val)`
- Unchecked `Ptr[U8]` helpers:
  - `ptr_get_u16_le`, `ptr_get_u32_le`, `ptr_get_u64_le`
  - `ptr_put_u16_le`, `ptr_put_u32_le`, `ptr_put_u64_le`

---

## `std/hex`

- `encode(data: Slice[U8]) -> String` — lowercase hex string
- `encode_upper(data: Slice[U8]) -> String` — uppercase hex string
- `decode(s: String) -> Result[Array[U8], String]` — rejects odd-length or non-hex input

---

## `std/utf16`

Full UTF-8 <-> UTF-16 conversion including BMP codepoints and 4-byte Unicode surrogate pairs (for Windows APIs, GPT partition names, Joliet/UDF descriptors, and FAT long filenames):

- `encode_units(s: String, nul_term: Bool = false) -> Array[U16]`
- `encode_le(s: String) -> Array[U8]`, `encode_be(s: String) -> Array[U8]`
- `decode_units(units: Slice[U16], stop_at_nul: Bool = false) -> String`
- `decode_le(data: Slice[U8]) -> String`, `decode_be(data: Slice[U8]) -> String`

---

## `std/rand`

OS cryptographic random bytes backed by `getrandom` (with `/dev/urandom` fallback) on Linux and dynamically loaded `bcrypt.dll` `BCryptGenRandom` (with `SystemFunction036` fallback) on Windows:

- `@[nogc] fill_bytes(buf: Slice[U8]) -> Bool`
- `bytes(n: Usize) -> Result[Array[U8], String]`
- `u64() -> Result[U64, String]`
- `hex_token(num_bytes: Usize) -> Result[String, String]`

---

## `std/process`

- CLI arguments & output:
  - `argc() -> I32`, `argv(idx: I32) -> String`, `args() -> Array[String]`
  - `print(msg: String) -> Void` (writes raw bytes without trailing newline), `flush_stdout() -> Void`, `eputs(msg: String) -> Void`
  - `pid() -> I32`, `exe_path() -> String`, `exit(code: I32) -> Void`
- PATH search & shell-free subprocesses:
  - `look_path(name: String) -> String?` — searches `PATH` (handling `:` on Linux and `;` + `.exe` on Windows)
  - `run(cmd: String) -> I32` — shell execution via `hl_run_cmd`
  - `struct ProcessOutput { status: I32, stdout: String, stderr: String }`
  - `class ChildProcess` (`wait() -> Result[I32, String]`, `kill(sig: I32 = 15) -> Bool`)
  - `spawn_argv(prog: String, argv_list: Array[String]) -> Result[ChildProcess, String]`
  - `run_argv(prog: String, argv_list: Array[String]) -> Result[I32, String]`
  - `capture(prog: String, argv_list: Array[String]) -> Result[ProcessOutput, String]`
  - `class PipedProcess` (`pid: I32`, `stdin: File`, `stdout: File`, `stderr: File`, `close_pipes() -> Void`, `wait() -> Result[I32, String]`, `kill(sig: I32 = 15) -> Bool`)
  - `spawn_piped(prog: String, argv_list: Array[String]) -> Result[PipedProcess, String]` — direct argv launch with streaming stdin/stdout/stderr `File` pipes
- Async-signal-safe interrupt handling (`SIGINT`/`SIGTERM` on Linux, `SetConsoleCtrlHandler` on Windows):
  - `@[nogc] watch_interrupt() -> Void`
  - `@[nogc] interrupted() -> Bool`
  - `@[nogc] reset_interrupt() -> Void`

---

## `std/map`

### Hash Function

- `@[nogc] fnv1a(s: String) -> U64` — 64-bit FNV-1a hash over string bytes

### Open-Addressing Hash Tables

`StrIntMap`, `StrMap`, and generic `StrKeyMap[V]` are open-addressing hash tables backed by FNV-1a hashing, linear probing, tombstone deletion states (`0` empty, `1` occupied, `2` tombstone), initial capacity 16, and automatic 2x rehashing at 70% load factor:

- `class StrIntMap` — `String -> I64` (`new()`, `set(key, val)`, `get(key) -> I64?`, `has(key) -> Bool`, `remove(key) -> Bool`, `len() -> Usize`, `all_keys() -> Array[String]`)
- `class StrMap` — `String -> String` (`new()`, `set(key, val)`, `get(key) -> String?`, `has(key) -> Bool`, `remove(key) -> Bool`, `len() -> Usize`, `all_keys() -> Array[String]`)
- `class StrKeyMap[V]` — `String -> V` (`new()`, `set(key, val)`, `get(key) -> V?`, `has(key) -> Bool`, `remove(key) -> Bool`, `len() -> Usize`, `all_keys() -> Array[String]`)

### Generic Equality-Based Collections

For arbitrary `==`-comparable types without requiring a hash interface (intended for small collections — lookups and removals are `O(n)` linear scans):

- `class Map[K, V]` — parallel-array associative map (`new()`, `len() -> Usize`, `is_empty() -> Bool`, `set(key, val)`, `get(key) -> V?`, `has(key) -> Bool`, `remove(key) -> Bool`)
- `class Set[T]` — unordered unique set with swap-remove (`new()`, `len() -> Usize`, `has(val) -> Bool`, `add(val) -> Bool`, `remove(val) -> Bool`)

---

## `std/result`

```ruby
enum Result[T, E]
  ok(T)
  err(E)
end
```

- `is_ok[T, E](r: Result[T, E]) -> Bool`
- `is_err[T, E](r: Result[T, E]) -> Bool`
- `unwrap_or[T, E](r: Result[T, E], fallback: T) -> T`

Integrates directly with the postfix `?` error propagation operator. See [Generics and Interfaces](Generics-and-Interfaces.md).

---

## `std/test`

Used by `hlc test` harnesses and user test files (`*_test.hln`). Tracks global check and failure counters:

- `reset_counts() -> Void`, `fail_count() -> I64`, `check_count() -> I64`
- `fail(msg: String) -> Void`
- `assert(cond: Bool, msg: String) -> Void`
- `assert_eq[T](actual: T, expected: T, msg: String) -> Void`
- `assert_neq[T](actual: T, unexpected: T, msg: String) -> Void`
- `assert_eq_i64(actual: I64, expected: I64, msg: String) -> Void` — prints actual/expected values on failure
- `assert_eq_str(actual: String, expected: String, msg: String) -> Void` — prints actual/expected strings on failure
- `assert_eq_bool(actual: Bool, expected: Bool, msg: String) -> Void` — prints actual/expected booleans on failure

---

## `std/env`

Cross-platform environment and host identification helpers:

- `get(name: String) -> String?`
- `get_or(name: String, fallback: String) -> String`
- `set(name: String, val: String) -> Bool`
- `unset(name: String) -> Bool`
- `cwd() -> String`
- `args() -> Array[String]`
- `os_name() -> String` — `"linux"` or `"windows"`
- `arch_name() -> String` — `"x86_64"`
- `home_dir() -> String?` — checks `HOME`, then `USERPROFILE`

---

## `std/time`

Portable clocks and UTC calendar math (POSIX `clock_gettime`/`nanosleep` on Linux, `GetSystemTimeAsFileTime`/`QueryPerformanceCounter`/`Sleep` on Windows):

### `@[nogc]` Clock & Sleep Functions

- `now_ns() -> I64`, `now_ms() -> I64` — wall-clock time since Unix epoch
- `monotonic_ns() -> I64`, `monotonic_ms() -> I64` — monotonic elapsed clock
- `sleep_ms(ms: I64) -> Void` — sleeps for `ms` milliseconds (no-op if `ms <= 0`)

### `class Stopwatch`

- `Stopwatch.new()`, `elapsed_ns() -> I64`, `elapsed_ms() -> I64`, `reset() -> Void`

### UTC Calendar (`struct DateTime`)

- `struct DateTime { year: I32, month: I32, day: I32, hour: I32, minute: I32, second: I32 }`
- `@[nogc] utc_from_unix_sec(sec: I64) -> DateTime`
- `@[nogc] now_utc() -> DateTime`

---

## `std/args`

`class ArgParser` parses GNU-style long options (`--key=val`, `--key val`), short options (`-k val`), boolean flags (`--flag`, `-f`), and `--` positional terminators:

- `ArgParser.new()`
- `register_flag(name: String) -> Void` — marks `name` as a boolean flag so it does not consume the following argument
- `parse(argv: Array[String], start_idx: Usize) -> Void` — parses arguments starting at `start_idx` (typically `1` to skip `argv[0]`)
- `has_flag(name: String) -> Bool`
- `get_opt(name: String) -> String?`
- `get_opt_or(name: String, fallback: String) -> String`
- Field `positionals: Array[String]` — remaining positional arguments (and everything after `--`)

---

## `std/json`

Recursive-descent JSON parser and compact serializer built on `Result[T, String]` (numbers are stored as `F64`, and `\uXXXX` escapes currently decode ASCII codepoints):

### Data Model

```ruby
enum JsonValue
  jnull
  jbool(Bool)
  jnum(F64)
  jstr(String)
  jarr(Array[JsonValue])
  jobj(Array[JsonField])
end

class JsonField
  key: String
  val: JsonValue
  def initialize(@key: String, @val: JsonValue)
end
```

### Constructors, Parsing & Accessors

- `j_null()`, `j_bool(b)`, `j_num(n)`, `j_int(n)`, `j_str(s)`, `j_arr(xs)`, `j_obj(fields)`
- `parse(src: String) -> Result[JsonValue, String]` — parses strings (including escapes), numbers, booleans, `null`, arrays, and objects; rejects trailing garbage.
- `stringify(v: JsonValue) -> String` — emits compact JSON (rendering exact integer-valued `F64` numbers in `(-2^53, 2^53)` without decimal point).
- `escape_json_str(s: String) -> String`
- Typed extractors: `as_bool`, `as_f64`, `as_i64`, `as_str`, `as_arr`, `as_obj` (all return `T?`).
- Object field lookups: `obj_get`, `obj_get_str`, `obj_get_i64`, `obj_get_bool`.

---

## `std/net`

IPv4 literal-address TCP and UDP networking backed by the portable runtime C-ABI (`hl_net_*`: POSIX sockets with `MSG_NOSIGNAL` on Linux, Winsock2 on Windows). Does not include DNS hostname resolution, IPv6, socket timeouts, or TLS:

### TCP

- `tcp_listen(host: String, port: U16) -> Result[TcpListener, String]` — pass port `0` for an OS-assigned ephemeral port
- `tcp_connect(host: String, port: U16) -> Result[TcpStream, String]`
- `class TcpListener`:
  - `local_port() -> U16`
  - `accept() -> Result[TcpStream, String]`
  - `close() -> Void`
- `class TcpStream`:
  - `write_str(data: String) -> Result[Usize, String]` — loops `send` until all bytes are written
  - `write_bytes(data: Slice[U8]) -> Result[Usize, String]` — binary-safe slice send
  - `read_str(max_bytes: Usize) -> Result[String, String]` — reads up to `max_bytes` into a scoped arena and copies to `String`
  - `read_bytes(buf: Slice[U8]) -> Result[Usize, String]` — binary-safe slice receive
  - `close() -> Void`

### UDP

- `udp_bind(host: String, port: U16) -> Result[UdpSocket, String]`
- `class UdpSocket`:
  - `local_port() -> U16`
  - `send_to(host: String, port: U16, data: String) -> Result[Usize, String]`
  - `recv(max_bytes: Usize) -> Result[String, String]`
  - `close() -> Void`

Pair open listeners, streams, and sockets with `defer conn.close()`.

---

## `std/http`

HTTP/1.1 subset built on `std/net`, `std/json`, and `std/map` supporting custom headers, URL percent-decoded query parameters, binary payloads, concurrent multi-threaded connection handling via `accept_conn()` / `HttpConn`, and Server-Sent Events (SSE). Supports `Content-Length` framing and `Connection: close` (plus `keep-alive` SSE streams); does not include chunked transfer encoding, HTTP/2, or HTTPS/TLS.

### Request, Response & Query Helpers

- `url_decode(s: String) -> String` — decodes `+` and `%HH` sequences
- `class HttpRequest`:
  - Fields: `method: String`, `path: String`, `query: String`, `headers: StrMap`, `body: String`
  - `header(name: String) -> String?` — case-insensitive header lookup
  - `query_param(key: String) -> String?` — parses and URL-decodes query key/value pairs
- `class HttpResponse`:
  - Fields: `status: I32`, `reason: String`, `content_type: String`, `body: String`
  - `set_header(name: String, val: String) -> Void` — sets or replaces a custom response header case-insensitively while preserving order
  - `header(name: String) -> String?` — case-insensitive lookup (including `Content-Type`)
- Response builders:
  - `ok_text(body: String) -> HttpResponse`
  - `ok_json(val: JsonValue) -> HttpResponse`
  - `ok_bytes(content_type: String, data: Slice[U8]) -> HttpResponse` — binary-safe payload preserving embedded `0x00` bytes
  - `bad_request(msg: String = "bad request") -> HttpResponse`
  - `not_found(msg: String = "not found") -> HttpResponse`

### Wire Framing, Concurrent Connections & SSE

- `parse_request(raw: String) -> Result[HttpRequest, String]`
- `parse_response(raw: String) -> Result[HttpResponse, String]`
- `format_response_headers(resp: HttpResponse) -> String`, `format_response(resp: HttpResponse) -> String`
- `read_http_stream(stream: TcpStream) -> Result[String, String]`
- `class HttpConn`:
  - `read_request() -> Result[HttpRequest, String]`
  - `write_response(resp: HttpResponse) -> Result[Bool, String]`
  - `start_sse(extra_headers: StrMap? = nil) -> Result[Bool, String]` — sends `200 OK`, `Content-Type: text/event-stream`, `Cache-Control: no-cache`, `Connection: keep-alive`, and optional extra headers
  - `send_sse_event(data: String, event_name: String = "") -> Result[Bool, String]` — formats single- and multi-line SSE `data:` frames
  - `send_sse_comment(text: String = "keepalive") -> Result[Bool, String]`
  - `close() -> Void`

### Server & Client

- `http_listen(host: String = "127.0.0.1", port: U16 = 0) -> Result[HttpServer, String]`
- `class HttpServer`:
  - `local_port() -> U16`
  - `accept_conn() -> Result[HttpConn, String]` — accepts a connection to hand off to a worker thread (for concurrent requests and long-lived SSE streams)
  - `serve_one(handler: Fn(HttpRequest) -> HttpResponse) -> Result[Bool, String]` — accepts and serves one request inline
  - `close() -> Void`
- `http_request(host: String, port: U16, method: String, path: String, body: String = "", content_type: String = "text/plain", extra_headers: StrMap? = nil) -> Result[HttpResponse, String]`
- `http_get(host: String, port: U16, path: String) -> Result[HttpResponse, String]`
- `http_post_json(host: String, port: U16, path: String, payload: JsonValue) -> Result[HttpResponse, String]`

---

## `std/thread`

Threads, mutexes, and condition variables go through `hl_thread_spawn`, `hl_mutex_*`, and `hl_cond_*` (POSIX pthreads on Linux, Win32 `CreateThread`/`CRITICAL_SECTION`/`CONDITION_VARIABLE` on Windows). Spawned threads are registered with the H collector so stop-the-world collections scan their stacks safely.

### Types & Functions

- `spawn(task: Fn() -> Void) -> Thread` — keeps the task alive until `join()`
- `class Thread`: `join() -> Bool`
- `class Mutex`: `Mutex.new()`, `@[nogc] lock()`, `@[nogc] unlock()`, `@[nogc] destroy()`
- `class CondVar`: `CondVar.new()`, `@[nogc] wait(mtx: Mutex)`, `@[nogc] signal()`, `@[nogc] broadcast()`, `@[nogc] destroy()`
- `class Channel[T]` — unbounded thread-safe MPSC/MPMC queue protected by `Mutex` + `CondVar`:
  - `Channel[T].new()`, `send(val: T) -> Bool`, `recv() -> T?`, `close() -> Void`, `destroy() -> Void`

---

## `std/sync`

Zero-GC (`@[nogc]`) hardware atomic value wrappers, memory ordering constants, fences, CPU pause hint, and TTAS `SpinLock` built directly on `Ptr[T].atomic_*` and `Atomic.*` intrinsics.

### Ordering Constants & Fences

- `const ord_monotonic = 0`, `ord_acquire = 1`, `ord_release = 2`, `ord_acq_rel = 3`, `ord_seq_cst = 4`
- `@[nogc] fence_acquire()`, `fence_release()`, `fence_acq_rel()`, `fence_seq_cst()`, `cpu_pause()`

### Atomic Structs & `SpinLock`

- `@[repr(C)] struct AtomicI32`, `AtomicU32`, `AtomicI64`, `AtomicU64`, `AtomicUsize`:
  - `new(v)` / `zero()`, `mut def load()`, `load_acquire()`, `load_monotonic()`, `mut def store(v)`, `store_release(v)`, `mut def swap(v)`, `mut def fetch_add(delta)`, `mut def fetch_sub(delta)`, `mut def fetch_and(mask)` / `fetch_or(mask)` / `fetch_xor(mask)`, `mut def cas(expected, desired) -> Bool`, `mut def cmpxchg(expected, desired)`
- `@[repr(C)] struct AtomicBool` (backed by 1-byte `U8` storage so LLVM atomic loads/stores stay byte-sized): `new(v: U8)`, `mut def load() -> Bool`, `load_acquire() -> Bool`, `mut def store(v: Bool)`, `mut def swap(v: Bool) -> Bool`, `mut def cas(expected: Bool, desired: Bool) -> Bool`
- `@[repr(C)] struct SpinLock`: `SpinLock.zero()`, `@[nogc] mut def try_lock() -> Bool`, `@[nogc] mut def lock()`, `@[nogc] mut def unlock()`

---

## `std/ffi`

Runtime shared-library loading (`DynLib`) backed by `runtime/hl_ffi.c` (`dlopen`/`dlsym`/`dlclose`/`dlerror` on POSIX; `LoadLibraryA`/`GetModuleHandleA`/`GetProcAddress`/`FreeLibrary`/`FormatMessageA` on Windows, using ANSI paths on Windows rather than wide UTF-16 paths).

### Functions & `DynLib`

- `const rtld_now = 0`, `rtld_lazy = 1`, `rtld_global = 2`
- `@[nogc] open_cstr(path: Ptr[U8], flags: I32 = 0) -> DynLib?`, `@[nogc] open_self() -> DynLib?`, `@[nogc] last_error_cstr() -> Ptr[U8]` (usable under `--no-gc`)
- `open(path: String, flags: I32 = 0) -> DynLib?`, `last_error() -> String`
- `struct DynLib`:
  - `@[nogc] sym_cstr(name: Ptr[U8]) -> Ptr[Void]?`, `sym(name: String) -> Ptr[Void]?` (combine with `.as_fn[@[nogc] @[callconv("...")] Fn(...) -> R]()` or `.as_ptr[T]()`)
  - `@[nogc] close() -> Bool`

---

## `std/hash/crc32`, `std/hash/adler32`, `std/hash/sha1`, & `std/hash/sha256`

Pure-H checksum and cryptographic digest modules (no OpenSSL or zlib dependency):

- **`std/hash/crc32`:** IEEE 802.3 CRC-32 (`0xEDB88320`) — `@[nogc] init() -> U32`, `@[nogc] update(crc: U32, buf: Slice[U8]) -> U32`, `@[nogc] final(crc: U32) -> U32`, `@[nogc] sum(buf: Slice[U8]) -> U32`.
- **`std/hash/adler32`:** RFC 1950 Adler-32 (`65521` modulus) — `@[nogc] init() -> U32`, `@[nogc] update(adler: U32, buf: Slice[U8]) -> U32`, `@[nogc] sum(buf: Slice[U8]) -> U32`.
- **`std/hash/sha1`:** FIPS 180-4 SHA-1 — streaming `class Sha1` (`Sha1.new()`, `update(data: Slice[U8])`, `finish() -> StaticArray[U8, 20]`, `hex_digest() -> String`), one-shot `sum_hex(data: Slice[U8]) -> String`, and zero-allocation `@[nogc] digest(data: Slice[U8]) -> StaticArray[U8, 20]`.
- **`std/hash/sha256`:** FIPS 180-4 SHA-256 — streaming `class Sha256` (`Sha256.new()`, `update(data: Slice[U8])`, `finish() -> StaticArray[U8, 32]`, `hex_digest() -> String`), one-shot `sum_hex(data: Slice[U8]) -> String`, and zero-allocation `@[nogc] digest(data: Slice[U8]) -> StaticArray[U8, 32]`.

---

## `std/compress/flate`, `std/compress/gzip`, `std/compress/bzip2`, & `std/compress/zip`

Pure-H archive and compression codecs (zero `libz` or `libbz2` link dependency):

- **`std/compress/flate`:** RFC 1951 raw DEFLATE decompressor (stored, fixed Huffman, and dynamic Huffman blocks: `inflate(src: Slice[U8]) -> Result[Array[U8], String]`) and LZ77 + fixed-Huffman compressor (`deflate(src: Slice[U8]) -> Array[U8]`; emits stored blocks or fixed Huffman codes, not dynamic-tree encoding).
- **`std/compress/gzip`:** RFC 1952 multi-member gzip decompressor verifying CRC-32 and `ISIZE` (`decompress(src: Slice[U8]) -> Result[Array[U8], String]`) and single-member gzip compressor (`compress(src: Slice[U8]) -> Array[U8]`).
- **`std/compress/bzip2`:** Pure-H `BZh1`–`BZh9` multi-stream decompressor (Huffman + MTF + inverse Burrows-Wheeler Transform + RLE1 + block/combined CRC verification: `decompress(src: Slice[U8]) -> Result[Array[U8], String]`; decompression only, no bzip2 encoder).
- **`std/compress/zip`:** Pure-H ZIP reader and writer (`open_bytes(data: Slice[U8]) -> Result[ZipArchive, String]`, `ZipArchive.find_entry(name)`, `ZipArchive.read_entry_bytes(entry)` supporting methods `0` Store and `8` Deflate — ZIP64 and encrypted entries are rejected — plus `class ZipWriter` with `add_stored`, `add_deflated`, and `finish() -> Array[U8]`).

---

Next: [Foreign Interop](Foreign-Interop.md)
