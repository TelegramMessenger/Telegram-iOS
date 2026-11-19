#!/bin/bash
# The truth server's random sessions on several simulators at once, from a snapshot of the built test bundle.
#
#   run-truth-parallel.sh snapshot DIR [TARGET]
#       Builds TARGET (default TelegramCoreTests; TelegramCoreTestsLeanSyncCore for the core path) with the bazel command
#       line run-truth.sh uses, then copies its runfiles (the test bundle and the patched xctestrunner) into DIR with
#       every symlink resolved, and records the commit and the target in DIR/SNAPSHOT. From then on the runs below do
#       not read the worktree, so it can change while they run. TRUTH_SNAPSHOT_BUILD=0 copies what bazel-bin holds
#       without building (when the last build of TARGET is the commit wanted, and another bazel command is running).
#   run-truth-parallel.sh run DIR FIRST LAST OUTDIR [CHUNK] [WORKERS]
#       Runs TruthSessionTests/testRandomSessionsLong for seeds FIRST..LAST in chunks of CHUNK seeds (default 250) on
#       WORKERS simulators (default 4, iPhone 17 / iOS 26.5, made for the run and deleted after it), each chunk one
#       xctestrunner run with the snapshot's bundle, as the bazel test launcher runs it. TRUTH_SHAPE and TRUTH_TIMING
#       are passed through as run-truth.sh passes them. OUTDIR gets run-truth.sh's files: results.txt (every
#       `TRUTH seed=` line, in seed order), summary.txt (one line per chunk), each chunk's log, and seed-<n>.txt for
#       each failing seed. The target's own test environment (its `env`, LEAN_SYNC_CORE=1 for the core path) is read
#       from the snapshot's launcher and passed too; TRUTH_EXTRA_ENV="K=V,K2=V2" adds more (STATE_SYNC_LOG=1 shows the
#       State log; TRUTH_EXTENSION=1 has the notification extension poll between steps, a second writer). Exit status: 0
#       when every chunk passed.
#
# A jitter run is timing-sensitive and runs under more load here than serially: re-run a seed that fails only here
# with run-truth.sh before calling it a regression.
set -u
MODE="${1:-}"
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"

case "$MODE" in
snapshot)
    DIR="$2"; TARGET="${3:-TelegramCoreTests}"
    cd "$ROOT" || exit 1
    LOG="$DIR.build.log"
    mkdir -p "$(dirname "$DIR")"
    if [ "${TRUTH_SNAPSHOT_BUILD:-1}" = "0" ]; then
        echo "not built: copying what bazel-bin holds" > "$LOG"
    else
    "$ROOT/build-input/bazel-9.2.0-darwin-arm64" build \
        "//submodules/TelegramCore:$TARGET" --announce_rc --features=swift.use_global_module_cache \
        --verbose_failures --remote_cache_async --define=buildNumber=10000 --disk_cache="$HOME/telegram-bazel-cache" \
        -c dbg --ios_multi_cpus=sim_arm64 --watchos_cpus=arm64_32 \
        '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' > "$LOG" 2>&1
    STATUS=$?
    if [ "$STATUS" -ne 0 ]; then
        echo "build failed ($STATUS), log: $LOG"
        grep -E "^ERROR|error: " "$LOG" | head -20
        exit "$STATUS"
    fi
    fi
    RUNFILES="$ROOT/bazel-bin/submodules/TelegramCore/$TARGET.runfiles"
    python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$DIR"
    mkdir -p "$DIR"
    for PART in _main xctestrunner+ rules_python++python+python_3_11_aarch64-apple-darwin rules_apple+; do
        cp -RL "$RUNFILES/$PART" "$DIR/$PART" || exit 1
    done
    echo "commit $(git -C "$ROOT" rev-parse HEAD) dirty=$(git -C "$ROOT" status --porcelain -uno | wc -l | tr -d ' ') target $TARGET $(date +%Y-%m-%dT%H:%M)" > "$DIR/SNAPSHOT"
    cat "$DIR/SNAPSHOT"
    exit 0
    ;;
run)
    ;;
*)
    echo "usage: $0 snapshot DIR [TARGET] | run DIR FIRST LAST OUTDIR [CHUNK] [WORKERS]"
    exit 2
    ;;
esac

DIR="$(cd "$2" && pwd)"; FIRST="$3"; LAST="$4"; OUT="$5"; CHUNK="${6:-250}"; WORKERS="${7:-4}"
TARGET="$(awk '{print $5}' "$DIR/SNAPSHOT")"
BUNDLE_ZIP="$DIR/_main/submodules/TelegramCore/$TARGET.zip"
[ -f "$BUNDLE_ZIP" ] || { echo "no bundle at $BUNDLE_ZIP"; exit 1; }
# The target's own environment, as the bazel launcher passes it: its TEST_ENV line without the TRUTH_ variables the
# launcher was generated with (each chunk sets its own).
TARGET_ENV="$(sed -n 's/^TEST_ENV="\(.*\)"$/\1/p' "$DIR/_main/submodules/TelegramCore/$TARGET" | head -1 | tr ',' '\n' | grep -v '^TRUTH_' | tr '\n' ',')"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
CLAIMS="$OUT/.claims"
python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$CLAIMS"
mkdir -p "$CLAIMS"
: > "$OUT/summary.txt"
echo "snapshot: $(cat "$DIR/SNAPSHOT"); seeds $FIRST-$LAST, chunk $CHUNK, workers $WORKERS, shape ${TRUTH_SHAPE:-small}, timing ${TRUTH_TIMING:-instant}, env ${TARGET_ENV}${TRUTH_EXTRA_ENV:-}" | tee "$OUT/run.txt"

