#!/usr/bin/env sh
# Comprehensive Zig-free verification suite for H:
# fixed-point C snapshot reproducibility, zero-libgc/zero-libLLVM checks,
# all pure-H test suites, all examples, hlcheck/hlrun, negative SPEC checks,
# multi-module visibility/ambiguity checks, and C++/D/ObjC/.NET interop.
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$REPO_ROOT/build}"
HLC="${HLC:-$BUILD_DIR/bin/hlc}"
RT="${RT:-$BUILD_DIR/lib/libhl_runtime_h.o}"

if [ ! -x "$HLC" ] || [ ! -f "$RT" ]; then
  echo "error: missing $HLC or $RT (run ./scripts/bootstrap.sh first)" >&2
  exit 1
fi

LLVM_CFG=""
for cand in llvm-config-23 llvm-config-22 llvm-config-21 llvm-config-20 llvm-config-19 llvm-config; do
  if command -v "$cand" >/dev/null 2>&1; then
    LLVM_CFG="$cand"
    break
  fi
done
if [ -z "$LLVM_CFG" ]; then
  echo "error: llvm-config not found" >&2
  exit 1
fi
LLVM_VER="$("$LLVM_CFG" --version | cut -d. -f1)"
LLVM_LIBDIR="$("$LLVM_CFG" --libdir)"
LLVM_FLAGS="-lLLVM-$LLVM_VER"
case "$LLVM_LIBDIR" in
  /usr/lib|/usr/lib64|/usr/lib/x86_64-linux-gnu|/usr/lib/aarch64-linux-gnu) ;;
  *) LLVM_FLAGS="-L$LLVM_LIBDIR -Wl,-rpath,$LLVM_LIBDIR $LLVM_FLAGS" ;;
esac

TMP_DIR="$(mktemp -d /tmp/hl_test_all.XXXXXX)"
trap 'rm -rf "$TMP_DIR"; rm -f "$REPO_ROOT/examples/cpp_interop/counter_bind.hl" "$REPO_ROOT/examples/cpp_real_header/ledger_bind.hl" "$REPO_ROOT/examples/dotnet_bindgen/dotnet_gen_bind.hl"' EXIT

cd "$REPO_ROOT"

echo "=== 1. C snapshot reproducibility & --emit-c scope diagnostic ==="
"$HLC" --emit-c compiler/ -o "$TMP_DIR/hlc_seed_check.c"
cmp bootstrap/hlc_seed.c "$TMP_DIR/hlc_seed_check.c"

cat << 'EOF' > "$TMP_DIR/unsupported_emit_c.hl"
def main() -> I32
  for i in 0..3
    _ = i
  end
  0
end
EOF
if "$HLC" --emit-c "$TMP_DIR/unsupported_emit_c.hl" -o "$TMP_DIR/unsupported.c" 2>"$TMP_DIR/unsupported.err"; then
  echo "FAIL: expected --emit-c to reject unsupported 'for' loop" >&2
  exit 1
fi
if ! grep -q -- "--emit-c does not support" "$TMP_DIR/unsupported.err"; then
  echo "FAIL: missing clear --emit-c diagnostic:" >&2
  cat "$TMP_DIR/unsupported.err" >&2
  exit 1
fi

echo "=== 2. Shared library audit (zero libgc.so, zero libLLVM on tools/apps) ==="
for bin in "$BUILD_DIR/bin/hlc" "$BUILD_DIR/bin/hlfmt" "$BUILD_DIR/bin/hl-lsp" "$BUILD_DIR/bin/hl-bindgen-cpp" "$BUILD_DIR/bin/hl-bindgen-dotnet" "$BUILD_DIR/bin/hlcheck" "$BUILD_DIR/bin/hlrun"; do
  if ldd "$bin" | grep -q 'libgc\.so'; then
    echo "FAIL: $bin links libgc.so" >&2
    exit 1
  fi
done
for bin in "$BUILD_DIR/bin/hlfmt" "$BUILD_DIR/bin/hl-lsp" "$BUILD_DIR/bin/hl-bindgen-cpp" "$BUILD_DIR/bin/hl-bindgen-dotnet" "$BUILD_DIR/bin/hlcheck" "$BUILD_DIR/bin/hlrun"; do
  if ldd "$bin" | grep -qi 'libLLVM'; then
    echo "FAIL: $bin links libLLVM" >&2
    exit 1
  fi
done

echo "=== 3. Pure-H unit & runtime test suites ==="
"$HLC" test tests/ --runtime "$RT"
"$HLC" test apps/hlcheck/ --runtime "$RT"
"$HLC" test apps/hlrun/ --runtime "$RT"

