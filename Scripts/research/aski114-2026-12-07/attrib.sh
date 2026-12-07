#!/bin/bash
# ASKI-114 attribution passes for one arm: three separate clean debug builds of --product aski
# (Swift Build pinned), each in its own fresh scratch path inside the package directory:
#   trace: --experimental-trace-events-file (per-task wall time, no memory)
#   stats: -Xswiftc -stats-output-dir (per-job counters, incl. Frontend.MaxMallocUsage)
#   ps:    whole-machine process sampler (pssample.pl), peak RSS per pid with name and module
# usage: attrib.sh <package-dir> <arm-label> <out-dir>
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pkg="$(cd "$1" && pwd -P)"; arm="$2"; out="$3"; mkdir -p "$out"
common=(--package-path "$pkg" --build-system swiftbuild --force-resolved-versions --product aski)
for kind in trace stats ps; do
  s="$pkg/.build/a114-$kind"; [ ! -e "$s" ] || { echo "$s exists"; exit 2; }
  xcrun swift package --package-path "$pkg" --scratch-path "$s" resolve > /dev/null 2>&1
done
/usr/bin/time -lp -o "$out/$arm-trace.time" xcrun swift build "${common[@]}" --scratch-path "$pkg/.build/a114-trace" \
  --experimental-trace-events-file "$out/$arm-trace.json" > "$out/$arm-trace.log" 2>&1; echo "trace $?"
mkdir -p "$out/$arm-stats"
/usr/bin/time -lp -o "$out/$arm-stats.time" xcrun swift build "${common[@]}" --scratch-path "$pkg/.build/a114-stats" \
  -Xswiftc -stats-output-dir -Xswiftc "$out/$arm-stats" > "$out/$arm-stats.log" 2>&1; echo "stats $?"
rm -f "$out/$arm-ps.stop"
perl "$here/pssample.pl" "$out/$arm-ps.stop" "$out/$arm-ps.tsv" & SP=$!
sleep 0.5
/usr/bin/time -lp -o "$out/$arm-ps.time" xcrun swift build "${common[@]}" --scratch-path "$pkg/.build/a114-ps" > "$out/$arm-ps.log" 2>&1; echo "ps $?"
touch "$out/$arm-ps.stop"; wait $SP
