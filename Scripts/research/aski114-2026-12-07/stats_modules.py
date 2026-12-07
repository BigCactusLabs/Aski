#!/usr/bin/env python3
"""Summarize a -stats-output-dir directory by module and job kind.

usage: stats_modules.py <stats-dir> [label]
Job kinds from the file name: 'planning' (in-process driver records, '<module>-all-' with
few counters), 'emit-module' ('-swiftmodule-'), 'compile' (per-primary-file jobs).
Frontend.MaxMallocUsage is the peak physical footprint of the process that wrote the record;
for in-process planning records that process is swift-build, not a compiler.
CSV: label,module,kind,jobs,wall_s_sum,max_footprint_mib
"""
import collections, csv, json, os, re, sys

d = sys.argv[1]; label = sys.argv[2] if len(sys.argv) > 2 else d
agg = collections.defaultdict(lambda: [0, 0.0, 0])
for f in os.listdir(d):
    m = re.match(r"stats-\d+-swift-frontend-([^-]+)-(.*?)-arm64", f)
    if not m:
        continue
    j = json.load(open(os.path.join(d, f)))
    mod, what = m[1], m[2]
    wall = sum(v for k, v in j.items() if k.startswith("time.swift-frontend.") and k.endswith(".wall"))
    if what == "all":
        kind = "planning" if len(j) < 40 else "driver"
    elif "swiftmodule" in f:
        kind = "emit-module"
    else:
        kind = "compile"
    a = agg[(mod, kind)]
    a[0] += 1; a[1] += wall; a[2] = max(a[2], j.get("Frontend.MaxMallocUsage", 0))
w = csv.writer(sys.stdout)
for (mod, kind), (n, wall, mx) in sorted(agg.items()):
    w.writerow([label, mod, kind, n, f"{wall:.3f}", round(mx / 1048576)])
