#!/usr/bin/env python3
"""ASKI-4 2026-11-30 readout against protocol.json. Run with python3 -I -B.

usage: readout.py <evidence-dir> <provider.json> <colour.json> <new-output-dir>

<provider.json> is either the full provider-lifetime capture or the compact
per-run file (raw/provider-lifetime-runs.json in the results directory).
"""
import csv, json, os, statistics, sys

ev, provider_path, colour_path, out = sys.argv[1:5]
if os.path.exists(out):
    sys.exit("output dir exists: " + out)
os.makedirs(out)
KS = [1, 4, 8, 16]
COUNTS = [24, 240, 1200]
FIXED = 16_777_216

runs = []
with open(os.path.join(ev, "runs.tsv")) as f:
    for row in csv.reader(f, delimiter="\t"):
        seq, cid, enc, k, n, start, code = row
        rec_path = os.path.join(ev, "records", cid + ".json")
        rec = json.load(open(rec_path)) if os.path.exists(rec_path) else None
        valid = code == "0" and rec is not None and rec.get("failure") is None
        runs.append(dict(seq=int(seq), id=cid, encoder=enc, K=int(k), frames=int(n), start=start,
                         exit=int(code), valid=valid, rec=rec))

with open(os.path.join(out, "observations.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["seq", "id", "encoder", "K", "frames", "start_utc", "exit", "valid", "maxRSSBytes",
                "sampledPeakFootprintBytes", "encodeWallSeconds", "fileBytes", "renderedFrameBytes", "failure"])
    for r in runs:
        rec = r["rec"] or {}
        w.writerow([r["seq"], r["id"], r["encoder"], r["K"], r["frames"], r["start"], r["exit"], r["valid"],
                    rec.get("maxRSSBytes"), rec.get("sampledPeakFootprintBytes"), rec.get("encodeWallSeconds"),
                    rec.get("fileBytes"), rec.get("renderedFrameBytes"), rec.get("failure")])

frame_bytes = sorted({r["rec"]["renderedFrameBytes"] for r in runs if r["rec"]})
limit = max(FIXED, 16 * max(frame_bytes)) if frame_bytes else FIXED


def med(K, enc, n, field):
    vals = [r["rec"][field] for r in runs
            if r["K"] == K and r["encoder"] == enc and r["frames"] == n and r["valid"]]
    return (statistics.median(vals) if vals else None), len(vals)


summary = {"limit_bytes": limit, "rendered_frame_bytes_observed": frame_bytes,
           "invalid_captures": [r["id"] for r in runs if not r["valid"]], "per_K": {}}
for K in KS:
    row = {}
    for enc in ["control", "chunked"]:
        for n in COUNTS:
            for field in ["maxRSSBytes", "sampledPeakFootprintBytes", "encodeWallSeconds", "fileBytes"]:
                m, c = med(K, enc, n, field)
                row[enc + "_" + str(n) + "_" + field + "_median"] = m
                row[enc + "_" + str(n) + "_valid"] = c
    complete = all(row[e + "_" + str(n) + "_valid"] == 5 for e in ["control", "chunked"] for n in [240, 1200])
    cg = tg = None
    if complete:
        cg = row["control_1200_maxRSSBytes_median"] - row["control_240_maxRSSBytes_median"]
        tg = row["chunked_1200_maxRSSBytes_median"] - row["chunked_240_maxRSSBytes_median"]
    row.update(complete_pairs_240_1200=complete, control_growth_bytes=cg, chunked_growth_bytes=tg,
               control_grows=(cg is not None and cg > limit),
               chunked_within_limit=(tg is not None and tg <= limit))
    summary["per_K"][str(K)] = row

# AC#1 provider lifetime.
prov = json.load(open(provider_path))
lifetime = {}
for run in prov["runs"]:
    if "samples" in run:  # full capture written by the provider-lifetime test
        final = run["samples"][-1]
        pre = next(s for s in run["samples"] if s["stage"] == "preFinalize")
    else:  # committed compact per-run file
        final, pre = run["finalSample"], run["preFinalizeSample"]
    lifetime.setdefault(run["mode"], {})[str(run["frameCount"])] = dict(
        maxLiveCount=final["maxLiveCount"], maxLiveBytes=final["maxLiveBytes"],
        liveCountPreFinalize=pre["liveCount"], liveBytesPreFinalize=pre["liveBytes"],
        liveCountAfterRelease=final["liveCount"])
control_sensitive = all(lifetime["control"][str(n)]["maxLiveCount"] == n for n in COUNTS)
for K in KS:
    m = lifetime["chunked-k" + str(K)]
    ok = m["1200"]["maxLiveCount"] == m["240"]["maxLiveCount"] and m["1200"]["maxLiveCount"] <= K + 1
    summary["per_K"][str(K)]["ac1_pass"] = ok
summary["ac1_control_sensitive"] = control_sensitive
summary["provider_lifetime"] = lifetime

# AC#2 colour readout.
colour = json.load(open(colour_path))
for K in KS:
    rows = [r for r in colour if r["chunkSize"] == str(K)]
    fails = [r for r in rows if r["withinTolerance"] != "true"]
    summary["per_K"][str(K)]["colour_rows"] = len(rows)
    summary["per_K"][str(K)]["colour_failures"] = len(fails)
    summary["per_K"][str(K)]["colour_failing_fixtures"] = sorted({r["fixture"] for r in fails})
keys = ["fixture", "chunkSize", "frames", "frame", "opaquePixelsInAll", "chunkedMAE", "controlMAE",
        "chunkedVsControlMAE", "withinTolerance"]
with open(os.path.join(out, "colour-readout.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(keys)
    for r in colour:
        w.writerow([r[k] for k in keys])

# Registered verdict.
per = summary["per_K"]
instrument_valid = all(per[str(K)]["control_grows"] for K in KS)
passing = [K for K in KS if per[str(K)]["chunked_within_limit"] and per[str(K)]["ac1_pass"]
           and per[str(K)]["control_grows"] and control_sensitive]
full_pass = [K for K in passing if per[str(K)]["colour_failures"] == 0]
memory_fails_everywhere = all(per[str(K)]["control_grows"] and not per[str(K)]["chunked_within_limit"] for K in KS)
ac1_fails_everywhere = all(not per[str(K)]["ac1_pass"] for K in KS)
if not instrument_valid or not control_sensitive:
    verdict = "INCONCLUSIVE (control did not grow)"
elif memory_fails_everywhere or ac1_fails_everywhere:
    verdict = "KILL"
elif full_pass:
    verdict = "PASS-to-next-stage"
else:
    verdict = "INCONCLUSIVE"
summary.update(instrument_valid=instrument_valid, memory_passing_K=passing, fully_passing_K=full_pass,
               verdict=verdict,
               note="AC#2 byte-identity and structure tests are gate tests, reported separately")
json.dump(summary, open(os.path.join(out, "summary.json"), "w"), indent=2, sort_keys=True)
print(json.dumps({"verdict": verdict, "memory_passing_K": passing, "fully_passing_K": full_pass,
                  "limit": limit}, indent=2))
