#!/bin/bash
# Regenerate catalyst-build/targets.json (+ stats.md) from the Bazel graph of this checkout.
# Needs a quiet Bazel workspace (no other bazel command running) and the usual build-input/ binary.
set -euo pipefail
REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
BAZEL="$REPO/build-input/bazel-9.2.0-darwin-arm64"
OUT="$REPO/catalyst-build"
cd "$REPO"
# --keep_going: the extension targets reference provisioning profiles that only exist in an App Store
# configuration; query loads every select() branch, so without it the whole query fails. Exit 3 = partial.
if "$BAZEL" query 'deps(//Telegram:Telegram)' --output=xml --noimplicit_deps --keep_going > "$OUT/deps.xml" 2> "$OUT/deps.query.stderr"; then rc=0; else rc=$?; fi
[ "$rc" = 0 ] || [ "$rc" = 3 ] || { echo "bazel query failed (exit $rc), see $OUT/deps.query.stderr"; exit 1; }
[ -s "$OUT/deps.xml" ] || { echo "empty deps.xml"; exit 1; }
python3 "$OUT/tools/build_targets.py" "$OUT/deps.xml" "$OUT/targets.json" "$REPO"
( cd "$OUT" && python3 tools/make_stats.py targets.json stats.md "$REPO" ) || true   # make_stats reads/writes in its cwd
echo "targets.json: $(python3 -c "import json;print(len(json.load(open('$OUT/targets.json'))))") targets"
