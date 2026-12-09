#!/usr/bin/env bash
# Isolated z-css vs lexbor harness. Does not participate in `zig build`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CACHE="$ROOT/bench/vs_lexbor/.cache"
LEXBOR_SRC="$CACHE/lexbor"
LEXBOR_BUILD="$CACHE/lexbor-build"
LEXBOR_TAG="${LEXBOR_TAG:-v2.6.0}"
ITERS="${ITERS:-20}"
DUMP="/tmp/zcss_bench_500k.css"
CC="${CC:-gcc}"

mkdir -p "$CACHE"

echo "== z-css ReleaseFast =="
(
  cd "$ROOT"
  zig build -Doptimize=ReleaseFast
  zig build bench -- --dump "$DUMP"
)

ZCSS_A="$ROOT/zig-out/lib/libzcss.a"
if [[ ! -f "$ZCSS_A" ]]; then
  echo "missing $ZCSS_A" >&2
  exit 1
fi

echo
echo "== lexbor ${LEXBOR_TAG} =="
if [[ ! -d "$LEXBOR_SRC/.git" ]]; then
  rm -rf "$LEXBOR_SRC"
  git clone --depth 1 --branch "$LEXBOR_TAG" https://github.com/lexbor/lexbor.git "$LEXBOR_SRC"
fi
LEXBOR_COMMIT="$(git -C "$LEXBOR_SRC" rev-parse HEAD)"
LEXBOR_DESCRIBE="$(git -C "$LEXBOR_SRC" describe --tags --always)"

if [[ ! -f "$LEXBOR_BUILD/liblexbor_static.a" ]]; then
  cmake -S "$LEXBOR_SRC" -B "$LEXBOR_BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="-O3 -DNDEBUG" \
    -DLEXBOR_OPTIMIZATION_LEVEL="-O3" \
    -DLEXBOR_BUILD_SHARED=OFF \
    -DLEXBOR_BUILD_STATIC=ON \
    -DLEXBOR_BUILD_TESTS=OFF \
    -DLEXBOR_BUILD_EXAMPLES=OFF \
    -DLEXBOR_BUILD_UTILS=OFF \
    -DLEXBOR_INSTALL_HEADERS=OFF
  cmake --build "$LEXBOR_BUILD" -j"$(nproc)" --target lexbor_static
fi
if [[ ! -f "$LEXBOR_BUILD/liblexbor_static.a" ]]; then
  echo "missing $LEXBOR_BUILD/liblexbor_static.a" >&2
  find "$LEXBOR_BUILD" -name '*lexbor*static*' -print >&2 || true
  exit 1
fi

echo
echo "== compile harness (-O3 -DNDEBUG -Wall -Wextra -Werror) =="
"$CC" --version | head -n 1
echo "lexbor: ${LEXBOR_DESCRIBE} (${LEXBOR_COMMIT})"
"$CC" -O3 -DNDEBUG -Wall -Wextra -Werror \
  -I"$ROOT/include" \
  -I"$LEXBOR_SRC/source" \
  -DLEXBOR_STATIC \
  "$ROOT/bench/vs_lexbor/main.c" \
  "$ZCSS_A" \
  "$LEXBOR_BUILD/liblexbor_static.a" \
  -lm -lpthread \
  -o "$CACHE/vs_lexbor"

echo
echo "== run =="
"$CACHE/vs_lexbor" --iters "$ITERS" \
  --realworld "$ROOT/fixtures/realworld.css" \
  --gen500k "$DUMP"
