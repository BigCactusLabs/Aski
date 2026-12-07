#!/bin/bash
# Import ablation: in a copy of the lab-free control (ASKI-75 lab-free-control.patch applied),
# give AskiCLI the named lab target dependencies and 'import' lines only (no lab adapters).
# usage: make-import-variant.sh <control-package-dir> <lab-target>...
set -euo pipefail
pkg="$1"; shift
deps=""; imps=""
for l in "$@"; do deps="$deps                \"$l\",\n"; imps="$imps""import $l\n"; done
perl -0pi -e 's/(name: "AskiCLI",\n            dependencies: \[\n                "AskiToolSupport",\n)/$1'"$deps"'/ or die "AskiCLI anchor"' "$pkg/Package.swift"
perl -0pi -e 's/^(import AskiToolSupport\n)/$1'"$imps"'/m or die "import anchor"' "$pkg/Tools/AskiCLI/AskiCommand.swift"
