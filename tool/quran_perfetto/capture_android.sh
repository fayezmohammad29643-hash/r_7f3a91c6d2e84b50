#!/usr/bin/env bash
set -euo pipefail
PACKAGE="${PACKAGE:-com.example.observant.quranbaseline}"
DURATION_MS="${DURATION_MS:-240000}"
ADB="${ADB:-adb}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT="${OUTPUT:-quran-horizontal-$(date -u +%Y%m%dT%H%M%SZ).pftrace}"
REMOTE="/data/misc/perfetto-traces/$(basename "$OUTPUT")"
TMP_CONFIG="$(mktemp)"
trap 'rm -f "$TMP_CONFIG"' EXIT
command -v "$ADB" >/dev/null 2>&1 || { echo "adb is not installed or not on PATH" >&2; exit 1; }
"$ADB" get-state >/dev/null 2>&1 || { echo "No authorized Android device is connected" >&2; exit 1; }
SDK="$("$ADB" shell getprop ro.build.version.sdk | tr -d '\r')"
if [[ ! "$SDK" =~ ^[0-9]+$ ]] || (( SDK < 29 )); then echo "Native Perfetto markers require Android 10/API 29+. API: ${SDK:-unknown}" >&2; exit 1; fi
"$ADB" shell pm path "$PACKAGE" >/dev/null 2>&1 || { echo "Benchmark package is not installed: $PACKAGE" >&2; exit 1; }
"$ADB" shell perfetto --help >/dev/null 2>&1 || { echo "Device perfetto command is unavailable" >&2; exit 1; }
if (( DURATION_MS < 60000 || DURATION_MS > 900000 )); then echo "DURATION_MS must be between 60000 and 900000" >&2; exit 1; fi
sed -e "s/__PACKAGE__/$PACKAGE/g" -e "s/__DURATION_MS__/$DURATION_MS/g" "$HERE/config.pbtxt" > "$TMP_CONFIG"
echo "Starting Perfetto on $PACKAGE (API $SDK) for $((DURATION_MS / 1000)) seconds."
echo "Run all three benchmark sessions now; keep the phone connected."
"$ADB" shell perfetto --txt -c - -o "$REMOTE" < "$TMP_CONFIG"
"$ADB" pull "$REMOTE" "$OUTPUT" >/dev/null
test -s "$OUTPUT"
echo "Perfetto trace saved: $OUTPUT"
ls -lh "$OUTPUT"