# The chunks, as run-truth.sh cuts them.
CHUNKS=()
START=$FIRST
while [ "$START" -le "$LAST" ]; do
    END=$((START + CHUNK - 1))
    if [ "$END" -gt "$LAST" ]; then END=$LAST; fi
    CHUNKS+=("$START-$END")
    START=$((END + 1))
done

SIMS=()
cleanup() {
    for SIM in "${SIMS[@]:-}"; do
        [ -n "$SIM" ] || continue
        xcrun simctl shutdown "$SIM" >/dev/null 2>&1
        xcrun simctl delete "$SIM" >/dev/null 2>&1
    done
}
trap cleanup EXIT
for W in $(seq 1 "$WORKERS"); do
    SIM="$(xcrun simctl create "TRUTH_PARALLEL_$W" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)" || exit 1
    SIMS+=("$SIM")
    xcrun simctl boot "$SIM" || exit 1
done
# `bootstatus -b` can wait for good on a loaded machine although the simulator reports Booted: give each 300 s, then go
# on (xctestrunner waits for the simulator itself).
for SIM in "${SIMS[@]}"; do
    xcrun simctl bootstatus "$SIM" -b > /dev/null 2>&1 &
    BOOT=$!
    for _ in $(seq 1 300); do
        kill -0 "$BOOT" 2>/dev/null || break
        sleep 1
    done
    if kill -0 "$BOOT" 2>/dev/null; then
        kill "$BOOT" 2>/dev/null
        echo "simulator $SIM: bootstatus still waiting after 300 s, going on"
    fi
done

# One chunk on one simulator: the bazel launcher's steps (TelegramCoreTests' generated script), with the chunk's
# environment in the launch options.
run_chunk() {
    local SIM="$1" RANGE="$2"
    local WORK
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/truth_parallel.XXXXXX")"
    unzip -qq -d "$WORK/bundle" "$BUNDLE_ZIP"
    local XCTEST="$WORK/bundle/$TARGET.xctest"
    local DYLD=""
    if [ -e "$XCTEST/Frameworks/libMainThreadChecker.dylib" ]; then
        DYLD="$XCTEST/Frameworks/libMainThreadChecker.dylib"
    fi
    python3 - "$WORK/launch_options.json" "$RANGE" "$OUT" "${TRUTH_SHAPE:-small}" "${TRUTH_TIMING:-instant}" "$DYLD" "$TARGET_ENV" "${TRUTH_EXTRA_ENV:-}" "${TRUTH_TEST:-TruthSessionTests/testRandomSessionsLong}" <<'PYEOF'
import json, sys
path, seeds, report, shape, timing, dyld, target_env, extra_env, test = sys.argv[1:10]
env = {}
for pair in [p for p in (target_env + "," + extra_env).split(",") if "=" in p]:
    key, value = pair.split("=", 1)
    env[key] = value
env.update({
    "TRUTH_SEEDS": seeds, "TRUTH_REPORT_DIR": report, "TRUTH_SHAPE": shape, "TRUTH_TIMING": timing,
    "DYLD_INSERT_LIBRARIES": dyld,
})
json.dump({"startup_timeout_sec": 150, "env_vars": env, "tests_to_run": [test]}, open(path, "w"))
PYEOF
    mkdir -p "$WORK/output"
    (cd "$DIR/_main" && RUNFILES_DIR="$DIR" "../xctestrunner+/ios_test_runner" -v --work_dir="$WORK/work" \
        --test_bundle_path="$XCTEST" --output_dir="$WORK/output" --test_type=xctest \
        --launch_options_json_path="$WORK/launch_options.json" \
        test --platform=ios_simulator --id="$SIM") > "$OUT/chunk-$RANGE.test.log" 2>&1
    local STATUS=$?
    python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$WORK"
    local SUMMARY
    SUMMARY=$(grep -o "TRUTH summary.*" "$OUT/chunk-$RANGE.test.log" | tail -1)
    echo "$RANGE exit=$STATUS ${SUMMARY:-no summary}" >> "$OUT/summary.txt"
    echo "$RANGE exit=$STATUS ${SUMMARY:-no summary} $(date +%H:%M)"
}

# Each worker claims the next unclaimed chunk (mkdir is atomic) until none is left.
worker() {
    local SIM="$1"
    for RANGE in "${CHUNKS[@]}"; do
        if mkdir "$CLAIMS/$RANGE" 2>/dev/null; then
            run_chunk "$SIM" "$RANGE"
        fi
    done
}
PIDS=()
for SIM in "${SIMS[@]}"; do
    worker "$SIM" &
    PIDS+=("$!")
done
for PID in "${PIDS[@]}"; do
    wait "$PID"
done

# run-truth.sh's files, in seed order. A line split by another line of the log (the test case's own) keeps its seed.
grep -h -o "TRUTH seed=[0-9]* .*" "$OUT"/chunk-*.test.log | sort -t= -k2 -n > "$OUT/results.txt"
python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$CLAIMS"
STATUS=0
if grep -qv " exit=0 " "$OUT/summary.txt"; then STATUS=1; fi
if grep -q "failing=[1-9]" "$OUT/summary.txt"; then STATUS=1; fi
echo "seeds: $(wc -l < "$OUT/results.txt" | tr -d ' '), ok: $(grep -c 'result=ok' "$OUT/results.txt"), chunks failed: $(grep -cv ' exit=0 ' "$OUT/summary.txt")"
exit $STATUS
