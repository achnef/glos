#!/usr/bin/env bash
# Builds llama.cpp's llama-server as one static binary and puts it where Tauri expects
# the sidecar: src-tauri/binaries/llama-server-<target-triple>. Run once before `npm run tauri dev`.
set -euo pipefail
LLAMA_TAG="${LLAMA_TAG:-b12930}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TRIPLE="$(rustc -vV | sed -n 's/^host: //p')"
OUT="$ROOT/src-tauri/binaries/llama-server-$TRIPLE"
if [ -f "$OUT" ]; then echo "llama-server already built: $OUT"; exit 0; fi
mkdir -p "$ROOT/src-tauri/binaries"
WORK="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/glos-llama-$LLAMA_TAG"
[ -d "$WORK/.git" ] || git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp "$WORK"
cmake -S "$WORK" -B "$WORK/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_CURL=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DGGML_NATIVE=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
cmake --build "$WORK/build" --config Release --target llama-server -j "$(sysctl -n hw.ncpu 2>/dev/null || nproc)"
cp "$WORK/build/bin/llama-server" "$OUT"
chmod +x "$OUT"
echo "built $OUT"
