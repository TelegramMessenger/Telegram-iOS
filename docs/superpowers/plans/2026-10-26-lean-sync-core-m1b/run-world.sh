#!/bin/bash
# Usage: bash docs/superpowers/plans/2026-10-26-lean-sync-core-m1b/run-world.sh FIRST LAST OUTDIR [CHUNK]
#        (WORLD_SHAPE=account, WORLD_LIMITS=small, WORLD_STEPS=<n> in the environment pick the world)
#
# Long runs of the Lean world (WorldRunTests.testWorldRunsLong): seeds FIRST..LAST in chunks of CHUNK seeds (default
# 1000), one bazel test run per chunk; every `WORLD seed=` line goes to OUTDIR/results.txt and each chunk's summary to
# OUTDIR/summary.txt, a failure's report to the chunk's test log. The in-process `WORLD summary` line of each chunk is
# the result (the line count below can lose lines when output interleaves). Run run-make.sh test once first: it
# resolves the configuration this bazel command line relies on.
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT" || exit 1
FIRST="$1"; LAST="$2"; OUT="$3"; CHUNK="${4:-1000}"
mkdir -p "$OUT"
: > "$OUT/results.txt"
: > "$OUT/summary.txt"
STATUS=0
START=$FIRST
while [ "$START" -le "$LAST" ]; do
    END=$((START + CHUNK - 1))
    if [ "$END" -gt "$LAST" ]; then END=$LAST; fi
    LOG="$OUT/chunk-$START-$END.log"
    "$ROOT/build-input/bazel-9.2.0-darwin-arm64" test --cache_test_results=no --test_output=errors \
        //submodules/TelegramCore:TelegramCoreTests --announce_rc --features=swift.use_global_module_cache \
        --verbose_failures --remote_cache_async --define=buildNumber=10000 --disk_cache="$HOME/telegram-bazel-cache" \
        -c dbg --ios_multi_cpus=sim_arm64 --watchos_cpus=arm64_32 \
        '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' \
        --test_env=WORLD_SEEDS="$START-$END" --test_env=WORLD_SHAPE="${WORLD_SHAPE:-oneChat}" \
        --test_env=WORLD_LIMITS="${WORLD_LIMITS:-standard}" --test_env=WORLD_STEPS="${WORLD_STEPS:-300}" \
        --test_timeout=3600 --test_filter=WorldRunTests/testWorldRunsLong > "$LOG" 2>&1
    CHUNK_STATUS=$?
    TESTLOG="$ROOT/bazel-testlogs/submodules/TelegramCore/TelegramCoreTests/test.log"
    cp "$TESTLOG" "$OUT/chunk-$START-$END.test.log" 2>/dev/null
    grep -o "WORLD seed=.*" "$TESTLOG" >> "$OUT/results.txt"
    SUMMARY=$(grep -o "WORLD summary.*" "$TESTLOG" | tail -1)
    echo "$START-$END exit=$CHUNK_STATUS ${SUMMARY:-no summary}" | tee -a "$OUT/summary.txt"
    if [ "$CHUNK_STATUS" -ne 0 ]; then STATUS=1; fi
    START=$((END + 1))
done
echo "seeds: $(wc -l < "$OUT/results.txt"), ok: $(grep -c 'result=ok' "$OUT/results.txt")"
exit $STATUS