echo "=== 4. Example programs ==="
run_example() {
  file="$1"
  expected="$2"
  actual="$("$HLC" run --runtime "$RT" "$file")"
  if [ "$actual" != "$expected" ]; then
    echo "FAIL example: $file" >&2
    echo "  expected: $expected" >&2
    echo "  actual  : $actual" >&2
    exit 1
  fi
}

run_example "examples/hello.hl" "Hello from H! 6 * 7 = 42"
run_example "examples/vec2.hl" "a . b = 22"
run_example "examples/control_flow.hl" "$(printf 'chained=25\nfound=8\nfallback=-1, resolved_flag=false')"
run_example "examples/arena_printf.hl" "packet id=7 score=98.5"
run_example "examples/chaining_fn.hl" "total=100, in_bounds=true"
run_example "examples/classes_safe_nav.hl" "active=Lin:115, missing=none, mentor=Ada, none=no-mentor, fast=42"
run_example "examples/collections.hl" "$(printf 'nogc sum=120 slice=world len=5\narr_sum=19, last=5, empty_pop=-99, sub=H!')"
run_example "examples/blocks_closures.hl" "fast=139, add7_twice=24, closure_sum=18"
run_example "examples/enum_match.hl" "c=2 same=true id(score) int(42) op(plus) bits=17"
run_example "examples/modules/main.hl" "manhattan=7, a=20, b=100, ref=60, acc=120"
run_example "examples/stdlib_demo.hl" "math=1024,12,9 str=alpha|beta|gamma,-42,-1 path=main.hl map=24,120,-1 fs=h-std-ok"
run_example "examples/http_json_api.hl" "$(printf 'GET /health -> 200 {"status":"ok","lang":"H"}\nPOST /double -> 200 {"input":21,"result":42}\nGET /missing -> 404 route /missing not found')"

# shellcheck disable=SC2086
ir_out="$("$HLC" run --runtime "$RT" examples/llvm_c_ir.hl $LLVM_FLAGS)"
case "$ir_out" in
  *"define i64 @add(i64 %0, i64 %1)"*) ;;
  *) echo "FAIL: examples/llvm_c_ir.hl unexpected IR" >&2; exit 1 ;;
esac
echo "  13 examples passed"

echo "=== 5. Non-compiler H applications (hlcheck & hlrun) ==="
hc_ok="$("$BUILD_DIR/bin/hlcheck" apps/hlcheck)"
case "$hc_ok" in
  *"0 issue(s)"*) ;;
  *) echo "FAIL: hlcheck apps/hlcheck: $hc_ok" >&2; exit 1 ;;
esac

printf '{"broken": [1, 2}' > "$TMP_DIR/bad.json"
set +e
hc_bad="$("$BUILD_DIR/bin/hlcheck" --json "$TMP_DIR/bad.json")"
hc_rc=$?
set -e
if [ "$hc_rc" -ne 1 ]; then
  echo "FAIL: expected exit 1 from hlcheck on bad.json, got $hc_rc" >&2
  exit 1
fi
case "$hc_bad" in
  *'"ok":false'*'missing-final-newline'*'invalid-json'*) ;;
  *) echo "FAIL: unexpected bad.json output: $hc_bad" >&2; exit 1 ;;
esac

hr_out="$("$BUILD_DIR/bin/hlrun" --capture --json "$BUILD_DIR/bin" hlcheck -- apps/hlrun)"
case "$hr_out" in
  *'"status":0'*'0 issue(s)'*) ;;
  *) echo "FAIL: hlrun capture: $hr_out" >&2; exit 1 ;;
esac

"$BUILD_DIR/bin/hlrun" "$BUILD_DIR/bin" hlcheck -- compiler/ std/ tools/ apps/hlcheck/ apps/hlrun/ examples/ tests/

echo "=== 6. Negative SPEC.md enforcement checks (30 cases) ==="
check_reject() {
  needle="$1"
  src="$2"
  printf '%s\n' "$src" > "$TMP_DIR/neg.hl"
  if "$HLC" "$TMP_DIR/neg.hl" --runtime "$RT" -o "$TMP_DIR/neg_bin" 2>"$TMP_DIR/neg.err"; then
    echo "FAIL: expected rejection ($needle) for:" >&2
    printf '%s\n' "$src" >&2
    exit 1
  fi
  if ! grep -Fq -- "$needle" "$TMP_DIR/neg.err"; then
    echo "FAIL: missing needle '$needle' in stderr:" >&2
    cat "$TMP_DIR/neg.err" >&2
    exit 1
  fi
}

check_reject "@[nogc]" "@[nogc]
def main() -> I32
  x = 5
  s = \"x=#{x}\"
  0
end"
check_reject "non-nullable Bool" "def main() -> I32
  f: Bool? = false
  if f
    return 1
  end
  0
