#!/bin/bash
# One-shot: regenerate the Bazel graph (needs a quiet Bazel workspace), regenerate build.ninja for
# Mac Catalyst, run the whole compile with -k 0 and write an error summary.
#   NINJA_TARGET=app|all (default app), JOBS=N (default 12), GEN_ARGS="--strict ..." (optional),
#   SKIP_GRAPH=1 to reuse the existing targets.json and rule-outputs.json.
set -uo pipefail
REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
OUT="$REPO/catalyst-build"
# Overlay (2) is the iOS DEVICE configuration's bin. `bazel-bin` points there right after the device build, but
# any later top-level `bazel build` (tools/rule-outputs.py only runs cquery, which does not move it) repoints it
# to bazel-out/darwin_arm64-dbg/bin; then take the ios_arm64-dbg-* sibling. BIN=... in the environment overrides.
if [ -z "${BIN:-}" ]; then
  BIN="$(readlink "$REPO/bazel-bin" 2>/dev/null || true)"
  case "$BIN" in
    */bazel-out/ios_arm64-*) ;;
    */bazel-out/*) ALT="$(ls -d "$(dirname "$(dirname "$BIN")")"/ios_arm64-dbg-*/bin 2>/dev/null | tail -1)"
                   [ -n "$ALT" ] && { echo "bazel-bin points at $(basename "$(dirname "$BIN")"); using $ALT"; BIN="$ALT"; } ;;
  esac
fi
[ -n "$BIN" ] && [ -d "$BIN" ] || { echo "bazel-bin of $REPO does not resolve to the iOS device bin; run the iOS device build of this checkout first (or set BIN=)"; exit 1; }
cd "$REPO"
if [ "${SKIP_GRAPH:-0}" != "1" ]; then
  bash "$OUT/tools/regen-graph.sh" || exit 1
  # one `bazel cquery --output=files` per srcs/hdrs/data entry that names a rule (Lean, intents, ...)
  python3 "$OUT/tools/rule-outputs.py" || exit 1
fi
python3 "$OUT/gen.py" --bin "$BIN" ${GEN_ARGS:-} || exit 1
mkdir -p "$OUT/logs"
N=$(( $(ls "$OUT"/logs/full-*.log 2>/dev/null | wc -l | tr -d ' ') + 1 ))
LOG="$OUT/logs/full-$N.log"
START=$(date +%s)
ninja -C "$OUT" -k 0 -j "${JOBS:-12}" "${NINJA_TARGET:-app}" > "$LOG" 2>&1; rc=$?
python3 "$OUT/summarize_errors.py" "$LOG" > "$OUT/logs/full-$N.summary.txt" 2>&1
echo "ninja exit=$rc after $(( ($(date +%s)-START)/60 )) min; log: $LOG"
echo "summary: $OUT/logs/full-$N.summary.txt"
head -60 "$OUT/logs/full-$N.summary.txt"
