#!/usr/bin/env sh
# Cold-start build of the H compiler, standalone H runtime, and pure-H tools
# from bootstrap/hlc_seed.c (with LLVM 19+) or bootstrap/hlc_seed_nollvm.c
# (NO_LLVM=1 or when llvm-config is absent, using only a C11 compiler).
# Zero Zig and zero Boehm libgc required.
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/build}"
CC="${CC:-gcc}"
NO_LLVM="${NO_LLVM:-0}"

for arg in "$@"; do
  case "$arg" in
    --no-llvm) NO_LLVM=1 ;;
  esac
done

LLVM_CFG=""
if [ "$NO_LLVM" != "1" ]; then
  for cand in llvm-config-23 llvm-config-22 llvm-config-21 llvm-config-20 llvm-config-19 llvm-config; do
    if command -v "$cand" >/dev/null 2>&1; then
      LLVM_CFG="$cand"
      break
    fi
  done
  if [ -z "$LLVM_CFG" ]; then
    echo "note: llvm-config not found; falling back to NO_LLVM=1 (C/Zig backends)" >&2
    NO_LLVM=1
  fi
fi

LLVM_FLAGS=""
if [ "$NO_LLVM" != "1" ]; then
  LLVM_VER="$("$LLVM_CFG" --version | cut -d. -f1)"
  LLVM_LIBDIR="$("$LLVM_CFG" --libdir)"
  LLVM_FLAGS="-lLLVM-$LLVM_VER"
  if [ -e "/usr/lib/x86_64-linux-gnu/libLLVM-$LLVM_VER.so" ] || [ -e "/usr/lib/aarch64-linux-gnu/libLLVM-$LLVM_VER.so" ]; then
    :
  else
    case "$LLVM_LIBDIR" in
      /usr/lib|/usr/lib64|/usr/lib/x86_64-linux-gnu|/usr/lib/aarch64-linux-gnu) ;;
      *) LLVM_FLAGS="-L$LLVM_LIBDIR -Wl,-rpath,$LLVM_LIBDIR $LLVM_FLAGS" ;;
    esac
  fi
fi

mkdir -p "$OUT_DIR/seed" "$OUT_DIR/bin" "$OUT_DIR/lib"
cd "$REPO_ROOT"

