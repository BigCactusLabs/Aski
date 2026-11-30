#!/bin/bash
# ASKI-4 2026-11-30 registered RSS matrix (protocol.json ac4_rss).
# usage: run-matrix.sh <aski-release-binary> <new-evidence-dir>
# Run the whole matrix inside one machine gate-lock hold. Never retries.
set -u
BIN="$1"; OUT="$2"
if [ -e "$OUT" ]; then echo "evidence dir exists: $OUT" >&2; exit 64; fi
mkdir -p "$OUT/records"
shasum -a 256 "$BIN" > "$OUT/binary.sha256"
: > "$OUT/runs.tsv"
seq=0
capture() { # id encoder K frames
  local id="$1" enc="$2" k="$3" n="$4"
  local extra="--encoder control"
  seq=$((seq+1))
  if [ "$enc" = chunked ]; then extra="--encoder chunked --chunk-size $k"; fi
  local start; start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  # $extra is intentionally unquoted: it holds only fixed flags and an integer.
  "$BIN" lab motion gif-chunk-capture $extra --frames "$n" --report "$OUT/records/$id.json" \
    > "$OUT/records/$id.log" 2>&1
  local code=$?
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$seq" "$id" "$enc" "$k" "$n" "$start" "$code" >> "$OUT/runs.tsv"
}
for n in 24 240 1200; do
  for k in 1 4 8 16; do
    for p in 1 2 3 4 5; do
      if [ $((p % 2)) -eq 1 ]; then order="A B"; else order="B A"; fi
      for arm in $order; do
        if [ "$arm" = A ]; then capture "n$n-k$k-p$p-control" control "$k" "$n"
        else capture "n$n-k$k-p$p-chunked" chunked "$k" "$n"; fi
      done
    done
  done
done
echo "done $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$OUT/complete"
