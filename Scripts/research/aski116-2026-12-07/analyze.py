#!/usr/bin/env python3
"""Apply the ASKI-116 registered rule to paired timing captures.

  analyze.py aa DIR PAIRED_CSV THRESHOLDS_JSON   # A/A control pairs -> thresholds
  analyze.py ct DIR THRESHOLDS_JSON PAIRED_CSV   # control/treatment pairs -> verdict

DIR holds pairNN-A-timings.csv, pairNN-B-timings.csv and the matching
-counts.csv files written by run-pairs.sh. For each pair and workload the
change is (median B - median A) / median A over the timed repetitions; the
workload statistic is the median of its per-pair changes. Negative is faster.
"""
import csv
import glob
import json
import os
import statistics
import sys
from collections import defaultdict

PAIRS = 10
PRIMARY = ("fallback", "1920x1080", "dust+grain", "same")
GUARD_FLOOR = 0.02
BENEFIT_FLOOR = 0.10
NOISE_CEILING = 0.05


def read(path):
    return list(csv.DictReader(open(path, newline="")))


def medians(path, arm):
    groups = defaultdict(list)
    for row in read(path):
        if row["configuration"] != "release" or row["arm"] != arm:
            sys.exit(f"{path}: expected a release {arm} capture")
        groups[(row["path"], row["size"], row["chain"], row["seedMode"])].append(int(row["ns"]))
    return {key: statistics.median(values) for key, values in groups.items()}


def pair_changes(directory, arm_a, arm_b):
    pairs = sorted(os.path.basename(p)[:6] for p in glob.glob(os.path.join(directory, "pair*-A-timings.csv")))
    changes = defaultdict(list)
    for pair in pairs:
        a = medians(os.path.join(directory, pair + "-A-timings.csv"), arm_a)
        b = medians(os.path.join(directory, pair + "-B-timings.csv"), arm_b)
        if a.keys() != b.keys() or len(a) != 24:
            sys.exit(f"{pair}: workload inventories differ or are incomplete")
        for key in a:
            changes[key].append((b[key] - a[key]) / a[key])
    return pairs, changes


def write_rows(path, rows):
    with open(path, "w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def aa(directory, paired_csv, thresholds_json):
    pairs, changes = pair_changes(directory, "control", "control")
    if len(pairs) != PAIRS:
        sys.exit(f"need {PAIRS} A/A pairs, found {len(pairs)}")
    rows = []
    for key in sorted(changes):
        rows.append({"path": key[0], "size": key[1], "chain": key[2], "seedMode": key[3],
                     "pair_changes_pct": " ".join(f"{c * 100:+.2f}" for c in changes[key]),
                     "median_change_pct": f"{statistics.median(changes[key]) * 100:+.3f}"})
    floor = max(abs(statistics.median(v)) for k, v in changes.items() if k[0] == "fallback")
    result = {
        "pairs": len(pairs),
        "noiseFloor": floor,
        "guard": max(GUARD_FLOOR, 2 * floor),
        "benefit": max(BENEFIT_FLOOR, 2 * floor),
        "noiseWithinCeiling": 2 * floor <= NOISE_CEILING,
    }
    write_rows(paired_csv, rows)
    json.dump(result, open(thresholds_json, "w"), indent=2)
    open(thresholds_json, "a").write("\n")
    for row in rows:
        print("{path:9} {size:10} {chain:10} {seedMode:8} median {median_change_pct:>8}%  [{pair_changes_pct}]".format(**row))
    print(json.dumps(result, indent=2))


def ct(directory, thresholds_json, paired_csv):
    thresholds = json.load(open(thresholds_json))
    guard, benefit = thresholds["guard"], thresholds["benefit"]
    pairs, changes = pair_changes(directory, "control", "treatment")
    problems = []
    if len(pairs) != PAIRS:
        problems.append(f"{len(pairs)} pairs, need {PAIRS}")
    memory_failures = []
    for path in sorted(glob.glob(os.path.join(directory, "pair*-B-counts.csv"))):
        rows = read(path)
        if len(rows) != 24:
            problems.append(f"{path}: {len(rows)} workloads")
        for row in rows:
            if row["arm"] != "treatment" or row["byteLimit"] == "na":
                problems.append(f"{path}: not a treatment count")
            elif int(row["retainedBytesPeak"]) > int(row["byteLimit"]):
                memory_failures.append((path, row["path"], row["size"], row["chain"], row["seedMode"]))
    rows, failures = [], []
    for key in sorted(changes):
        median_change = statistics.median(changes[key])
        if key[0] == "metal":
            bar, passed = "descriptive (cache not reached)", None
        elif key == PRIMARY:
            bar, passed = f"primary: change <= -{benefit * 100:.2f}%", median_change <= -benefit
        else:
            bar, passed = f"guard: change <= +{guard * 100:.2f}%", median_change <= guard
        if passed is False:
            failures.append(key)
        rows.append({"path": key[0], "size": key[1], "chain": key[2], "seedMode": key[3],
                     "pair_changes_pct": " ".join(f"{c * 100:+.2f}" for c in changes[key]),
                     "median_change_pct": f"{median_change * 100:+.3f}", "bar": bar,
                     "result": "" if passed is None else ("pass" if passed else "FAIL")})
    write_rows(paired_csv, rows)
    for row in rows:
        print("{path:9} {size:10} {chain:10} {seedMode:8} median {median_change_pct:>8}%  [{pair_changes_pct}]  {bar} {result}".format(**row))
    if not thresholds["noiseWithinCeiling"]:
        verdict = "INCONCLUSIVE (noise floor above the ceiling)"
    elif problems:
        verdict = "INCONCLUSIVE (invalid capture: " + "; ".join(problems) + ")"
    elif memory_failures:
        verdict = f"REJECT (retained bytes above the bound: {memory_failures})"
    elif failures:
        verdict = f"REJECT ({len(failures)} bar(s) failed: {failures})"
    else:
        verdict = "ADOPT"
    print("verdict:", verdict)


if __name__ == "__main__":
    if len(sys.argv) != 5 or sys.argv[1] not in ("aa", "ct"):
        sys.exit(__doc__)
    (aa if sys.argv[1] == "aa" else ct)(*sys.argv[2:])