if [ "$NO_LLVM" = "1" ]; then
  echo "=== 1. Compiling zero-LLVM C cold-start seed ($CC) ==="
  "$CC" -std=c11 -O1 -Iruntime \
    bootstrap/hlc_seed_nollvm.c runtime/hl_runtime.c runtime/hl_os.c runtime/hl_ffi.c runtime/hl_tls.c \
    -lm -lpthread -ldl \
    -o "$OUT_DIR/seed/hlc-seed"

  echo "=== 2. Building standalone runtime (no-LLVM mode) ==="
  if command -v zig >/dev/null 2>&1; then
    "$OUT_DIR/seed/hlc-seed" --backend zig -c runtime/hl_gc.hln -o "$OUT_DIR/lib/hl_gc.o"
    "$OUT_DIR/seed/hlc-seed" --backend zig -c runtime/hl_runtime.hln -o "$OUT_DIR/lib/hl_runtime_core.o"
    RT_CORE_OBJS="$OUT_DIR/lib/hl_gc.o $OUT_DIR/lib/hl_runtime_core.o"
  else
    "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_runtime.c -o "$OUT_DIR/lib/hl_runtime_core.o"
    RT_CORE_OBJS="$OUT_DIR/lib/hl_runtime_core.o"
  fi
  "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_os.c -o "$OUT_DIR/lib/hl_os.o"
  "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_tls.c -o "$OUT_DIR/lib/hl_tls.o"
  "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_ffi.c -o "$OUT_DIR/lib/hl_ffi.o"
  "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_nogc_rt.c -o "$OUT_DIR/lib/hl_nogc_rt.o"
  "$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_hostfxr.c -o "$OUT_DIR/lib/hl_hostfxr.o"
  # shellcheck disable=SC2086
  "$CC" -r -nostdlib \
    $RT_CORE_OBJS "$OUT_DIR/lib/hl_os.o" "$OUT_DIR/lib/hl_tls.o" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_hostfxr.o" \
    -o "$OUT_DIR/lib/libhl_runtime_h.o"
  rm -f "$OUT_DIR/lib/libhl_runtime_nogc.a"
  ar rcs "$OUT_DIR/lib/libhl_runtime_nogc.a" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_nogc_rt.o"
  rm -f "$OUT_DIR/lib/hl_gc.o" "$OUT_DIR/lib/hl_runtime_core.o" "$OUT_DIR/lib/hl_os.o" "$OUT_DIR/lib/hl_tls.o" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_nogc_rt.o" "$OUT_DIR/lib/hl_hostfxr.o"

  echo "=== 3. Building self-hosted zero-LLVM compiler (C/Zig backends) ==="
  "$OUT_DIR/seed/hlc-seed" --cfg no_llvm --backend c compiler/ --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hlc"

  echo "=== 4. Verifying zero-LLVM self-hosting and C snapshot reproducibility ==="
  "$OUT_DIR/bin/hlc" --cfg no_llvm --backend c compiler/ --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/seed/hlc2"
  cmp "$OUT_DIR/bin/hlc" "$OUT_DIR/seed/hlc2"
  rm -f "$OUT_DIR/seed/hlc2"
  "$OUT_DIR/bin/hlc" --cfg no_llvm --emit-c compiler/ -o "$OUT_DIR/seed/hlc_seed_nollvm_check.c"
  cmp bootstrap/hlc_seed_nollvm.c "$OUT_DIR/seed/hlc_seed_nollvm_check.c"
  rm -f "$OUT_DIR/seed/hlc_seed_nollvm_check.c"

  if ldd "$OUT_DIR/bin/hlc" | grep -qi 'libLLVM'; then
    echo "error: zero-LLVM hlc unexpectedly links libLLVM" >&2
    exit 1
  fi
  if ldd "$OUT_DIR/bin/hlc" | grep -q 'libgc\.so'; then
    echo "error: zero-LLVM hlc unexpectedly links libgc.so" >&2
    exit 1
  fi

  echo "Cold-start zero-LLVM bootstrap complete (zero LLVM, zero libgc): $OUT_DIR/bin/hlc"
  exit 0
fi

echo "=== 1. Compiling C cold-start seed ($CC) ==="
# shellcheck disable=SC2086
"$CC" -std=c11 -O1 -Iruntime \
  bootstrap/hlc_seed.c runtime/hl_runtime.c runtime/hl_os.c runtime/hl_ffi.c runtime/hl_tls.c \
  $LLVM_FLAGS -lm -lpthread -ldl \
  -o "$OUT_DIR/seed/hlc-seed"

echo "=== 2. Building standalone H GC + H runtime + POSIX OS + TLS + FFI + hostfxr bridge ==="
"$OUT_DIR/seed/hlc-seed" -O3 -c runtime/hl_gc.hln -o "$OUT_DIR/lib/hl_gc.o"
"$OUT_DIR/seed/hlc-seed" -O3 -c runtime/hl_runtime.hln -o "$OUT_DIR/lib/hl_runtime_core.o"
"$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_os.c -o "$OUT_DIR/lib/hl_os.o"
"$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_tls.c -o "$OUT_DIR/lib/hl_tls.o"
"$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_ffi.c -o "$OUT_DIR/lib/hl_ffi.o"
"$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_nogc_rt.c -o "$OUT_DIR/lib/hl_nogc_rt.o"
"$CC" -std=c11 -O2 -Wall -Wextra -Werror -fPIC -Iruntime -c runtime/hl_hostfxr.c -o "$OUT_DIR/lib/hl_hostfxr.o"
"$CC" -r -nostdlib \
  "$OUT_DIR/lib/hl_gc.o" "$OUT_DIR/lib/hl_runtime_core.o" "$OUT_DIR/lib/hl_os.o" "$OUT_DIR/lib/hl_tls.o" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_hostfxr.o" \
  -o "$OUT_DIR/lib/libhl_runtime_h.o"
