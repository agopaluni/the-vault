#!/bin/bash
# Build whisper.cpp (pinned) as universal static libraries for The Vault.
# Output: ThirdParty/whisper/{include,lib}. Safe to re-run; skips when built.
#
# whisper.cpp is MIT-licensed (Copyright (c) 2023-2026 The ggml authors);
# see ThirdParty/whisper/LICENSE after building.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="v1.9.6"
SRC="ThirdParty/whisper.cpp"
OUT="ThirdParty/whisper"
STAMP="$OUT/.built-$VERSION"

if [ -f "$STAMP" ]; then echo "whisper.cpp $VERSION already built."; exit 0; fi
command -v cmake >/dev/null || { echo "error: cmake is required (brew install cmake)." >&2; exit 1; }

if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp.git "$SRC"
fi
( cd "$SRC" && test "$(git describe --tags --exact-match)" = "$VERSION" ) || {
  echo "error: $SRC is not at $VERSION" >&2; exit 1; }

BUILD="$SRC/build-vault"
rm -rf "$BUILD"
cmake -S "$SRC" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=Apple \
  -DGGML_OPENMP=OFF \
  -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
  -DWHISPER_COREML=OFF >/dev/null
cmake --build "$BUILD" --config Release -j "$(sysctl -n hw.ncpu)" >/dev/null

rm -rf "$OUT"; mkdir -p "$OUT/lib" "$OUT/include"
find "$BUILD" -name '*.a' -exec cp {} "$OUT/lib/" \;
cp "$SRC/include/whisper.h" "$OUT/include/"
cp "$SRC"/ggml/include/*.h "$OUT/include/"
cp "$SRC/LICENSE" "$OUT/LICENSE"
cat > "$OUT/include/module.modulemap" <<'MAP'
module Whisper [system] {
  header "whisper.h"
  link "c++"
  export *
}
MAP
touch "$STAMP"
echo "Built whisper.cpp $VERSION:"; ls "$OUT/lib"
for lib in "$OUT"/lib/*.a; do lipo -info "$lib"; done
