# Event ordering on the local reference

The [previous full run](../isolation/README.md) and these focused executions have separate denominators. The local reference remains at 3c1574a8b6. Only the four Swift observation fixtures named in [snapshot.json](snapshot.json) changed since that run. The Rust probes keep the original immediate schedules and add explicit dependencies between events. These results give no replacement implementation credit.

## Evidence

[Initial run](initial.json) recorded six passing controls and 21 passes in 28 concurrent checks. Three pauses produced the terminal state before dropping. In three folder runs both rows were visible before the read, the final log was empty and zero pulls reached the network fixture. A sponsored-message check also failed. Its first fetched publication arrived after the drain marker and after the late subscription. Waiting for a sequence of queues alone did not establish publication.

[The updated test](ads.rs) awaits the second state before the first drain. In the two subsequent phases it waits for each request before the drain. The expected timeline, packet contents, states and ten-second emission deadline are unchanged. All [12 independent launches](publication.json) used three groups of four processes. They exercise the manually activated path. The automatic activation failure from the full run remains separate.

[Final run](final.json) records one exit per launch. The six controls and three concurrent batches have fixed test IDs. The four clean replays must pass before the 15 modified observations can count as rejected. Only derived event labels, outcomes and log digests are retained.

## Final findings

All six controls passed. The concurrent batches passed 21 of 28 checks. The [folder schedule](folders.md) lost the pull in three of three launches and the original immediate folder test lost one in three. Each failure left an empty log with zero dispatched pulls. The slow call subscriber schedule delivered terminated before dropping to the other subscriber in all three launches. The original confirmation schedule passed three times. A controlled pause demonstrates an ordering that can occur, without establishing its frequency during ordinary use.

The [sponsored-message](ads.md) and [callback](callback.md) checks passed under both automatic and controlled scheduling in this final run. These results do not erase the prior timeouts, missed initial state or unexplained process crash. All 33 Python harness checks passed after updating the fixture inventory test to verify the current snapshot and its link to the earlier one.

## Reproduction

Use a fresh absolute directory on SnapBackSSD for `r`. Follow the [instrumented SwiftPM build](../current-verification.md) after verifying the reference manifest and generated sources. Run from TelegramCoreRust. Preserve failed exit codes and complete each phase separately. Use the recorded Rust fixture digest to distinguish the current probe from the earlier one.

```sh
export CARGO_TARGET_DIR="$r/cargo"
cargo test --offline --locked --features linked --test linked --no-run
python3 -B Roadmap/bounded/snapshot.py
python3 -B Roadmap/bounded/compile.py "$r"
python3 -B Roadmap/bounded/run.py "$r" control
python3 -B Roadmap/bounded/sensitivity.py --check "$r"
python3 -B Roadmap/bounded/run.py "$r" focus
python3 -B Roadmap/bounded/publication.py "$r"
python3 -B Roadmap/bounded/receipt.py "$r" "$r/results.json"
python3 -B Roadmap/bounded/verify.py
python3 -B -m unittest discover
```

The receipt command writes the new run and exits nonzero on any failed schedule. The verifier checks the committed evidence against current inputs and rejects any failed schedule. Unresolved failures stay in the result even when a different schedule passes.
