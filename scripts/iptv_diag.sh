#!/usr/bin/env bash
set -euo pipefail
OUT_DIR=/tmp/iptv_run_$(date +%s)
mkdir -p "$OUT_DIR"

if command -v flutter >/dev/null 2>&1; then
  flutter --version > "$OUT_DIR/flutter_version.txt" 2>&1 || true
else
  echo "FLUTTER_MISSING" > "$OUT_DIR/flutter_version.txt"
fi

if command -v adb >/dev/null 2>&1; then
  adb devices -l > "$OUT_DIR/adb_devices.txt" 2>&1 || true
else
  echo "ADB_MISSING" > "$OUT_DIR/adb_devices.txt"
fi

if command -v flutter >/dev/null 2>&1; then
  flutter analyze 2>&1 | tee "$OUT_DIR/flutter_analyze.txt" || true
else
  echo "Skipping flutter analyze (flutter not installed)" > "$OUT_DIR/flutter_analyze.txt"
fi

if command -v flutter >/dev/null 2>&1; then
  flutter test 2>&1 | tee "$OUT_DIR/flutter_test.txt" || true
else
  echo "Skipping flutter test (flutter not installed)" > "$OUT_DIR/flutter_test.txt"
fi

if grep -q "ADB_MISSING" "$OUT_DIR/adb_devices.txt"; then
  echo "ADB_MISSING" > "$OUT_DIR/device_selection.txt"
else
  DEVICE_ID=$(grep -E "^[[:alnum:]]+\s+device" "$OUT_DIR/adb_devices.txt" | awk '{print $1}' | head -n1 || true)
  if [ -z "$DEVICE_ID" ]; then
    echo "NO_DEVICE" > "$OUT_DIR/device_selection.txt"
  else
    echo "$DEVICE_ID" > "$OUT_DIR/device_selection.txt"
  fi
fi

# Print concise output
cat <<OUT
=== FLUTTER VERSION ===
$(cat "$OUT_DIR/flutter_version.txt" || true)

=== ANALYZE (tail 200) ===
$(tail -n 200 "$OUT_DIR/flutter_analyze.txt" || true)

=== TEST (tail 200) ===
$(tail -n 200 "$OUT_DIR/flutter_test.txt" || true)

=== ADB DEVICES ===
$(cat "$OUT_DIR/adb_devices.txt" || true)

=== SELECTED DEVICE ===
$(cat "$OUT_DIR/device_selection.txt" || true)

OUT

DEVICE_SEL_RAW=$(cat "$OUT_DIR/device_selection.txt" 2>/dev/null || true)
FLUTTER_AVAIL=0
if ! grep -q "FLUTTER_MISSING" "$OUT_DIR/flutter_version.txt" 2>/dev/null; then FLUTTER_AVAIL=1; fi
ADB_AVAIL=0
if ! grep -q "ADB_MISSING" "$OUT_DIR/adb_devices.txt" 2>/dev/null; then ADB_AVAIL=1; fi

cat <<JSON
{ "out_dir": "$OUT_DIR", "flutter_available": $FLUTTER_AVAIL, "adb_available": $ADB_AVAIL, "selected_device": "${DEVICE_SEL_RAW}" }
JSON