rm -f "$OUT_DIR/lib/libhl_runtime_nogc.a"
ar rcs "$OUT_DIR/lib/libhl_runtime_nogc.a" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_nogc_rt.o"
rm -f "$OUT_DIR/lib/hl_gc.o" "$OUT_DIR/lib/hl_runtime_core.o" "$OUT_DIR/lib/hl_os.o" "$OUT_DIR/lib/hl_tls.o" "$OUT_DIR/lib/hl_ffi.o" "$OUT_DIR/lib/hl_nogc_rt.o" "$OUT_DIR/lib/hl_hostfxr.o"

echo "=== 3. Building self-hosted compiler ($LLVM_FLAGS) ==="
# shellcheck disable=SC2086
"$OUT_DIR/seed/hlc-seed" compiler/ --runtime "$OUT_DIR/lib/libhl_runtime_h.o" $LLVM_FLAGS -o "$OUT_DIR/bin/hlc"

echo "=== 4. Verifying two-stage fixed-point and C snapshot reproducibility ==="
# shellcheck disable=SC2086
"$OUT_DIR/bin/hlc" compiler/ --runtime "$OUT_DIR/lib/libhl_runtime_h.o" $LLVM_FLAGS -o "$OUT_DIR/seed/hlc2"
# shellcheck disable=SC2086
"$OUT_DIR/seed/hlc2" compiler/ --runtime "$OUT_DIR/lib/libhl_runtime_h.o" $LLVM_FLAGS -o "$OUT_DIR/seed/hlc3"
cmp "$OUT_DIR/bin/hlc" "$OUT_DIR/seed/hlc2"
cmp "$OUT_DIR/seed/hlc2" "$OUT_DIR/seed/hlc3"
rm -f "$OUT_DIR/seed/hlc2" "$OUT_DIR/seed/hlc3"

"$OUT_DIR/bin/hlc" --emit-c compiler/ -o "$OUT_DIR/seed/hlc_seed_check.c"
cmp bootstrap/hlc_seed.c "$OUT_DIR/seed/hlc_seed_check.c"
rm -f "$OUT_DIR/seed/hlc_seed_check.c"

echo "=== 5. Building pure-H developer tools and apps ==="
"$OUT_DIR/bin/hlc" tools/hlfmt.hln --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hlfmt"
"$OUT_DIR/bin/hlc" tools/hl_lsp.hln --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hl-lsp"
"$OUT_DIR/bin/hlc" tools/hlpkg.hln --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hlpkg"
"$OUT_DIR/bin/hlc" tools/hl_bindgen_cpp.hln --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hl-bindgen-cpp"
"$OUT_DIR/bin/hlc" tools/hl_bindgen_dotnet.hln --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hl-bindgen-dotnet"
"$OUT_DIR/bin/hlc" build apps/hlcheck --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hlcheck"
"$OUT_DIR/bin/hlc" build apps/hlrun --runtime "$OUT_DIR/lib/libhl_runtime_h.o" -o "$OUT_DIR/bin/hlrun"

for bin in "$OUT_DIR/bin/hlc" "$OUT_DIR/bin/hlfmt" "$OUT_DIR/bin/hl-lsp" "$OUT_DIR/bin/hlpkg" "$OUT_DIR/bin/hl-bindgen-cpp" "$OUT_DIR/bin/hl-bindgen-dotnet" "$OUT_DIR/bin/hlcheck" "$OUT_DIR/bin/hlrun"; do
  if ldd "$bin" | grep -q 'libgc\.so'; then
    echo "error: $bin unexpectedly links libgc.so" >&2
    exit 1
  fi
done
for bin in "$OUT_DIR/bin/hlfmt" "$OUT_DIR/bin/hl-lsp" "$OUT_DIR/bin/hlpkg" "$OUT_DIR/bin/hl-bindgen-cpp" "$OUT_DIR/bin/hl-bindgen-dotnet" "$OUT_DIR/bin/hlcheck" "$OUT_DIR/bin/hlrun"; do
  if ldd "$bin" | grep -qi 'libLLVM'; then
    echo "error: $bin unexpectedly links libLLVM" >&2
    exit 1
  fi
done

echo "Cold-start C bootstrap complete (zero Zig, zero libgc): $OUT_DIR/bin/{hlc,hlfmt,hl-lsp,hlpkg,hl-bindgen-cpp,hl-bindgen-dotnet,hlcheck,hlrun}"
