#!/usr/bin/env bash
# Build and launch murmur from the terminal — no Xcode needed.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${CONFIG:-Release}"
DERIVED="build"

echo "Building murmur ($CONFIG)…"
xcodebuild \
  -project murmur.xcodeproj \
  -scheme murmur \
  -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  -quiet

APP="$DERIVED/Build/Products/$CONFIG/murmur.app"

# A stale copy holds the menu bar item and the audio device — replace it. Wait for
# it to actually go: `open` right after `pkill` races the old process's exit and
# fails with LSOpenURLsWithCompletionHandler error -600.
if pkill -x murmur 2>/dev/null; then
  for _ in $(seq 1 30); do
    pgrep -x murmur >/dev/null || break
    sleep 0.1
  done
fi

echo "Launching $APP"
open "$APP"