end"
check_reject "non-nullable Bool" "def main() -> I32
  f: Bool? = false
  b = f || true
  0
end"
check_reject "non-exhaustive" "enum D
  a
  b
end
def f(d: D) -> I64
  match d
  when .a
    1
  end
end
def main() -> I32
  0
end"
check_reject "duplicate" "enum D
  a
  b
end
def f(d: D) -> I64
  match d
  when .a
    1
  when .a
    2
  when .b
    3
  end
end
def main() -> I32
  0
end"
check_reject "immutable" "def main() -> I32
  const x = 1
  x = 2
  0
end"
check_reject "mut def" "struct C
  n: I64
  def bump() -> Void
    @n += 1
  end
end
def main() -> I32
  0
end"
check_reject "immutable" "struct C
  n: I64
  mut def bump() -> Void
    @n += 1
  end
end
def main() -> I32
  const c = C.new(0)
  c.bump()
  0
end"
check_reject "temporary" "struct C
  n: I64
  mut def bump() -> Void
    @n += 1
  end
end
def main() -> I32
  C.new(0).bump()
  0
end"
check_reject "loop" "def main() -> I32
  break
  0
end"
check_reject "loop" "def main() -> I32
  next
  0
end"
check_reject "Ptr[Void]" "def bad(p: Ptr[Void]) -> Void
  _ = p.*
end
def main() -> I32
  0
end"
check_reject "nullable" "def main() -> I32
  x = 1
  y = x ?? 2
  0
end"
check_reject "nullable" "def main() -> I32
  x = 1
  y = x&.to_i32
  0
end"
check_reject "immutable" "const g_lim = 10
def main() -> I32
  g_lim = 20
  0
end"
check_reject "type mismatch" "g_bad: I64 = \"nope\"
def main() -> I32
  0
end"
check_reject "missing return" "def broken(x: I64) -> String
  if x > 0
    return \"pos\"
  end
end
def main() -> I32
  0
end"
check_reject "missing return" "def main() -> I32
  cb = fn(x: I64) -> I64 do
    if x > 0
      return x
    end
  end
  _ = cb(1)
  0
end"
check_reject "non-exhaustive" "def pick(x: I64) -> String
  match x
  when 1
    \"one\"
  end
end
def main() -> I32
  0
end"
check_reject "wrong argument count" "def add_req(a: I64, b: I64, c: I64 = 1) -> I64
  a + b + c
end
def main() -> I32
  _ = 10.add_req
  0
end"
check_reject "wrong number of arguments to Fn callback" "struct S
  cb: Fn(I64, I64) -> I64
end
def add2(a: I64, b: I64) -> I64
  a + b
end
def main() -> I32
  s = S.new(&add2)
  _ = s.cb(1)
  0
end"
check_reject "immutable" "struct Inner
  n: I64
  mut def bump() -> Void
    @n += 1
  end
end
struct Outer
  inner: Inner
end
def main() -> I32
  const o = Outer.new(Inner.new(0))
  o.inner.bump()
  0
end"
check_reject "temporary" "struct Inner
  n: I64
  mut def bump() -> Void
    @n += 1
  end
end
struct Outer
  inner: Inner
end
def mk() -> Outer
  Outer.new(Inner.new(0))
end
def main() -> I32
  mk().inner.bump()
  0
end"
check_reject "temporary" "struct Inner
  n: I64
end
struct Outer
  inner: Inner
end
def mk() -> Outer
  Outer.new(Inner.new(0))
end
def main() -> I32
  mk().inner.n = 5
  0
end"
check_reject "Ptr[Void]" "def bad(p: Ptr[Void]) -> Void
  p.* = 1
end
def main() -> I32
  0
end"
check_reject "unsupported type in string interpolation" "struct Pt
  x: I64
end
def main() -> I32
  p = Pt.new(1)
  _ = \"pt=#{p}\"
  0
end"
check_reject "wrong number of arguments passed to 'yield'" "def gen_two() -> Void
  yield 1, 2
end
def main() -> I32
  gen_two() do |x|
    _ = x
  end
  0
end"
check_reject "type mismatch" "def gen_str() -> Void
  yield \"hello\"
end
def main() -> I32
  gen_str() do |x|
    y: I64 = x
    _ = y
  end
  0
end"
check_reject "wrong number of block parameters for 'each'" "def main() -> I32
  xs = [1, 2, 3]
  xs.each do |a, b|
    _ = a
    _ = b
  end
  0
end"
check_reject "'times' block accepts at most 1 parameter" "def main() -> I32
  3.times do |a, b|
    _ = a
    _ = b
  end
  0
end"
echo "  30 negative SPEC cases passed"

echo "=== 7. Multi-module visibility & ambiguity checks ==="
cat << 'EOF' > "$TMP_DIR/mod_leaf.hl"
struct SecretBox
  val: I64
