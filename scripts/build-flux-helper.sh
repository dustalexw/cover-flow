#!/bin/bash
# Builds the optional FLUX.2 scene painter helper (Flux2CLI from
# VincentGourbin/flux-2-swift-mlx, MIT) from pinned source into
# .build/vendor/flux2-helper. build.command copies it into the app as
# Contents/Resources/Flux2. It needs Swift 6.3+ (Xcode 26 or later) and an
# Apple silicon Mac; otherwise this exits 0 without building, and the app
# simply doesn't offer FLUX.2 painting. Model weights are not bundled: the app
# downloads them (about 4.5 GB) the first time a scene is painted.
set -euo pipefail
cd "$(dirname "$0")/.."
VENDOR="$PWD/.build/vendor"
REPO="https://github.com/VincentGourbin/flux-2-swift-mlx.git"
TAG="v3.2.0"
COMMIT="c67e1e811187f50469aa8763d1406c51585b63c5"
SRC="$VENDOR/flux2-src"
DERIVED="$VENDOR/flux2-derived"
OUT="$VENDOR/flux2-helper"

if [ -f "$OUT/.complete" ] && [ "$(cat "$OUT/.complete")" = "$COMMIT" ]; then
  echo "FLUX.2 helper already built ($TAG)."
  exit 0
fi
if [ "$(uname -m)" != "arm64" ]; then
  echo "Skipping FLUX.2 helper: needs Apple silicon."
  exit 0
fi
SWIFT_VERSION=$(xcrun swift --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' | head -1)
read -r MAJOR MINOR <<< "${SWIFT_VERSION:-0 0}"
if [ "$MAJOR" -lt 6 ] || { [ "$MAJOR" -eq 6 ] && [ "$MINOR" -lt 3 ]; }; then
  echo "Skipping FLUX.2 helper: needs Swift 6.3+ (Xcode 26 or later); found ${MAJOR}.${MINOR}."
  exit 0
fi

rm -rf "$OUT"
if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone --quiet "$REPO" "$SRC"
fi
git -C "$SRC" fetch --quiet --depth 1 origin "refs/tags/$TAG:refs/tags/$TAG" || true
git -C "$SRC" checkout --quiet --force "$COMMIT"
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$COMMIT" ]; then
  echo "FLUX.2 helper source is not at the pinned commit $COMMIT." >&2
  exit 1
fi

# mlx-swift's Metal kernels only build through xcodebuild, not `swift build`.
(cd "$SRC" && xcodebuild -scheme Flux2CLI -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
  -skipMacroValidation -skipPackagePluginValidation build)

PRODUCTS="$DERIVED/Build/Products/Release"
if [ ! -x "$PRODUCTS/Flux2CLI" ]; then
  echo "Flux2CLI was not produced in $PRODUCTS." >&2
  exit 1
fi
mkdir -p "$OUT"
cp "$PRODUCTS/Flux2CLI" "$OUT/"
# SwiftPM resource bundles (mlx's Metal library, tokenizer data) sit beside the tool.
for bundle in "$PRODUCTS"/*.bundle; do
  [ -e "$bundle" ] && ditto "$bundle" "$OUT/$(basename "$bundle")"
done
# mlx also looks for its kernels as mlx.metallib next to the executable.
METALLIB=$(find "$PRODUCTS" -name "*.metallib" -print -quit)
if [ -n "$METALLIB" ]; then
  cp "$METALLIB" "$OUT/mlx.metallib"
else
  echo "Warning: no .metallib found in $PRODUCTS; FLUX.2 may not run." >&2
fi
cp "$SRC/LICENSE" "$OUT/LICENSE-flux-2-swift-mlx.txt" 2>/dev/null || true
"$OUT/Flux2CLI" --version >/dev/null 2>&1 || { echo "The built Flux2CLI doesn't run." >&2; exit 1; }
echo "$COMMIT" > "$OUT/.complete"
echo "Built FLUX.2 helper $TAG."
