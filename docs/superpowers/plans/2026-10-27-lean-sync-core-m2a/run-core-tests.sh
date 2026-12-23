#!/bin/bash
# Usage: bash docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-tests.sh [CLASS ...]
#
# Runs //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore (the TelegramCore tests with every AccountStateManager
# on the Lean sync core's path, LEAN_SYNC_CORE=1): one bazel test run per CLASS (--test_filter=CLASS), or the whole
# target when none is given. Each run's logs go to build-input/lean-core-tests/<CLASS>.{log,test.log}; the
# `Executed` line and the failures of each are printed. Run run-make.sh test once first: this calls bazel with the
# command line Make.py test uses. Exit status: 0 when every run passed.
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT" || exit 1
OUT="$ROOT/build-input/lean-core-tests"
mkdir -p "$OUT"
TARGET=//submodules/TelegramCore:TelegramCoreTestsLeanSyncCore
TESTLOG="$ROOT/bazel-testlogs/submodules/TelegramCore/TelegramCoreTestsLeanSyncCore/test.log"
if [ "$#" -eq 0 ]; then
    set -- ""
fi
STATUS=0
for CLASS in "$@"; do
    NAME="${CLASS:-all}"
    FILTER=()
    if [ -n "$CLASS" ]; then
        FILTER=(--test_filter="$CLASS")
    fi
    "$ROOT/build-input/bazel-9.2.0-darwin-arm64" test --cache_test_results=no --test_output=errors \
        "$TARGET" --announce_rc --features=swift.use_global_module_cache \
        --verbose_failures --remote_cache_async --define=buildNumber=10000 --disk_cache="$HOME/telegram-bazel-cache" \
        -c dbg --ios_multi_cpus=sim_arm64 --watchos_cpus=arm64_32 \
        '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' \
        --test_timeout=3600 ${FILTER[@]+"${FILTER[@]}"} > "$OUT/$NAME.log" 2>&1
    RUN_STATUS=$?
    # Bazel's test log is read-only, and so is its copy: remove the last run's before copying this one's.
    rm -f "$OUT/$NAME.test.log"
    cp "$TESTLOG" "$OUT/$NAME.test.log" 2>/dev/null && chmod u+w "$OUT/$NAME.test.log"
    EXECUTED=$(grep -E "Executed [0-9]+ tests?," "$OUT/$NAME.test.log" 2>/dev/null | tail -1 | sed -e 's/^[[:space:]]*//')
    echo "$NAME: exit=$RUN_STATUS ${EXECUTED:-no Executed line}"
    grep -E "error: -\[|failed \(" "$OUT/$NAME.test.log" 2>/dev/null | head -20 | cut -c1-400
    grep -E "^ERROR|error: " "$OUT/$NAME.log" | head -10 | cut -c1-400
    if [ "$RUN_STATUS" -ne 0 ]; then STATUS=1; fi
done
exit $STATUS
