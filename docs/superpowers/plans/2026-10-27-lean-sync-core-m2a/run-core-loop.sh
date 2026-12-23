#!/bin/bash
# Usage: bash docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-loop.sh FIRST LAST OUTDIR
#
# The "20 runs in a row" check on the core path: runs //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore with
# Make.py test once for each N in FIRST..LAST, keeping each run's logs in OUTDIR/run-N/, and stops after the first run
# that fails. A run passes when the bundle's total exists (the "Executed N tests" line right after `Test Suite 'All
# tests' passed|failed`; a run the test timeout kills has none, and its log ends in a per-suite line) and every failed
# test case is one of master's two allowed AppLogEventPrivacyTests cases (M1b's ruling 1), so Make.py's own exit
# status, which those two make 1, is not the criterion. Per-suite "Executed" lines must not count (run-loop.sh's note
# of 2026-10-16).
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT" || exit 1
FIRST="$1"; LAST="$2"; OUTDIR="$3"
ALLOWED="AppLogEventPrivacyTests testOldPersistedEntriesArePurgedWithoutARequest
AppLogEventPrivacyTests testUnscopedLegacyAndTransactionalEnqueueAreDenied"

TELEGRAM_CODESIGNING_GIT_PASSWORD="$(grep '^export TELEGRAM_CODESIGNING_GIT_PASSWORD=' ~/.zshrc | head -1 | sed -e 's/^export TELEGRAM_CODESIGNING_GIT_PASSWORD=//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")"
export TELEGRAM_CODESIGNING_GIT_PASSWORD

for N in $(seq "$FIRST" "$LAST"); do
    OUT="$OUTDIR/run-$N"
    mkdir -p "$OUT"
    START=$(date +%s)
    python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
        test --configurationPath build-system/appstore-configuration.json \
        --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
        --gitCodesigningType development --gitCodesigningUseCurrent \
        --target //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore > "$OUT/make.log" 2>&1
    STATUS=$?
    END=$(date +%s)
    TESTLOG="$(ls -t "$ROOT"/bazel-out/*/testlogs/submodules/TelegramCore/TelegramCoreTestsLeanSyncCore/test.log 2>/dev/null | head -1)"
    rm -f "$OUT/test.log"
    [ -n "$TESTLOG" ] && cp "$TESTLOG" "$OUT/test.log" && chmod u+w "$OUT/test.log"
    TOTAL=$(grep -A1 -E "^Test Suite 'All tests' (passed|failed)" "$OUT/test.log" 2>/dev/null | grep -E "Executed [0-9]+ tests?," | tail -1 | sed -e 's/^[[:space:]]*//')
    if grep -q -- "-- Test timed out" "$OUT/test.log" 2>/dev/null; then
        TOTAL=""
    fi
    FAILED=$(grep -E "^Test Case '-\[[^ ]+ [A-Za-z0-9_]+\]' failed" "$OUT/test.log" 2>/dev/null | sed -E "s/^Test Case '-\[[^.]+\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' failed.*/\1 \2/" | sort -u)
    UNEXPECTED=$(printf '%s\n' "$FAILED" | grep -v '^$' | grep -vxF "$ALLOWED")
    echo "make.py=$STATUS seconds=$((END-START)) total=$TOTAL" > "$OUT/summary.txt"
    printf 'failed:\n%s\n' "$FAILED" >> "$OUT/summary.txt"
    if [ -n "$TOTAL" ] && [ -z "$UNEXPECTED" ]; then
        echo "run $N: pass ($TOTAL)"
    else
        echo "run $N: FAIL or incomplete ($TOTAL)"
        printf '%s\n' "$UNEXPECTED"
        grep -E "error: -\[|failed \(" "$OUT/test.log" 2>/dev/null | head -20
        exit 1
    fi
done
