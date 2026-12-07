#!/usr/bin/env python3
"""Descriptive per-workload summary for the ASKI-116 treatment pairs.

  summarize.py CT_DIR CT_PAIRED_CSV SUMMARY_CSV

Joins each workload's registered timing statistic (from analyze.py ct) with
the cache-retained bytes and phys_footprint change of every run. Retained bytes
are the candidate cache's raster bytes; the control has no cache. Footprint is
descriptive only and was not part of the rule.
"""
import csv
import glob
import os
import statistics
import sys
from collections import defaultdict


def main():
    directory, paired_path, out_path = sys.argv[1:4]
    retained = defaultdict(list)
    footprint = defaultdict(list)
    for slot, arm in (("A", "control"), ("B", "treatment")):
        for path in sorted(glob.glob(os.path.join(directory, f"pair*-{slot}-counts.csv"))):
            for row in csv.DictReader(open(path, newline="")):
                key = (row["path"], row["size"], row["chain"], row["seedMode"])
                retained[(arm, key)].append(int(row["retainedBytesPeak"]))
                footprint[(arm, key)].append(int(row["footprintAfter"]) - int(row["footprintBefore"]))
    rows = []
    for row in csv.DictReader(open(paired_path, newline="")):
        key = (row["path"], row["size"], row["chain"], row["seedMode"])
        t = retained[("treatment", key)]
        rows.append({
            "path": key[0], "size": key[1], "chain": key[2], "seedMode": key[3],
            "median_change_pct": row["median_change_pct"], "result": row["result"],
            "treatment_retained_peak_bytes": str(max(t)) if min(t) == max(t) else f"{min(t)}-{max(t)}",
            "control_retained_peak_bytes": str(max(retained[("control", key)])),
            "treatment_footprint_delta_median_bytes": int(statistics.median(footprint[("treatment", key)])),
            "control_footprint_delta_median_bytes": int(statistics.median(footprint[("control", key)])),
        })
    with open(out_path, "w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    for row in rows:
        print(",".join(str(v) for v in row.values()))


if __name__ == "__main__":
    main()