end
EOF
cat << 'EOF' > "$TMP_DIR/mod_mid.hl"
import mod_leaf
def open_secret() -> SecretBox
  SecretBox.new(77)
end
EOF
cat << 'EOF' > "$TMP_DIR/mod_dup1.hl"
struct SharedCfg
  port: I64
end
interface Measurable
  def measure() -> I64
end
EOF
cat << 'EOF' > "$TMP_DIR/mod_dup2.hl"
struct SharedCfg
  port: I64
end
interface Measurable
  def measure() -> I64
end
EOF

cat << 'EOF' > "$TMP_DIR/mod_pos.hl"
import mod_mid
def main() -> I32
  b = mod_mid.open_secret()
  puts("#{b.val}")
  0
end
EOF
mpos="$("$HLC" run --runtime "$RT" "$TMP_DIR/mod_pos.hl")"
if [ "$mpos" != "77" ]; then
  echo "FAIL: multi-module positive test got '$mpos'" >&2
  exit 1
fi

check_reject "unknown type 'SecretBox'" "import mod_mid
def main() -> I32
  x: SecretBox = mod_mid.open_secret()
  _ = x
  0
end"
check_reject "ambiguous type 'SharedCfg'" "import mod_dup1
import mod_dup2
def take(c: SharedCfg) -> I64
  c.port
end
def main() -> I32
  0
end"
check_reject "ambiguous interface 'Measurable'" "import mod_dup1
import mod_dup2
struct Item < Measurable
  n: I64
  def measure() -> I64
    @n
  end
end
def main() -> I32
  0
end"
echo "  multi-module checks passed"

# Binary Embed.bytes check (embedded NUL bytes + PNG magic) & missing-file compile error
printf '\211PNG\r\n\032\n\000\000\000\r\377\000B' > "$TMP_DIR/embed_bin.dat"
cat << 'EOF' > "$TMP_DIR/embed_bin_test.hl"
def main() -> I32
  b = Embed.bytes("embed_bin.dat")
  if b.len != 15
    puts("bad_len=#{b.len}")
    return 1
  end
  if b[0] != 0x89 or b[1] != 'P' or b[8] != 0 or b[12] != 0xFF or b[13] != 0 or b[14] != 0x42
    puts("bad_bytes")
    return 1
  end
  puts("embed_bin_ok=#{b.len}")
  0
end
EOF
eb_out="$("$HLC" run --runtime "$RT" "$TMP_DIR/embed_bin_test.hl")"
if [ "$eb_out" != "embed_bin_ok=15" ]; then
  echo "FAIL: binary Embed.bytes got '$eb_out'" >&2
  exit 1
