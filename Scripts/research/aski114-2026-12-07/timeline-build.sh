#!/bin/bash
# One clean debug build of --product aski with a trace-events file and a 50 ms swift-build RSS
# timeline (timeline.pl), used for the main/control rerun and every import ablation.
# usage: timeline-build.sh <package-dir> <label> <out-dir>
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pkg="$(cd "$1" && pwd -P)"; label="$2"; O="$3"; mkdir -p "$O"
s="$pkg/.build/a114-tl"; [ ! -e "$s" ] || { echo "$s exists"; exit 2; }
xcrun swift package --package-path "$pkg" --scratch-path "$s" resolve > /dev/null 2>&1
rm -f "$O/$label.stop"; perl "$here/timeline.pl" "$O/$label.stop" "$O/$label-timeline.tsv" & SP=$!; sleep 0.3
/usr/bin/time -lp -o "$O/$label.time" xcrun swift build --package-path "$pkg" --scratch-path "$s" \
  --build-system swiftbuild --force-resolved-versions --product aski \
  --experimental-trace-events-file "$O/$label-trace.json" > "$O/$label.log" 2>&1; echo "$label $?"
touch "$O/$label.stop"; wait $SP
