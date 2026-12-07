#!/bin/bash
# ASKI-116 paired timing runner.
#   run-pairs.sh OUT_DIR PAIRS A_PACKAGE B_PACKAGE
# OUT_DIR must not exist. Pair p runs A then B when p is odd and B then A when
# p is even, each in its own `swift test --skip-build` process. For A/A control
# pairs pass the control package as both A and B. Both test binaries are hashed
# before and after; the run fails if either changed.
set -euo pipefail
out=$1
pairs=$2
a=$3
b=$4
mkdir "$out"
binary() { echo "$1/.build/release/AskiPackageTests.xctest/Contents/MacOS/AskiPackageTests"; }
hashes() { shasum -a 256 "$(binary "$a")" "$(binary "$b")" | awk '{print $1}'; }
hashes > "$out/binaries-before.txt"
one() {
    ASKI116_MODE=timed ASKI116_OUTPUT_DIR="$out" ASKI116_RUN="$2" \
        xcrun swift test -c release --skip-build --package-path "$1" --no-parallel \
        --filter ASKI116FallbackNoiseTimingTests > "$out/$2.log" 2>&1
}
for p in $(seq 1 "$pairs"); do
    n=$(printf 'pair%02d' "$p")
    if (( p % 2 )); then one "$a" "$n-A"; one "$b" "$n-B"; else one "$b" "$n-B"; one "$a" "$n-A"; fi
done
hashes > "$out/binaries-after.txt"
cmp "$out/binaries-before.txt" "$out/binaries-after.txt"
echo "pairs complete: $pairs"
