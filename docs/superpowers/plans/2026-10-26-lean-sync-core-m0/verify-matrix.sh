#!/bin/bash
# Usage: bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh
#
# The Lean sync core M0 verification matrix on the worktree's HEAD: the debug app build, TelegramCoreTests and
# PostboxTests, the release_sim_arm64 app build (its .ipa kept as build-input/lean-m0-release-sim.ipa for the size
# comparison), the -Osize/WMO build, then the host targets and the build driver's unit tests. Each step logs to
# build-input/ (gitignored) and prints its exit status; the script's status is the number of failed steps.
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT" || exit 1
BAZEL="$ROOT/build-input/bazel-9.2.0-darwin-arm64"
LOGS="$ROOT/build-input"
FAILED=0

TELEGRAM_CODESIGNING_GIT_PASSWORD="$(grep '^export TELEGRAM_CODESIGNING_GIT_PASSWORD=' ~/.zshrc | head -1 | sed -e 's/^export TELEGRAM_CODESIGNING_GIT_PASSWORD=//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")"
export TELEGRAM_CODESIGNING_GIT_PASSWORD
MAKE=(python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir "$HOME/telegram-bazel-cache")
COMMON=(--configurationPath build-system/appstore-configuration.json
        --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git
        --gitCodesigningType development --gitCodesigningUseCurrent)

step() {  # step <name> <status>
    echo "== $1: exit $2"
    if [ "$2" != 0 ]; then FAILED=$((FAILED + 1)); fi
}

echo "HEAD $(git log --format=%h -1)"

bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build > "$LOGS/lean-m0-debug-build.txt"
step "debug app build" $?
grep -E "Build completed|Build did NOT" "$LOGS/state-sync-build.log" | tail -1

bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test > "$LOGS/lean-m0-test.txt"
step "TelegramCoreTests" $?
grep -E "Executed [0-9]+ tests" "$LOGS/lean-m0-test.txt" | tail -1

"${MAKE[@]}" test "${COMMON[@]}" --target //submodules/Postbox:PostboxTests > "$LOGS/lean-m0-postbox-test.log" 2>&1
step "PostboxTests" $?
grep -E "Executed [0-9]+ tests" bazel-testlogs/submodules/Postbox/PostboxTests/test.log | tail -1

"${MAKE[@]}" build "${COMMON[@]}" --buildNumber=1 --configuration=release_sim_arm64 > "$LOGS/lean-m0-release-build.log" 2>&1
step "release_sim_arm64 app build" $?
grep -E "Build completed|Build did NOT|^ERROR" "$LOGS/lean-m0-release-build.log" | tail -2
# -f: the previous copy keeps Bazel's read-only mode, and a plain cp would fail to replace it.
cp -f bazel-bin/Telegram/Telegram.ipa "$LOGS/lean-m0-release-sim.ipa" || { echo "== the release .ipa was not copied"; FAILED=$((FAILED + 1)); }

"$BAZEL" build Telegram/Telegram --keep_going --announce_rc --features=swift.use_global_module_cache --verbose_failures \
    --remote_cache_async --define=buildNumber=1 --disk_cache="$HOME/telegram-bazel-cache" -c opt --ios_multi_cpus=sim_arm64 \
    --watchos_cpus=arm64_32 '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' \
    --features=swift.opt_uses_wmo --features=swift.opt_uses_osize > "$LOGS/lean-m0-osize-build.log" 2>&1
step "-Osize/WMO build" $?
grep -E "Build completed|Build did NOT|BorrowUtils|Fatal error" "$LOGS/lean-m0-osize-build.log" | tail -2

"$BAZEL" test //third-party/lean-runtime/... //submodules/TelegramCore/SyncCore/... --test_output=errors > "$LOGS/lean-m0-host-tests.log" 2>&1
step "host tests" $?
grep -E "Executed [0-9]+ out of" "$LOGS/lean-m0-host-tests.log" | tail -1

python3 -m unittest discover -s build-system/lean/tests > "$LOGS/lean-m0-driver-tests.log" 2>&1
step "build driver unit tests" $?
tail -1 "$LOGS/lean-m0-driver-tests.log"

echo "== done $(date +%H:%M), $FAILED failed"
exit $FAILED
