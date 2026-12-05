#!/usr/bin/env sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
HLC="${HLC:-$REPO_ROOT/zig-out/bin/hlc-pure}"
RT="${RT:-$REPO_ROOT/zig-out/lib/libhl_runtime_h.o}"

echo "=== Compiling benchmarks (-O3) ==="
"$HLC" -O3 "$SCRIPT_DIR/sieve.hl" --runtime "$RT" -o /tmp/hl_bench_sieve_h
gcc -O3 "$SCRIPT_DIR/sieve.c" -o /tmp/hl_bench_sieve_c

"$HLC" -O3 "$SCRIPT_DIR/nbody.hl" --runtime "$RT" -o /tmp/hl_bench_nbody_h
gcc -O3 "$SCRIPT_DIR/nbody.c" -lm -o /tmp/hl_bench_nbody_c

"$HLC" -O3 "$SCRIPT_DIR/json_bench.hl" --runtime "$RT" -o /tmp/hl_bench_json_h

echo ""
echo "=== Running Sieve of Eratosthenes (N = 10,000,000) ==="
/tmp/hl_bench_sieve_h
/tmp/hl_bench_sieve_c
if command -v ruby >/dev/null 2>&1; then
  ruby "$SCRIPT_DIR/sieve.rb"
fi

echo ""
echo "=== Running N-Body Simulation (2,000,000 steps) ==="
/tmp/hl_bench_nbody_h
/tmp/hl_bench_nbody_c

echo ""
echo "=== Running JSON Parse + Stringify (20,000 iterations) ==="
/tmp/hl_bench_json_h

rm -f /tmp/hl_bench_sieve_h /tmp/hl_bench_sieve_c /tmp/hl_bench_nbody_h /tmp/hl_bench_nbody_c /tmp/hl_bench_json_h
