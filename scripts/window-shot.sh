#!/usr/bin/env bash
# Captures the real Anser window (Metal terminal included) after a few short
# commands, to check the layout by eye. Uses build/Anser.app and a throwaway
# config; needs Screen Recording permission for the app running this script.
#   [CONFIG='{...}'] [RUN='cmd'] [WAIT=secs] [SIZE=WxH] [INPUT='text'] scripts/window-shot.sh [output.png]
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/build/window-shot"; mkdir -p "$dir"; rm -f "$dir/results.txt"
out="${1:-$dir/window.png}"
cfg="$(mktemp -d)"
# Optional starting settings, e.g. CONFIG='{"appearance":{"backgroundImage":"/path/pic.jpg"}}'
if [[ -n "${CONFIG:-}" ]]; then mkdir -p "$cfg/anser"; printf '%s' "$CONFIG" > "$cfg/anser/config.json"; fi
XDG_CONFIG_HOME="$cfg" ANSER_SELFTEST_ONLY=window ANSER_SELFTEST_HOLD=1 ANSER_SHOT_INPUT="${INPUT:-}" ANSER_SHOT_INPUT_SCROLL="${INPUT_SCROLL:-}" ANSER_SHOT_RUN="${RUN:-}" ANSER_SHOT_WAIT="${WAIT:-}" ANSER_SHOT_SIZE="${SIZE:-}" ANSER_SELFTEST="$dir/results.txt" \
    "$root/build/Anser.app/Contents/MacOS/Anser" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 60); do [[ -f "$dir/results.txt" ]] && break; sleep 1; done
# ALL=1 saves every window of the app (out-1.png, out-2.png, …); otherwise the tallest one.
wids="$(swift -e "import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let w = list.filter { (\$0[kCGWindowOwnerPID as String] as? Int) == $pid && (\$0[kCGWindowLayer as String] as? Int) == 0 }
    .sorted { ((\$0[kCGWindowBounds as String] as? [String: Double])?[\"Height\"] ?? 0) > ((\$1[kCGWindowBounds as String] as? [String: Double])?[\"Height\"] ?? 0) }
for x in w { print(x[kCGWindowNumber as String] as? Int ?? 0) }" 2>/dev/null)"
n=0
for wid in $wids; do
  [[ "$wid" == 0 ]] && continue
  n=$((n + 1))
  if [[ "${ALL:-}" == 1 ]]; then f="${out%.png}-$n.png"; else f="$out"; fi
  screencapture -x -o -l "$wid" "$f" && echo "saved $f"
  [[ "${ALL:-}" == 1 ]] || break
done
(( n )) || echo "no window found"
kill "$pid" 2>/dev/null; sleep 1
rm -rf "$cfg"
cat "$dir/results.txt" 2>/dev/null
