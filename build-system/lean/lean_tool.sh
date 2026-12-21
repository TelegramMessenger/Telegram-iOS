#!/bin/bash
# Runs one of the pinned Lean release's tools in the source tree, for `bazel run` (SyncCore's :lake and
# :generate_swiftpm), so that nothing outside Bazel needs a Lean of its own.
#   lean_tool.sh <the release's bin/lean, as a runfiles path> <directory, relative to the workspace> <command> [args...]
# The release is the directory bin/lean really sits in (Bazel's extracted lean_toolchain repository): its bin/ goes
# first on PATH and LEAN_TOOLCHAIN names it, so `lake`, `lean` and generate-swiftpm.sh all take that release.
set -euo pipefail

lean_path="$1"
directory="$2"
shift 2

runfiles="${RUNFILES_DIR:-$0.runfiles}"
lean="$runfiles/$lean_path"
[ -e "$lean" ] || { echo "lean_tool.sh: no $lean_path in $runfiles" >&2; exit 1; }
toolchain="$(cd "$(dirname "$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$lean")")/.." && pwd)"

[ -n "${BUILD_WORKSPACE_DIRECTORY:-}" ] || { echo "lean_tool.sh: run it with bazel run" >&2; exit 1; }
cd "$BUILD_WORKSPACE_DIRECTORY/$directory"
export LEAN_TOOLCHAIN="$toolchain"
export PATH="$toolchain/bin:$PATH"
exec "$@"
