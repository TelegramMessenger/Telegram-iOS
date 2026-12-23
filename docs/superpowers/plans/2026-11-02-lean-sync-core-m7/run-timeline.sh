#!/bin/bash
# The truth server's catch-up timeline (M7 Task 0): TruthTimelineTests on one target for a range of seeds.
#   run-timeline.sh TARGET FIRST LAST SHAPE OUTFILE
# TARGET: TelegramCoreTests (old path) or TelegramCoreTestsLeanSyncCore (core path); SHAPE: small or large.
# Writes the test log's `TRUTH timeline` lines to OUTFILE; the summary lines are its last ones.
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT" || exit 1
TARGET="$1"; FIRST="$2"; LAST="$3"; SHAPE="$4"; OUT="$5"
"$ROOT/build-input/bazel-9.2.0-darwin-arm64" test --cache_test_results=no --test_output=errors \
    "//submodules/TelegramCore:$TARGET" --announce_rc --features=swift.use_global_module_cache \
    --verbose_failures --remote_cache_async --define=buildNumber=10000 --disk_cache="$HOME/telegram-bazel-cache" \
    -c dbg --ios_multi_cpus=sim_arm64 --watchos_cpus=arm64_32 \
    '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' --test_timeout=3600 \
    --test_env=TRUTH_TIMELINE_SEEDS="$FIRST-$LAST" --test_env=TRUTH_SHAPE="$SHAPE" --test_env=TRUTH_TIMELINE_TRACE="${TRUTH_TIMELINE_TRACE:-0}" \
    --test_filter=TruthTimelineTests > "$OUT.bazel.log" 2>&1
STATUS=$?
grep -h "TRUTH timeline\|TRUTH trace" "$ROOT/bazel-testlogs/submodules/TelegramCore/$TARGET/test.log" > "$OUT"
grep -E "Executed|error: -\[" "$ROOT/bazel-testlogs/submodules/TelegramCore/$TARGET/test.log" | tail -3
grep "TRUTH timeline summary\|TRUTH timeline problems" "$OUT"
exit $STATUS
