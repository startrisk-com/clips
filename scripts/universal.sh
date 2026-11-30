#!/usr/bin/env bash
# Builds a release PerduraClips binary for Apple Silicon and Intel and joins them with lipo.
# Prints the universal binary's path on the last line.
# (One `swift build --arch arm64 --arch x86_64` hands off to the Xcode build system, which
# fails on this package on newer Xcodes, so each architecture is built on its own.)
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=".build/universal"
mkdir -p "$OUT"
parts=()
for arch in arm64 x86_64; do
  triple="$arch-apple-macosx13.0"
  swift build -c release --triple "$triple" >&2
  parts+=("$(swift build -c release --triple "$triple" --show-bin-path)/PerduraClips")
done
lipo -create "${parts[@]}" -output "$OUT/PerduraClips"
lipo -info "$OUT/PerduraClips" >&2
echo "$OUT/PerduraClips"
