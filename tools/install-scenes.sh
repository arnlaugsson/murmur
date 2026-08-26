#!/usr/bin/env bash
# Copy prepped scene loops into murmur's cache, so playback works before any
# hosting exists. Expects files named after Scene.filename (isle-of-wight.m4a,
# sao-paulo.m4a, indianapolis.m4a).
#
#   tools/install-scenes.sh [source-dir]     # default: tools/scratch
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-tools/scratch}"
BUNDLE_ID="$(grep -m1 -oE 'PRODUCT_BUNDLE_IDENTIFIER = [^;]+' murmur.xcodeproj/project.pbxproj \
  | sed 's/.*= //')"
CACHE="$HOME/Library/Containers/$BUNDLE_ID/Data/Library/Application Support/Scenes"
mkdir -p "$CACHE"

shopt -s nullglob 2>/dev/null || setopt null_glob 2>/dev/null || true
found=0
for f in "$SRC"/*.m4a; do
  cp "$f" "$CACHE/$(basename "$f")"
  printf '  %-22s %s\n' "$(basename "$f")" "$(du -h "$f" | cut -f1)"
  found=$((found + 1))
done
[ "$found" -gt 0 ] || { echo "no .m4a files in $SRC" >&2; exit 66; }
echo "installed $found into $CACHE"
