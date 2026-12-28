# Verification at `6e7316a65a`

This is the historical procedure. For current work, use the [strict verification commands](current-verification.md). The current reconciliation check rejects repeated IDs and any failure or ignored case, including a failure followed by a pass. The historical retry union below is retained only to explain the published totals.

Run from `submodules/TelegramCoreRust` in the mobile repository. Use the generated local Lean sources, locally installed Rust dependencies, Xcode 27.2, and a fresh directory on the SSD. These commands never fetch dependencies. The reference is the current implementation. No replacement was available.

The first macOS bundle had SHA-256 `d3a98eae1a8bbb2425e192d01948d0deb2c92d75a119592245de86a1b766741d`. After test-only changes to the folder connection and shared network observers, the rebuilt bundle had SHA-256 `9f107aa170bff679357a57d2fc8a7ba3f3e4cf7ecf913f5602f701808f549350`. The simulator executable had SHA-256 `54584734cf350b339951e969c60c14b9babf185d2d9dd4a4aa0e8cf7c099fdf7`. These identify local test executables, which can vary by build path.

The [channel lookup fix](concurrency.md#channel-lookup-fix) and [story reaction fix](concurrency.md#story-reaction-delivery-fix) use the same offline build with the changed production files overlaid in the inventory archive. Historical gap counts below describe the original build.

## Inventory and builds

```sh
r=$(mktemp -d "$PWD/.build/core.XXXXXX")
mkdir "$r/archive"
(cd ../.. && git archive HEAD:submodules/TelegramCore) | tar -xf - -C "$r/archive"
for file in AccountStateManager.swift Core/SyncCoreChannelExecutors.swift Core/SyncCoreExecutors.swift Sync/ChannelPolling.swift; do
  cp "../TelegramCore/Sources/State/$file" "$r/archive/Sources/State/$file"
done
cp ../TelegramCore/Sources/TelegramEngine/Messages/StoryListContext.swift "$r/archive/Sources/TelegramEngine/Messages/StoryListContext.swift"
python3 -B Roadmap/queue.py verify "$r/archive"
python3 -B -m unittest test_runner test_coverage test_traps
offline='(version 1)(allow default)(deny network*)'
export CARGO_TARGET_DIR="$r/cargo"
unset TELEGRAM_CORE_SIMULATOR TELEGRAM_CORE_CANDIDATE TELEGRAM_CORE_LINKED_BUNDLE TELEGRAM_CORE_PROFILES
TELEGRAM_CORE_BRIDGE=1 MACOSX_DEPLOYMENT_TARGET=12.0 sandbox-exec -p "$offline" swift build \
  --build-system native --disable-sandbox --scratch-path "$r/swiftpm" --cache-path "$r/swift-cache" \
  --config-path "$r/swift-config" --security-path "$r/swift-security" --manifest-cache local --skip-update \
  --build-tests --enable-code-coverage --triple arm64-apple-macosx12.0 -Xswiftc -Wwarning \
  -Xswiftc ImplicitStrongCapture --jobs 8
```

For the subsequent focused run, see [the concurrent schedules and failure evidence](concurrency.md). Its runner checks each round independently and does not use the full-run retry union.

## Linked Rust execution

```sh
export TELEGRAM_CORE_LINKED_BUNDLE="$r/swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest"
binary="$TELEGRAM_CORE_LINKED_BUNDLE/Contents/MacOS/TelegramCoreRustPackageTests"
targets=(--test linked --test composer --test reply_record --test secret_state --test suggested_post --test transcription)
linked_contracts() {
  export TELEGRAM_CORE_PROFILES="$r/$1-raw"
  shift
  sandbox-exec -p "$offline" cargo test --offline --locked --features linked --no-fail-fast "$@"
}
linked_contracts discovery "${targets[@]}" -- --list >"$r/discovery.log" 2>&1
idle=netmore_manager::idle_worker_expires_while_a_busy_target_retains_its_worker
linked_contracts idle --test linked -- --exact "$idle" >"$r/idle.log" 2>&1 &
timer_pid=$!
linked_contracts ordinary "${targets[@]}" -- --test-threads=4 --skip _traps:: --skip "$idle" >"$r/ordinary.log" 2>&1
linked_contracts traps --test linked -- --test-threads=1 _traps:: >"$r/traps.log" 2>&1
wait "$timer_pid"
```

Review all failures. The HTTP fixture requires a local listener. Use the following policy for that test and keep any other serial retries in separate directories. Record successes and failures by target and full test name, deduplicating repeat passes. The long-running test deliberately uses the production timer. A log message after 60 seconds is not a second execution.

```sh
loopback='(version 1)(allow default)(deny network*)(allow network-bind network-inbound (local ip "localhost:*"))(allow network-outbound (remote ip "localhost:*"))'
TELEGRAM_CORE_PROFILES="$r/local-raw" sandbox-exec -p "$loopback" cargo test --locked --offline --features linked --test linked -- --exact resources_engine::http_data_returns_only_successful_bodies_and_encodes_the_url_unless_preserved
```

The verification reran the affected tests after rebuilding the adapter. The full ordinary command above includes the restored download test. In this run it was executed separately because the main run had already started.

```sh
folder=r7_folders::foreign_entry_in_the_folder_log_is_dropped_before_the_pull
for pass in 1 2 3; do
  linked_contracts folder --test linked -- --exact "$folder" >"$r/folder-$pass.log" 2>&1
done
linked_contracts recheck --test linked -- --test-threads=3 --skip "$idle" --skip "$folder" \
  net_context:: net_network:: net_fetch_box:: net_log:: net_revalidate netmore_revalidate:: net_shaper:: \
  net_proxy:: netmore_manager:: net_telemetry:: net_misc:: history_preload:: z1_exec_misc:: r7_folders:: >"$r/recheck.log" 2>&1
linked_contracts speechfinal --test transcription -- --test-threads=1 >"$r/speechfinal.log" 2>&1
```

The following serial selections investigated source locations that differed after the full run. The separate logger trap was collected with the first build. The remaining selections used the rebuilt bridge.

```sh
linked_contracts trapcheck --test linked -- --test-threads=1 x6_values_traps::
linked_contracts focus --test linked -- --test-threads=1 z5t_eviction:: input_cache_eviction:: \
  netmore_upload::a_temporary_file netmore_upload::a_growing_file invitations::exported_context \
  story_more_lists:: engine_invite_edges::
linked_contracts disk --test linked -- --test-threads=1 netmore_upload::a_part_that_cannot_be_read netmore_upload::a_held_first_part
linked_contracts missing --test linked -- --test-threads=1 engine_invite_edges::
linked_contracts fresh --test linked -- --test-threads=1 input_cache_eviction::
```

## Profile accounting

Include compatible macOS ordinary profiles from any focused retries in the first list. Use one matching bundle per export. Never pass simulator, standalone, or historical profiles into this union. If a bridge changes, export each set with its exact binary before combining the production LCOV records. Keep the debug abort export separate because LLVM can credit code following a trap.

```sh
find "$r/ordinary-raw" "$r/idle-raw" "$r/local-raw" -name '*.profraw' >"$r/ordinary.list"
find "$r/traps-raw" -name '*.profraw' >"$r/traps.list"
for kind in ordinary traps; do
  xcrun llvm-profdata merge -sparse --num-threads=4 --failure-mode=any --input-files="$r/$kind.list" -o "$r/$kind.profdata"
  xcrun llvm-cov export -format=lcov -skip-expansions -instr-profile="$r/$kind.profdata" "$binary" >"$r/$kind.lcov"
done
python3 -B coverage_report.py --output "$r/ordinary.json" "$r/ordinary.lcov"
python3 -B coverage_report.py --output "$r/combined.json" "$r/ordinary.lcov" "$r/traps.lcov"
python3 -B Roadmap/gaps.py --rust-only "$r/combined.json" "$r/gaps.csv"
python3 -B Roadmap/reconcile.py "$r/gaps.csv" --discovery "$r/discovery.log"
```

To check discovery against execution, append `--execution "$r/ordinary.log" "$r/traps.log" "$r/idle.log"` and the paths to all focused retry logs to the reconciliation command. Capture both streams so Cargo target names accompany test names. The check prints every failed and ignored attempt, rejects unexpected IDs and requires a pass for each discovered macOS test. Direct runs of the linked test binary default to the linked target.

In this run, the ordinary LCOV inputs consisted of 5,156 profiles from the first ordinary run and retries, the idle and story probes, three folder retries, the 177-test bridge selection, the 16-test transcription target, and the four serial selections above. The combined export adds 322 profiles from 29 trap tests and the independent logger trap selection. LLVM returned wrapped negative counts for logger lines 120–125 in the large exports. The isolated trap selection returned one on each line. Only the Debug assertion at 120 is observable there. The optimized extract is the evidence for lines 121–125.

## Standalone reference

```sh
unset TELEGRAM_CORE_LINKED_BUNDLE TELEGRAM_CORE_PROFILES TELEGRAM_CORE_SIMULATOR TELEGRAM_CORE_CANDIDATE
sandbox-exec -p "$offline" python3 -B run.py
sandbox-exec -p "$offline" cargo test --locked --offline --no-fail-fast -- --test-threads=2
sandbox-exec -p "$offline" python3 -B run.py --release
sandbox-exec -p "$offline" cargo test --locked --offline --no-fail-fast --release -- --test-threads=2
```

The logger extract uses the pinned shared getter, flags and initializer, recording network logging transitions through a test-only function. Its optimized fallback observations do not establish integrated file, queue or network behavior. The linked Debug reference checks the exact assertion before that fallback.

## Positive platform probes on the simulator

The checked-in `scripts/flatc` at the macOS checkout root reports 24.12.23. The Bazel genrule rebuilds that version using a pinned CMake 4.1.2 archive. The following offline SwiftPM path uses local generated dependencies and avoids that genrule. Its package graph excludes CloudData. The linked bridge uses the same import condition as production. The Rust cloud test expects absence in the SwiftPM graph, and continues to require a context in the Bazel simulator graph.

With the variables from the build section set, choose an existing booted simulator. The simulator build produced a macOS-style bundle layout, so the following commands package only the built simulator executable and metadata for the simulator XCTest host.

```sh
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
dev=$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer
TELEGRAM_CORE_BRIDGE=1 sandbox-exec -p "$offline" swift build --build-system native --disable-sandbox \
  --scratch-path "$r/sim" --cache-path "$r/swift-cache" --config-path "$r/swift-config" \
  --security-path "$r/swift-security" --manifest-cache local --skip-update --build-tests \
  --enable-code-coverage --sdk "$sdk" --triple arm64-apple-ios16.0-simulator \
  -Xswiftc -Wwarning -Xswiftc ImplicitStrongCapture -Xswiftc -F -Xswiftc "$dev/Library/Frameworks" \
  -Xswiftc -I -Xswiftc "$dev/usr/lib" -Xlinker -F -Xlinker "$dev/Library/Frameworks" \
  -Xlinker -L -Xlinker "$dev/usr/lib" --jobs 6
name=TelegramCoreRustPackageTests
export TELEGRAM_CORE_LINKED_BUNDLE="$r/ios/$name.xctest"
mkdir -p "$TELEGRAM_CORE_LINKED_BUNDLE"
cp "$r/sim/arm64-apple-ios-simulator/debug/$name.xctest/Contents/MacOS/$name" "$TELEGRAM_CORE_LINKED_BUNDLE/"
python3 -B - "$TELEGRAM_CORE_LINKED_BUNDLE/Info.plist" "$name" <<'PY'
import plistlib, sys
from pathlib import Path
name = sys.argv[2]
Path(sys.argv[1]).write_bytes(plistlib.dumps(dict(
    CFBundleExecutable=name, CFBundleIdentifier="org.telegram.contracts.core",
    CFBundleName=name, CFBundlePackageType="BNDL", CFBundleVersion="1",
    CFBundleShortVersionString="1.0", CFBundleSupportedPlatforms=["iPhoneSimulator"],
    MinimumOSVersion="16.0")))
PY
codesign --force --sign - "$TELEGRAM_CORE_LINKED_BUNDLE"
export TELEGRAM_CORE_SIMULATOR="$UDID" TELEGRAM_CORE_PROFILES="$r/ios-raw" CARGO_TARGET_DIR="$r/ios-cargo"
export SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$dev/Library/Frameworks"
export SIMCTL_CHILD_DYLD_LIBRARY_PATH="$dev/usr/lib"
export SIMCTL_CHILD_DYLD_FALLBACK_FRAMEWORK_PATH="$dev/Library/PrivateFrameworks"
cargo test --offline --locked --features linked --test linked -- --ignored --list
cargo test --offline --locked --features linked --test linked -- --test-threads=1 \
  net_misc::download net_misc::app_log net_misc::both_app net_misc::telemetry \
  net_telemetry::recording_policy net_telemetry::managed_reporting net_telemetry::enqueue_stores \
  net_telemetry::reporter_starts z5t_values::the_cloud_backup state_root_small::a_split_test z3e_telemetry_wait::
cargo test --offline --locked --features linked --test linked -- --test-threads=1 \
  z5t_values::reachability z5n_misc::cellular z5n_misc::managed_telemetry synch_app_log:: \
  net_telemetry_store:: net_telemetry::configuration_switches engine_account_data::app_log_events
find "$r/ios-raw" -name '*.profraw' >"$r/ios.list"
xcrun llvm-profdata merge -sparse --failure-mode=any --input-files="$r/ios.list" -o "$r/ios.profdata"
xcrun llvm-cov export -format=lcov -skip-expansions -instr-profile="$r/ios.profdata" "$TELEGRAM_CORE_LINKED_BUNDLE/$name" >"$r/ios.lcov"
python3 -B coverage_report.py --output "$r/ios.json" "$r/ios.lcov"
python3 -B Roadmap/reconcile.py Roadmap/rust-gaps.csv --simulator-lcov "$r/ios.lcov"
```

Only positive line observations at the same pinned source locations are comparable across platforms. The simulator's module denominator differs and the focused run does not measure all simulator behavior.
