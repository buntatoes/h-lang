#!/usr/bin/env sh
set -eu

PREFIX="${PREFIX:-$HOME/.local}"
NO_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --no-build) NO_BUILD=1 ;;
    --prefix=*) PREFIX="${arg#--prefix=}" ;;
    -h|--help)
      echo "Usage: ./scripts/install.sh [--prefix=<dir>] [--no-build]"
      echo "Default prefix: \$HOME/.local"
      exit 0
      ;;
  esac
done

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"

if [ "$NO_BUILD" -eq 0 ]; then
  if [ ! -x "$REPO_ROOT/build/bin/hlc" ] || [ ! -x "$REPO_ROOT/build/bin/hlfmt" ] || [ ! -x "$REPO_ROOT/build/bin/hl-lsp" ] || [ ! -x "$REPO_ROOT/build/bin/hl-bindgen-cpp" ] || [ ! -x "$REPO_ROOT/build/bin/hl-bindgen-dotnet" ] || [ ! -x "$REPO_ROOT/build/bin/hlcheck" ] || [ ! -x "$REPO_ROOT/build/bin/hlrun" ]; then
    echo "Building self-hosted H compiler, runtime, and tools from C bootstrap..."
    (cd "$REPO_ROOT" && ./scripts/bootstrap.sh)
  fi
fi

mkdir -p "$PREFIX/bin" "$PREFIX/share/h/std/interop"

cp "$REPO_ROOT/build/bin/hlc" "$PREFIX/bin/hlc"
cp "$REPO_ROOT/build/bin/hlfmt" "$PREFIX/bin/hlfmt"
cp "$REPO_ROOT/build/bin/hl-lsp" "$PREFIX/bin/hl-lsp"
cp "$REPO_ROOT/build/bin/hl-bindgen-cpp" "$PREFIX/bin/hl-bindgen-cpp"
cp "$REPO_ROOT/build/bin/hl-bindgen-dotnet" "$PREFIX/bin/hl-bindgen-dotnet"
cp "$REPO_ROOT/build/bin/hlcheck" "$PREFIX/bin/hlcheck"
cp "$REPO_ROOT/build/bin/hlrun" "$PREFIX/bin/hlrun"
chmod +x "$PREFIX/bin/hlc" "$PREFIX/bin/hlfmt" "$PREFIX/bin/hl-lsp" "$PREFIX/bin/hl-bindgen-cpp" "$PREFIX/bin/hl-bindgen-dotnet" "$PREFIX/bin/hlcheck" "$PREFIX/bin/hlrun"

cp "$REPO_ROOT/build/lib/libhl_runtime_h.o" "$PREFIX/share/h/libhl_runtime_h.o"
cp "$REPO_ROOT"/std/*.hl "$PREFIX/share/h/std/"
cp "$REPO_ROOT"/std/interop/*.hl "$PREFIX/share/h/std/interop/"

echo "Installed H toolchain to $PREFIX:"
echo "  Binaries : $PREFIX/bin/{hlc,hlfmt,hl-lsp,hl-bindgen-cpp,hl-bindgen-dotnet,hlcheck,hlrun}"
echo "  Stdlib   : $PREFIX/share/h/std/"
echo "  Runtime  : $PREFIX/share/h/libhl_runtime_h.o"
echo ""
echo "Ensure $PREFIX/bin is in your PATH, then run: hlc run <file.hl>"
