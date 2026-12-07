#!/usr/bin/env python3
"""Summarize a SwiftPM --experimental-trace-events-file by module.

usage: trace_modules.py <trace.json> <package-dir> [label]
Prints CSV rows: label,module,kind,tasks,sum_s,first_start_s,last_end_s.
kind is plan (Planning Swift module), emit (Emitting module for), compile (Compiling <files>,
mapped to a module by source file name under Tools/ and Sources/; unmapped files are 'dependency'),
link (Link <module>.o or the executable), sdk (Compiling Clang/Swift SDK modules, pooled),
other (everything else, pooled). Times are seconds from the first trace event.
"""
import collections, csv, json, os, re, sys

trace, pkg = sys.argv[1], sys.argv[2]
label = sys.argv[3] if len(sys.argv) > 3 else os.path.basename(trace)
owner = {}
for top in ("Tools", "Sources"):
    for root, _, files in os.walk(os.path.join(pkg, top)):
        for f in files:
            if f.endswith(".swift"):
                owner.setdefault(f, os.path.relpath(root, pkg).split(os.sep)[1])
events = [e for e in json.load(open(trace)) if e.get("ph") == "X"]
t0 = min(e["ts"] for e in events)
agg = collections.defaultdict(lambda: [0, 0.0, 1e9, 0.0])
for e in events:
    name, start, dur = e["name"], (e["ts"] - t0) / 1e6, e["dur"] / 1e6
    if m := re.match(r"Planning Swift module (\S+)", name):
        key = (m[1], "plan")
    elif m := re.match(r"Emitting module for (\S+)", name):
        key = (m[1], "emit")
    elif re.match(r"Compiling (Clang|Swift) module ", name):
        key = ("SDK", "sdk")
    elif name.startswith("Compiling "):
        files = [f.replace(" (arm64)", "") for f in name[len("Compiling "):].split(", ")]
        mods = sorted({owner.get(f, "dependency") for f in files})
        key = ("+".join(mods), "compile")
    elif m := re.match(r"Link (\S+?)(\.o)? \(", name):
        key = (m[1], "link")
    else:
        key = ("-", "other")
    a = agg[key]
    a[0] += 1; a[1] += dur; a[2] = min(a[2], start); a[3] = max(a[3], start + dur)
w = csv.writer(sys.stdout)
for (mod, kind), (n, s, first, last) in sorted(agg.items(), key=lambda kv: (kv[1][2], kv[0])):
    w.writerow([label, mod, kind, n, f"{s:.3f}", f"{first:.3f}", f"{last:.3f}"])