fi
check_reject "Embed.bytes: file not found" "def main() -> I32
  _ = Embed.bytes(\"does_not_exist_12345.bin\")
  0
end"
echo "  binary Embed.bytes checks passed"

echo "=== 8. Native & managed interop bridges ==="
"$BUILD_DIR/bin/hl-bindgen-cpp" examples/cpp_interop/counter.hpp \
  --out-cpp "$TMP_DIR/counter_shim.cpp" \
  --out-hl examples/cpp_interop/counter_bind.hl
g++ -std=c++17 -O2 -I. -c "$TMP_DIR/counter_shim.cpp" -o "$TMP_DIR/counter_shim.o"
cpp_out="$("$HLC" run --runtime "$RT" examples/cpp_interop/main.hl "$TMP_DIR/counter_shim.o" -lstdc++)"
if [ "$cpp_out" != "cpp v1=15 v2=42 err=negative delta not allowed after=42 reset=0 clamp=100,0" ]; then
  echo "FAIL: C++ interop got '$cpp_out'" >&2
  exit 1
fi
echo "  C++ interop passed"

# Real-header C++17 interop (namespace, class, overloads, enum class, std::string, exceptions)
"$BUILD_DIR/bin/hl-bindgen-cpp" examples/cpp_real_header/ledger.hpp \
  --out-cpp "$TMP_DIR/ledger_shim.cpp" \
  --out-hl examples/cpp_real_header/ledger_bind.hl
g++ -std=c++17 -Wall -Wextra -Werror -O2 -I. -c "$TMP_DIR/ledger_shim.cpp" -o "$TMP_DIR/ledger_shim.o"
ledger_out="$("$HLC" run --runtime "$RT" examples/cpp_real_header/main.hl "$TMP_DIR/ledger_shim.o" -lstdc++)"
if [ "$ledger_out" != "ledger a:Ada=25 b:Grace=120(rent) b1=150 b2=120 kind=withdraw tag=tx:fee err=insufficient funds after=120" ]; then
  echo "FAIL: C++ real-header interop got '$ledger_out'" >&2
  exit 1
fi
echo "  C++ real-header interop passed (namespace, class, overload, enum class, std::string)"

# MSVC ABI (--abi msvc --dll) bindgen regression check (LLP64 types, __declspec/__cdecl stripping, HL_CPP_API, catch (...))
cat << 'EOF' > "$TMP_DIR/msvc_sample.hpp"
#pragma once
// @hl-instantiate win_id<long>
template <typename T>
T __cdecl win_id(T x) { return x; }

class __declspec(dllexport) WinCalc {
public:
  __declspec(dllexport) WinCalc(long init);
  long __cdecl scale(unsigned long factor, __int64 bias);
  unsigned __int64 __stdcall total() const;
};
EOF
"$BUILD_DIR/bin/hl-bindgen-cpp" "$TMP_DIR/msvc_sample.hpp" --abi msvc --dll \
  --out-cpp "$TMP_DIR/msvc_shim.cpp" \
  --out-hl "$TMP_DIR/msvc_bind.hl"
grep -Fq 'HL_CPP_API' "$TMP_DIR/msvc_shim.cpp"
grep -Fq '#define HL_CPP_DLL 1' "$TMP_DIR/msvc_shim.cpp"
grep -Fq '__declspec(dllexport)' "$TMP_DIR/msvc_shim.cpp"
grep -Fq 'catch (...)' "$TMP_DIR/msvc_shim.cpp"
grep -Fq 'def c_WinCalc_new(init: I32) -> Ptr[Void]' "$TMP_DIR/msvc_bind.hl"
grep -Fq 'def c_WinCalc_scale(self_ptr: Ptr[Void], factor: U32, bias: I64) -> I32' "$TMP_DIR/msvc_bind.hl"
grep -Fq 'def c_WinCalc_total(self_ptr: Ptr[Void]) -> U64' "$TMP_DIR/msvc_bind.hl"
grep -Fq 'def win_id_i32(x: I32) -> I32 = "win_id_i32"' "$TMP_DIR/msvc_bind.hl"
echo "  MSVC hl-bindgen-cpp (--abi msvc --dll) check passed"

if command -v ldc2 >/dev/null 2>&1; then
  ldc2 -c -O2 -relocation-model=pic examples/d_interop/greeter.d -of="$TMP_DIR/d_greeter.o"
  d_out="$("$HLC" run --runtime "$RT" examples/d_interop/main.hl "$TMP_DIR/d_greeter.o" -lphobos2-ldc-shared -ldruntime-ldc-shared)"
  if [ "$d_out" != "d_interop bal=200 summary=Ada:200" ]; then
    echo "FAIL: D interop got '$d_out'" >&2
    exit 1
  fi
  echo "  D interop passed"
fi

if printf 'int main(void){return 0;}\n' | gcc -x c - -lobjc -o "$TMP_DIR/probe_objc" >/dev/null 2>&1; then
  objc_out="$("$HLC" run --runtime "$RT" examples/objc_interop/main.hl -lobjc)"
  if [ "$objc_out" != "objc class=HlObjcCounter v1=42 v2=42" ]; then
    echo "FAIL: Objective-C interop got '$objc_out'" >&2
    exit 1
  fi
  echo "  Objective-C interop passed"
fi

if command -v dotnet >/dev/null 2>&1 \
  && ls -d /usr/share/dotnet/packs/Microsoft.NETCore.App.Ref/10.*/ref/net10.0 >/dev/null 2>&1 \
  && ls -d /usr/share/dotnet/sdk/10.*/Roslyn/bincore/csc.dll >/dev/null 2>&1; then
  mkdir -p "$TMP_DIR/dotnet"
  REF="$(ls -d /usr/share/dotnet/packs/Microsoft.NETCore.App.Ref/10.*/ref/net10.0 | head -n 1)"
  SDK="$(ls -d /usr/share/dotnet/sdk/10.* | head -n 1)"
  for d in "$REF"/*.dll; do echo "-r:$d"; done > "$TMP_DIR/dotnet/refs.rsp"
  dotnet "$SDK/Roslyn/bincore/csc.dll" -nologo -target:library -out:"$TMP_DIR/dotnet/CSharpLib.dll" "@$TMP_DIR/dotnet/refs.rsp" examples/dotnet_interop/CSharpLib.cs
  dotnet "$SDK/FSharp/fsc.dll" --nologo --target:library --targetprofile:netcore --noframework -o:"$TMP_DIR/dotnet/FSharpBridge.dll" "@$TMP_DIR/dotnet/refs.rsp" -r:"$SDK/FSharp/FSharp.Core.dll" examples/dotnet_interop/FSharpBridge.fs
  cp "$SDK/FSharp/FSharp.Core.dll" "$TMP_DIR/dotnet/"
  "$HLC" examples/dotnet_interop/main.hl --runtime "$RT" -o "$TMP_DIR/dotnet/dotnet_demo"
  dn_out="$("$TMP_DIR/dotnet/dotnet_demo" examples/dotnet_interop/hl_dotnet.runtimeconfig.json "$TMP_DIR/dotnet/CSharpLib.dll" "$TMP_DIR/dotnet/FSharpBridge.dll")"
  if [ "$dn_out" != "dotnet cs=42,fib=55 fs=Rect(5x8):40,Circle(4):48" ]; then
    echo "FAIL: .NET interop got '$dn_out'" >&2
    exit 1
  fi
  echo "  .NET C#/F# interop passed (dynamic hostfxr, zero -lhostfxr)"

  # Generated C# & F# bindings from JSON spec (including two-way F# union mapping)
  mkdir -p "$TMP_DIR/dotnet_gen"
  "$BUILD_DIR/bin/hl-bindgen-dotnet" examples/dotnet_bindgen/bindings.json \
    --out-cs "$TMP_DIR/dotnet_gen/GeneratedExports.cs" \
    --out-fs "$TMP_DIR/dotnet_gen/GeneratedBridge.fs" \
    --out-hl examples/dotnet_bindgen/dotnet_gen_bind.hl
  dotnet "$SDK/Roslyn/bincore/csc.dll" -nologo -target:library -out:"$TMP_DIR/dotnet_gen/CSharpDomain.dll" "@$TMP_DIR/dotnet/refs.rsp" \
    examples/dotnet_bindgen/CSharpDomain.cs "$TMP_DIR/dotnet_gen/GeneratedExports.cs"
  dotnet "$SDK/FSharp/fsc.dll" --nologo --target:library --targetprofile:netcore --noframework -o:"$TMP_DIR/dotnet_gen/FSharpDomain.dll" "@$TMP_DIR/dotnet/refs.rsp" \
    -r:"$SDK/FSharp/FSharp.Core.dll" examples/dotnet_bindgen/FSharpDomain.fs "$TMP_DIR/dotnet_gen/GeneratedBridge.fs"
  cp "$SDK/FSharp/FSharp.Core.dll" "$TMP_DIR/dotnet_gen/"
  "$HLC" examples/dotnet_bindgen/main.hl --runtime "$RT" -o "$TMP_DIR/dotnet_gen/dotnet_bindgen_demo"
  dng_out="$("$TMP_DIR/dotnet_gen/dotnet_bindgen_demo" examples/dotnet_interop/hl_dotnet.runtimeconfig.json "$TMP_DIR/dotnet_gen/CSharpDomain.dll" "$TMP_DIR/dotnet_gen/FSharpDomain.dll")"
  if [ "$dng_out" != "gen_dotnet cs=42,fib=55,even=true,chk=105 fs=Rect(10x16):160,Circle(4):48,Point:0" ]; then
    echo "FAIL: generated .NET C#/F# bindgen got '$dng_out'" >&2
    exit 1
  fi
  echo "  .NET C#/F# JSON bindgen passed (generated C# exports + two-way F# union)"
fi

echo "=== 9. Systems ABI, --no-gc libraries, inline/external asm, and negative typecheck gates ==="
ver_out="$("$HLC" --version)"
if [ "$ver_out" != "hlc 0.2.0" ]; then
  echo "FAIL: expected 'hlc 0.2.0' from --version, got '$ver_out'" >&2
  exit 1
fi

# Negative compile-time rejection gates (including String? == String bug fix, static_assert, bitcast, --no-gc, atomics)
check_reject "cannot apply binary operator to nullable 'T?'" "def main() -> I32
  s: String? = \"abc\"
  if s == \"abc\"
    return 1
  end
  0
end"

check_reject "static_assert failed: bad packed size" "@[packed]
struct P5
  a: U8
  b: U32
end
static_assert(sizeof[P5]() == 8, \"bad packed size\")
def main() -> I32
  0
end"

check_reject "bitcast size mismatch" "def main() -> I32
  _ = bitcast[U64](1.to_u32)
  0
end"

check_reject "unsupported memory ordering" "def main() -> I32
  x: I64 = 1
  p = &x
  _ = p.atomic_load(2)
  0
end"

cat << 'EOF' > "$TMP_DIR/bad_nogc.hl"
def main() -> I32
  xs = [1, 2, 3]
  xs.len.to_i32
end
EOF
if "$HLC" --no-gc "$TMP_DIR/bad_nogc.hl" -o "$TMP_DIR/bad_nogc" >/dev/null 2>&1; then
  echo "FAIL: --no-gc accepted GC array literal" >&2
  exit 1
fi
echo "  negative systems/typecheck checks passed"

# External assembly file (.s) + --no-gc --static-lib (.a) + --no-gc --shared (.so) + global_asm + naked + .rodata COM vtable + C ms_abi harness
cat << 'EOF' > "$TMP_DIR/ext_helper.s"
.text
.globl hl_ext_asm_mul_add
hl_ext_asm_mul_add:
  imulq %rsi, %rdi
  addq %rdx, %rdi
  movq %rdi, %rax
  retq
EOF

cat << 'EOF' > "$TMP_DIR/hsys_lib.hl"
import "std/sync" as sync
import "std/hash/sha256" as sha256

global_asm(".text\n.globl hl_gasm_sub\nhl_gasm_sub:\n  movq %rdi, %rax\n  subq %rsi, %rax\n  retq\n")

extern "C" def hl_ext_asm_mul_add(a: I64, b: I64, c: I64) -> I64 = "hl_ext_asm_mul_add"
extern "C" def hl_gasm_sub(a: I64, b: I64) -> I64 = "hl_gasm_sub"
extern "C" g_c_scale: I64 = "g_c_scale"

@[repr(C)]
struct HsysComVtbl
  eval_win64: @[nogc] @[callconv("win64")] Fn(I64, I64, I64, I64, I64, I64) -> I64
  hash_first_byte: @[nogc] Fn(Ptr[U8], Usize) -> U8
end

@[export("hl_win64_calc")]
@[callconv("win64")]
def win64_calc(a: I64, b: I64, c: I64, d: I64, e: I64, f: I64) -> I64
  base = hl_ext_asm_mul_add(a, b, c) + hl_gasm_sub(d, e)
  base + f * g_c_scale
end

@[export("hl_naked_triple")]
@[callconv("naked")]
def naked_triple(x: I64) -> I64
  asm("leaq (%rdi, %rdi, 2), %rax\nretq")
end

def sha256_head(ptr: Ptr[U8], len: Usize) -> U8
  # Construct Slice[U8] over caller buffer via arena copy for pure nogc test
  if len == 0
    return 0xe3
  end
  tmp = StaticArray[U8, 3].zero()
  tmp[0] = ptr[0]
  tmp[1] = ptr[1]
  tmp[2] = ptr[2]
  d = sha256.digest(tmp.as_slice)
  d[0]
end

@[export("hl_hsys_vtbl")]
const g_vtbl: HsysComVtbl = HsysComVtbl.new(&win64_calc, &sha256_head)

@[export("hl_hsys_lut")]
const g_lut: StaticArray[U32, 4] = [0x11111111, 0x22222222, 0x33333333, 0x44444444]

@[export("hl_hsys_counter")]
g_counter: AtomicI64 = AtomicI64.zero()

@[export("hl_hsys_bump")]
def bump_counter(delta: I64) -> I64
  g_counter.fetch_add(delta) + delta
end
EOF

"$HLC" --no-gc --static-lib "$TMP_DIR/hsys_lib.hl" "$TMP_DIR/ext_helper.s" -o "$TMP_DIR/libhsys.a"
"$HLC" --no-gc --shared "$TMP_DIR/hsys_lib.hl" "$TMP_DIR/ext_helper.s" -o "$TMP_DIR/libhsys.so"

if nm "$TMP_DIR/libhsys.a" | grep -Eq 'hl_gc_|libgc'; then
  echo "FAIL: --no-gc static archive unexpectedly references GC symbols" >&2
  nm "$TMP_DIR/libhsys.a" >&2
  exit 1
fi
if nm -D "$TMP_DIR/libhsys.so" | grep -Eq 'hl_gc_|libgc'; then
  echo "FAIL: --no-gc shared library unexpectedly references GC symbols" >&2
  nm -D "$TMP_DIR/libhsys.so" >&2
  exit 1
fi
"$HLC" --no-gc --emit-llvm "$TMP_DIR/hsys_lib.hl" > "$TMP_DIR/hsys_lib.ll"
grep -Fq '@hl_hsys_vtbl = constant' "$TMP_DIR/hsys_lib.ll"
if grep -Fq 'llvm.global_ctors' "$TMP_DIR/hsys_lib.ll"; then
  echo "FAIL: constant vtable unexpectedly emitted runtime global_ctors" >&2
  exit 1
fi
if ! nm "$TMP_DIR/libhsys.so" | grep -Eq ' R hl_hsys_lut$'; then
  echo "FAIL: expected hl_hsys_lut in .rodata ('R')" >&2
  nm "$TMP_DIR/libhsys.so" | grep hl_hsys_lut >&2 || true
  exit 1
fi
if ! objdump -t "$TMP_DIR/libhsys.so" | grep 'hl_hsys_vtbl' | grep -Eq '\.data\.rel\.ro|\.rodata'; then
  echo "FAIL: expected hl_hsys_vtbl in .data.rel.ro or .rodata" >&2
  objdump -t "$TMP_DIR/libhsys.so" | grep hl_hsys_vtbl >&2 || true
  exit 1
fi

cat << 'EOF' > "$TMP_DIR/c_host.c"
#include <stdint.h>
#include <stdio.h>

int64_t g_c_scale = 100;

typedef int64_t (__attribute__((ms_abi)) *Win64CalcFn)(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
typedef uint8_t (*HashFirstFn)(const uint8_t *, size_t);

typedef struct HsysComVtbl {
    Win64CalcFn eval_win64;
    HashFirstFn hash_first_byte;
} HsysComVtbl;

extern int64_t __attribute__((ms_abi)) hl_win64_calc(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
extern int64_t hl_naked_triple(int64_t);
extern int64_t hl_hsys_bump(int64_t);
extern const HsysComVtbl hl_hsys_vtbl;

int main(void) {
    int64_t v1 = hl_win64_calc(3, 4, 5, 20, 6, 7); /* (3*4+5) + (20-6) + 7*100 = 17 + 14 + 700 = 731 */
    int64_t v2 = hl_hsys_vtbl.eval_win64(2, 5, 1, 10, 3, 4); /* 11 + 7 + 400 = 418 */
    uint8_t h0 = hl_hsys_vtbl.hash_first_byte((const uint8_t *)"abc", 3); /* 0xba */
    int64_t tr = hl_naked_triple(14); /* 42 */
    int64_t c1 = hl_hsys_bump(10);
    int64_t c2 = hl_hsys_bump(32);
    printf("c_host v1=%lld v2=%lld h0=%02x tr=%lld c=%lld,%lld\n",
        (long long)v1, (long long)v2, (unsigned)h0, (long long)tr, (long long)c1, (long long)c2);
    return 0;
}
EOF

