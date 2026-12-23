#!/bin/bash
# Usage: bash docs/superpowers/plans/2026-10-26-lean-sync-core-m1a/run-model-diff.sh FIRST LAST OUTDIR [CHUNK]
#        (MODEL_SHAPE=large, MODEL_LIMITS=small in the environment pick the world and the limits)
#
# Differential test 1's long runs: the model server against the truth server on seeds FIRST..LAST
# (ServerModelDifferentialTests.testModelAgreesLong), in chunks of CHUNK seeds (default 1000), one bazel test run per
# chunk; every `MODEL seed=` line goes to OUTDIR/results.txt and each chunk's summary to OUTDIR/summary.txt, a
# mismatch's report to the chunk's test log. Run run-make.sh test once first: it resolves the configuration this bazel
# command line relies on (as run-truth.sh, whose command line this is, with its own environment and filter).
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
        --test_env=MODEL_SEEDS="$START-$END" --test_env=MODEL_SHAPE="${MODEL_SHAPE:-small}" --test_env=MODEL_LIMITS="${MODEL_LIMITS:-standard}" --test_timeout=3600 \
        --test_filter=ServerModelDifferentialTests/testModelAgreesLong > "$LOG" 2>&1
    CHUNK_STATUS=$?
    TESTLOG="$ROOT/bazel-testlogs/submodules/TelegramCore/TelegramCoreTests/test.log"
    cp "$TESTLOG" "$OUT/chunk-$START-$END.test.log" 2>/dev/null
    grep -o "MODEL seed=.*" "$TESTLOG" >> "$OUT/results.txt"
    SUMMARY=$(grep -o "MODEL summary.*" "$TESTLOG" | tail -1)
    echo "$START-$END exit=$CHUNK_STATUS ${SUMMARY:-no summary}" | tee -a "$OUT/summary.txt"
    if [ "$CHUNK_STATUS" -ne 0 ]; then STATUS=1; fi
    START=$((END + 1))
done
echo "seeds: $(wc -l < "$OUT/results.txt"), ok: $(grep -c 'result=ok' "$OUT/results.txt")"
exit $STATUS
