#!/usr/bin/env bash
set -euo pipefail

OUTDIR="/tmp/nexo_run_$(date +%s)"
mkdir -p "$OUTDIR"

echo "Waiting for device to be connected (enable USB debugging)" > "$OUTDIR/run.log"
echo "Logs will be saved under: $OUTDIR" >> "$OUTDIR/run.log"

echo "Waiting for device... (plug device now)"
while true; do
  DEV=$(adb devices | awk 'NR>1 && $2=="device"{print $1; exit}' || true)
  if [ -n "$DEV" ]; then
    echo "Device detected: $DEV" | tee -a "$OUTDIR/run.log"
    break
  fi
  sleep 1
done

echo "Selected device: $DEV" >> "$OUTDIR/run.log"

echo "Starting flutter run on device $DEV (logs -> $OUTDIR/flutter_run.log)" | tee -a "$OUTDIR/run.log"
flutter run -d "$DEV" --verbose > "$OUTDIR/flutter_run.log" 2>&1 &
FR_PID=$!
echo "flutter run PID: $FR_PID" >> "$OUTDIR/run.log"

echo "Starting adb logcat (logs -> $OUTDIR/logcat.log)" | tee -a "$OUTDIR/run.log"
adb -s "$DEV" logcat -v time > "$OUTDIR/logcat.log" 2>&1 &
LC_PID=$!
echo "logcat PID: $LC_PID" >> "$OUTDIR/run.log"

echo "Runtime logs: $OUTDIR/flutter_run.log and $OUTDIR/logcat.log" | tee -a "$OUTDIR/run.log"
echo "To stop processes: kill $FR_PID $LC_PID" >> "$OUTDIR/run.log"

# Tail both logs so user sees live output in the terminal
tail -f "$OUTDIR/flutter_run.log" "$OUTDIR/logcat.log"
