#!/usr/bin/env bash
set -euo pipefail

serial="${1:-}"
minutes="${2:-60}"
interval="${3:-60}"

if [[ -z "$serial" ]]; then
  echo "Uso: $0 <adb-serial> [minutos=60] [intervalo-segundos=60]" >&2
  exit 2
fi

if ! adb -s "$serial" get-state >/dev/null 2>&1; then
  echo "El dispositivo $serial no esta conectado por ADB." >&2
  exit 1
fi

stamp="$(date +%Y%m%d-%H%M%S)"
output="docs/soak_runs/$stamp"
mkdir -p "$output"

echo "Prueba observacional: ${minutes} min, muestra cada ${interval}s"
echo "Usa normalmente la app; el script no pulsa botones ni genera solicitudes."

adb -s "$serial" logcat -c

storage_stats_supported=false
if adb -s "$serial" shell cmd package help 2>/dev/null |
  grep -q 'get-package-storage-stats'; then
  storage_stats_supported=true
fi

end=$((SECONDS + minutes * 60))
sample=0
while (( SECONDS < end )); do
  sample=$((sample + 1))
  {
    echo "sample=$sample time=$(date --iso-8601=seconds)"
    adb -s "$serial" shell dumpsys meminfo com.nexo.player |
      grep -E '^[[:space:]]+TOTAL|Graphics:|Native Heap:|Activities:|ViewRootImpl' ||
      true
    if [[ "$storage_stats_supported" == true ]]; then
      adb -s "$serial" shell cmd package get-package-storage-stats \
        --user 0 com.nexo.player || true
    fi
    echo
  } >>"$output/samples.txt"
  sleep "$interval"
done

adb -s "$serial" logcat -d -v threadtime |
  grep -E \
    'Nexo(Api|Refresh|Security|CrashGuard)|FATAL EXCEPTION|ANR in com\.nexo\.player|OutOfMemory' \
    >"$output/logcat.txt" || true

{
  echo "fatal=$(grep -c 'FATAL EXCEPTION' "$output/logcat.txt" || true)"
  echo "anr=$(grep -ci 'ANR in com.nexo.player' "$output/logcat.txt" || true)"
  echo "oom=$(grep -ci 'OutOfMemory' "$output/logcat.txt" || true)"
  echo "api_responses=$(grep -c 'response action=' "$output/logcat.txt" || true)"
  echo "api_cooldowns=$(grep -c 'cooldown action=' "$output/logcat.txt" || true)"
  echo "api_failures=$(grep -c 'request_failed action=' "$output/logcat.txt" || true)"
} | tee "$output/summary.txt"

echo "Resultados guardados en $output"
