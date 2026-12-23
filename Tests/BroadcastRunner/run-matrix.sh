#!/bin/bash
# The broadcast matrix with the new player (broadcast Plan 5): tools/cli/run-broadcast-baseline.sh with the runner as its
# CLI, 5 repetitions, 2 at a time. The listener scenarios go into <dir>/listener-<label>, unified into
# <dir>/unified-<label>, because unified is compared on its four controller keys only. Resumes: existing reports are
# skipped. About 45 min for the listener cells and 20 for unified.
#
# From the repository root, after `./build-input/bazel-9.2.0-darwin-arm64 build //Tests/BroadcastRunner:broadcast_runner`:
#   Tests/BroadcastRunner/run-matrix.sh /tmp/broadcast-player a
#   Tests/BroadcastRunner/run-matrix.sh /tmp/broadcast-player b
#   CLI=submodules/TgVoipWebrtc/tgcalls/tools/cli
#   python3 $CLI/broadcast_report.py compare $CLI/broadcast-baseline /tmp/broadcast-player/listener-a \
#       --confirm /tmp/broadcast-player/listener-b
#   python3 $CLI/broadcast_report.py compare $CLI/broadcast-baseline /tmp/broadcast-player/unified-a \
#       --confirm /tmp/broadcast-player/unified-b \
#       --metrics video.unified.startMs,video.unified.stallCount,video.unified.stallMs,video.unified.latencyMedianMs
#
# Expected today: the listener compare exits 0. The unified one exits 1 with exactly one line,
# `unified-wifi-events video.unified.stallMs` (259-311 ms measured, an accepted difference: CLAUDE.md, "Results").
# Any other failing line is a regression.

set -euo pipefail

if [ $# -lt 2 ]; then
    echo "usage: $0 <dir> <label> [scenario ...]" >&2
    exit 2
fi
DIR=$1
LABEL=$2
shift 2
SCENARIOS=("$@")
if [ ${#SCENARIOS[@]} -eq 0 ]; then
    SCENARIOS=(audio tiles handoff unified)
fi

SCRIPT=submodules/TgVoipWebrtc/tgcalls/tools/cli/run-broadcast-baseline.sh
RUNNER=./bazel-bin/Tests/BroadcastRunner/broadcast_runner

for scenario in "${SCENARIOS[@]}"; do
    if [ "$scenario" = unified ]; then
        out="$DIR/unified-$LABEL"
    else
        out="$DIR/listener-$LABEL"
    fi
    "$SCRIPT" --cli "$RUNNER" -r 5 -j 2 --only "$scenario" -o "$out"
done
