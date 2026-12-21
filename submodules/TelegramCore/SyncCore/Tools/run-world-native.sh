#!/bin/bash
# Usage: submodules/TelegramCore/SyncCore/Tools/run-world-native.sh FIRST LAST [account|oneChat|channels|priority|one|oneFresh|oneOvertake] [small|standard] [STEPS] [history|plain]
#    or: submodules/TelegramCore/SyncCore/Tools/run-world-native.sh FIRST LAST historySpaces [STEPS] [none|noThreadValidation|dropTagId]
#
# The Lean world runs (Model.worldRun) natively on the Mac: the same loop, shapes, limits and pass condition as
# WorldRunTests.testWorldRunsLong, without the simulator (20,000 seeds in about a minute). Builds the runner with lake
# and the Lean toolchain Bazel pinned (LEAN_TOOLCHAIN overrides it). Prints one WORLD line per seed and a summary;
# exits non-zero if any seed fails.
set -eu
PACKAGE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$PACKAGE/../../.." && pwd)"
if [ -z "${LEAN_TOOLCHAIN:-}" ]; then
    LEAN_TOOLCHAIN="$("$ROOT/build-input/bazel-9.2.0-darwin-arm64" info output_base 2>/dev/null)/external/+http_archive+lean_toolchain"
fi
[ -x "$LEAN_TOOLCHAIN/bin/lake" ] || { echo "no Lean toolchain at $LEAN_TOOLCHAIN (build the SyncCore targets once, or set LEAN_TOOLCHAIN)" >&2; exit 2; }
cd "$PACKAGE"
PATH="$LEAN_TOOLCHAIN/bin:$PATH" lake build world-main >&2
exec "$PACKAGE/.lake/build/bin/world-main" "$@"