gcc -std=c11 -O2 -Wall -Wextra -Werror "$TMP_DIR/c_host.c" "$TMP_DIR/libhsys.a" -o "$TMP_DIR/c_host_static"
st_out="$("$TMP_DIR/c_host_static")"
if [ "$st_out" != "c_host v1=731 v2=418 h0=ba tr=42 c=10,42" ]; then
  echo "FAIL: C static-lib host got '$st_out'" >&2
  exit 1
fi

# Pure --no-gc loader using raw argc/argv directly without GC String!
cat << 'EOF' > "$TMP_DIR/nogc_ffi_loader.hl"
import "std/ffi" as ffi

extern "C" def hl_argc() -> I32 = "hl_argc"
extern "C" def hl_argv(idx: I32) -> Ptr[U8] = "hl_argv"

@[export("g_c_scale")]
g_c_scale: I64 = 10

def main() -> I32
  if hl_argc() < 2
    return 2
  end
  lib_opt = ffi.open_cstr(hl_argv(1), ffi.rtld_now)
  if lib_opt == nil
    return 3
  end
  if lib_opt != nil
    lib = lib_opt
    fn_p = lib.sym_cstr("hl_win64_calc")
    nk_p = lib.sym_cstr("hl_naked_triple")
    if fn_p == nil or nk_p == nil
      return 4
    end
    if fn_p != nil and nk_p != nil
      calc = fn_p.as_fn[@[nogc] @[callconv("win64")] Fn(I64, I64, I64, I64, I64, I64) -> I64]()
      trip = nk_p.as_fn[@[nogc] Fn(I64) -> I64]()
      r1 = calc(3, 4, 5, 20, 6, 7)
      r2 = trip(14)
      _ = lib.close()
      if r1 == 101 and r2 == 42
        puts("nogc_ffi_ok")
        return 0
      end
    end
  end
  1
end
EOF
# Re-link libhsys.so with -Wl,--export-dynamic on loader so g_c_scale resolves from host executable
"$HLC" --no-gc "$TMP_DIR/nogc_ffi_loader.hl" -Wl,--export-dynamic -o "$TMP_DIR/nogc_ffi_loader"
if nm "$TMP_DIR/nogc_ffi_loader" | grep -Eq 'hl_gc_|libgc'; then
  echo "FAIL: --no-gc executable unexpectedly references GC symbols" >&2
  exit 1
fi
ldr_out="$("$TMP_DIR/nogc_ffi_loader" "$TMP_DIR/libhsys.so")"
if [ "$ldr_out" != "nogc_ffi_ok" ]; then
  echo "FAIL: --no-gc std/ffi loader got '$ldr_out'" >&2
  exit 1
fi
echo "  --no-gc static-lib (.a), shared (.so), .rodata COM vtable, win64 ABI, naked/global/external asm, and std/ffi passed"

echo "All verification suites passed (zero Zig, zero libgc)."
