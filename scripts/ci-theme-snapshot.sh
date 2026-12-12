#!/bin/bash
# Build the app for the iOS Simulator, launch Market Overview, and check that
# the canvas is navy (not system black). Writes fx-snap/market.png.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p fx-snap

pick_udid() {
  local line udid
  # 17 Pro Max only (440 x 956 pt, 3x = 1320 x 2868). Do not fall back to another iPhone.
  line=$(xcrun simctl list devices available | grep -E "iPhone 17 Pro Max" | grep -v unavailable | head -n 1 || true)
  # UUID is the first 8-4-4-4-12 token in the line
  echo "$line" | grep -Eo "[0-9A-F-]{36}" | head -n 1
}

UDID="$(pick_udid || true)"
if [ -z "${UDID:-}" ]; then
  # Try to create an iPhone 17 Pro Max with the newest iOS runtime.
  RUNTIME=$(xcrun simctl list runtimes available | sed -n 's/.*(\(com.apple.CoreSimulator.SimRuntime.iOS-[^)]*\)).*/\1/p' | tail -n 1 || true)
  if [ -n "${RUNTIME:-}" ]; then
    UDID=$(xcrun simctl create "FX Snap 17 Pro Max" "iPhone 17 Pro Max" "$RUNTIME" 2>/dev/null || true)
  fi
fi

if [ -z "${UDID:-}" ]; then
  echo "No iPhone 17 Pro Max simulator available; skipping theme snapshot (IPA still built)."
  echo "skipped" > fx-snap/status.txt
  exit 0
fi

echo "Using iPhone 17 Pro Max simulator $UDID"
xcrun simctl list devices | grep "$UDID" || true

xcodebuild -project XAUGoldPro.xcodeproj \
  -scheme XAUGoldPro \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination "id=$UDID" \
  -derivedDataPath "$ROOT/DerivedData-sim" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

APP=$(find "$ROOT/DerivedData-sim" -path "*.app/Info.plist" -name Info.plist | while read -r f; do
  d=$(dirname "$f")
  base=$(basename "$d")
  if [ "$base" = "XAUGoldPro.app" ]; then echo "$d"; break; fi
done)

if [ -z "${APP:-}" ]; then
  echo "Simulator build produced no XAUGoldPro.app" >&2
  exit 1
fi
echo "Installing $APP"

xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
# Capture every tab on iPhone 17 Pro Max (440 x 956 pt). Each launch opens
# directly on that tab so we do not depend on UI automation.
failed=0
i=0
for name in Market Chart Signals Connect; do
  file=$(echo "$name" | tr 'A-Z' 'a-z')
  echo "==== snapshot $name (tab $i) ===="
  xcrun simctl terminate "$UDID" com.rtech.xaugoldpro2 >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" com.rtech.xaugoldpro2 --fx-snapshot --fx-snapshot-tab "$i"
  sleep 5
  xcrun simctl io "$UDID" screenshot "$ROOT/fx-snap/${file}.png"
  ls -la "$ROOT/fx-snap/${file}.png"
  if ! python3 "$ROOT/scripts/check-navy-snapshot.py" "$ROOT/fx-snap/${file}.png"; then
    echo "FAIL $name is not navy"
    failed=1
  fi
  i=$((i + 1))
done

if [ "$failed" -ne 0 ]; then
  echo "One or more tabs have a black or non-navy canvas."
  exit 1
fi
echo "All four tabs navy OK"
