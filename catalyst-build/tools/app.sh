#!/bin/bash
# --configuration FILE prepares all generated inputs. Without it, reuse a prepared workspace.
set -euo pipefail
repo="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
out="$repo/catalyst-build"
jobs="${JOBS:-8}"
configuration=
launch=1
sign=1
assembly=()
bazel=()
while [ "$#" -gt 0 ]; do
    case "$1" in
        --configuration) configuration="$(cd "$(dirname "${2:?missing configuration JSON}")" && pwd)/$(basename "$2")"; shift ;;
        --jobs) jobs="${2:?missing job count}"; shift ;;
        --bazelrc|--output-user-root) bazel+=("$1" "${2:?missing Bazel path}"); shift ;;
        --classic-icon) assembly+=("$1") ;;
        --profile) assembly+=("$1" "${2:?missing profile}"); shift ;;
        --no-launch) launch=0 ;;
        --no-sign) sign=0; launch=0 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done
case "$jobs" in ''|*[!0-9]*|0) echo "--jobs requires a positive integer" >&2; exit 2 ;; esac
cd "$repo"
bash "$out/tools/patch-tgcalls.sh"
if [ -n "$configuration" ]; then
    python3 "$out/tools/prepare-ios.py" --configuration "$configuration" --jobs "$jobs" ${bazel[@]+"${bazel[@]}"}
    JOBS="$jobs" bash "$out/tools/build-native.sh"
elif [ "${SKIP_GRAPH:-1}" = 0 ]; then
    bash "$out/tools/regen-graph.sh"
    python3 "$out/tools/rule-outputs.py"
fi
overlay="${BIN:-$repo/bazel-bin}"
if [ -z "${BIN:-}" ] && [ -d "$overlay" ] && [ ! -f "$overlay/Telegram/TelegramInfoPlist.plist" ]; then
    # A later Bazel action can retarget its convenience symlink to another configuration.
    bazel_out="$(cd "$overlay/../.." && pwd -P)"
    for candidate in "$bazel_out"/ios_arm64-dbg-*/bin "$bazel_out"/darwin_arm64-dbg/bin; do
        if [ -f "$candidate/Telegram/TelegramInfoPlist.plist" ]; then overlay="$candidate"; break; fi
    done
fi
if [ ! -f "$out/targets.json" ] || [ ! -d "$overlay" ]; then
    echo "A clean checkout needs --configuration FILE. See catalyst-build/README.md." >&2
    exit 1
fi
python3 "$out/gen.py" --bin "$overlay"
mkdir -p "$out/logs"
bash "$out/tools/ninja-locked.sh" -j "$jobs" app 2>&1 | tee "$out/logs/app-compile.log"
bash "$out/tools/ninja-locked.sh" -j "$jobs" link 2>&1 | tee "$out/logs/app-link.log"
if [ "$sign" = 0 ]; then assembly+=(--no-sign); fi
if [ "$launch" = 1 ]; then assembly+=(--launch); fi
python3 "$out/tools/assemble-app.py" --jobs "$jobs" ${assembly[@]+"${assembly[@]}"}
