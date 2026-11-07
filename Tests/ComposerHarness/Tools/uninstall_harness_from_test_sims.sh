#!/bin/bash
# pre_action of the hosted harness test runners. The runners reuse one "BAZEL_TEST_<device>_<os>" simulator
# (REUSE_GLOBAL_SIMULATOR), and installd will NOT replace an installed app whose build number is
# unchanged — the harness is always CFBundleVersion 1 — so without this a run can silently test the
# PREVIOUS build (seen 2026-09-23). Uninstalling first makes the runner's install a fresh one.
#
# HARNESS_TEST_SIMULATOR (the test target's env) names the runner's own simulator, and only it is cleared: an
# uninstall terminates a harness under test, and the Tier 1 and Tier 2 targets run side by side in the full suite.
# Unset, every booted BAZEL_TEST simulator is cleared.
set -u
target="${HARNESS_TEST_SIMULATOR:-}"
xcrun simctl list devices | grep -E "BAZEL_TEST_.*\(Booted\)" | while read -r line; do
  if [ -n "$target" ] && [[ "$line" != "$target ("* ]]; then
    continue
  fi
  udid=$(echo "$line" | grep -oE "[0-9A-F-]{36}")
  xcrun simctl uninstall "$udid" org.telegram.ComposerHarness >/dev/null 2>&1 || true
done
exit 0
