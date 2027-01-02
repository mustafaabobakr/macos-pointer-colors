#!/bin/zsh
# measure-page.sh <path to Pointer Colors.app> [page]: opens Preferences on a page (Automation), and measures the app there and after the
# window closes. Opening a copy quits any other. Uses accessibility only, never the mouse. Healthy: about 2 to 3% with the Mac in use.
set -eu
HERE="${0:A:h}"; APP="${1:A}"; PAGE="${2:-Automation}"; WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
swiftc -O "$HERE/probe.swift" -o "$WORK/probe" 2>/dev/null; swiftc -O "$HERE/ax.swift" -o "$WORK/ax" 2>/dev/null
mean() { awk -F'\t' -v n="$1" 'NR>1{c+=$7;i+=$8;e+=$9;v+=$2+$5;k++} END{printf "%-10s cpu %5.1f%%  %6.0f M instructions/s  %5.0f mW  moves+scrolls/s %.0f\n", n, c/k/10, i/k, e/k, v/k}'; }
open "$APP"; sleep 5; open "$APP"; sleep 2
PID=$(pgrep -f "^$APP/Contents/MacOS/PointerColors" | head -1)
"$WORK/ax" "$PID" page "$PAGE"; sleep 1.5; "$WORK/probe" "$PID" 6 | mean "page open"
"$WORK/ax" "$PID" close > /dev/null; sleep 1.5; "$WORK/probe" "$PID" 8 | mean "closed"
