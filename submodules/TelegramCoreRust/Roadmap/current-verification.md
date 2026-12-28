# Current reference verification

Run from the TelegramCoreRust directory on SnapBackSSD, with the local dependencies and generated SwiftPM sources already installed. The tested checkout is `3c1574a8b61b3bdbf023c4633292e8b2f4daa09a`. The tracked TelegramCore tree is `36dead14b7773ce586cce1d6747e0e354a560d28`. Keep the local warning override intact. The packet catalog uses the committed manifest. The execution fingerprint separately includes the working manifest and the generated Swift bindings.

## Reproduce

Use a fresh output root. The following commands are for zsh on the reference Mac. Commands that run a failing test return nonzero. Retain each exit code and complete the independent phases. Do not append new attempts to an existing phase.

```sh
mkdir -p .build
r=$(mktemp -d "$PWD/.build/measurement.XXXXXX")
offline='(version 1)(allow default)(deny network*)'
python3 -B Roadmap/source_inventory.py "$r/catalog.csv"
python3 -B Roadmap/gap_inventory.py --check
python3 -B -m unittest test_current test_coverage test_runner test_traps
TELEGRAM_CORE_BRIDGE=1 MACOSX_DEPLOYMENT_TARGET=12.0 sandbox-exec -p "$offline" swift build \
  --build-system native --disable-sandbox --scratch-path "$r/swiftpm" --cache-path "$r/swift-cache" \
  --config-path "$r/swift-config" --security-path "$r/swift-security" --manifest-cache local --skip-update \
  --build-tests --enable-code-coverage --triple arm64-apple-macosx12.0 -Xswiftc -Wwarning \
  -Xswiftc ImplicitStrongCapture --jobs 8
python3 -B Roadmap/measure.py "$r" diagnostic
python3 -B Roadmap/measure.py "$r" stress
python3 -B Roadmap/measure.py "$r" linked
PYTHONPATH=Roadmap python3 -B -c 'import sys; from measure import *; sys.exit(finish(launch(Path(sys.argv[1]), "range-traps", commands("linked")[:7] + ["--test","linked","--","--show-output","--test-threads=1","laste_crash::"])))' "$r"
python3 -B Roadmap/measure.py "$r" debug
python3 -B Roadmap/measure.py "$r" release
python3 -B Roadmap/range_profiles.py "$r" "$r/range-profiles.json"
python3 -B Roadmap/account_checks.py "$r"
python3 -B Roadmap/location_checks.py "$r" "$r/focused.json"
python3 -B Roadmap/state_checks.py "$r" "$r/state-final.json"
python3 -B Roadmap/sparse_checks.py "$r"
python3 -B Roadmap/sparse_checks.py "$r" --concurrent
PYTHONPATH=Roadmap python3 -B -c 'import sys; from measure import *; sys.exit(finish(launch(Path(sys.argv[1]), "sparse-diagnostic", commands("linked")[:7] + ["--test", "linked", "--", "--show-output", "--exact", "z4_sparse::lean_core_keeps_placeholders_when_fill_closes_nothing"])))' "$r"
python3 -B Roadmap/export_current.py "$r"
python3 -B Roadmap/packet_report.py "$r" "$r/packets.csv"
binary=$(sed -n 's/^ *Running tests\/linked.rs (\(.*\))$/\1/p' "$r/linked-list/cargo.log")
python3 -B Roadmap/channel_controls.py "$r" "$binary" > "$r/controls.log"
python3 -B Roadmap/fixture_controls.py "$r" "$binary" --capture
python3 -B Roadmap/observation_sweep.py "$r" "$r/sweep.csv"
python3 -B Roadmap/trace_review.py "$r" "$r/sweep.csv"
python3 -B Roadmap/rpc_checks.py "$r" "$r/rpc.csv"
python3 -B Roadmap/request_counts.py "$r" "$r/request-counts.csv"
python3 -B Roadmap/verify_current.py "$r" "$r/evidence.csv"
python3 -B Roadmap/finding_register.py "$r" "$r/evidence.csv" "$r/documents.csv"
python3 -B Roadmap/verify_record.py
```

The linked phase runs ordinary cases with five test threads and a loopback-only HTTP fixture. Traps run serially. The real idle deadline runs separately for 1,220 seconds. Only their three profile directories enter the macOS export. The stress phase selects the original 42 full IDs with `--exact` in each round. The linked and standalone passes, the independent sensitivity replay and the simulator run use separate logs. For the simulator, follow the [offline simulator procedure](verification.md#positive-platform-probes-on-the-simulator) with the same scratch root and an existing booted device. Do not add simulator profiles to either macOS export.

The strict export on this revision fails for two zero-byte files. For a clearly labeled diagnostic only, run `python3 -B Roadmap/export_current.py "$r" --diagnostic` after recording the failure, followed by the packet report. This preserves the empty-file list, consumes every nonempty profile and does not add the separate continuous crash profiles. The source and execution verifier still fails. The `sparse-diagnostic` and `range-traps` commands are independent diagnostics and have no vote in ordinary results.

For this snapshot the final linked phases ran under `$r/final` with symlinks to the unchanged standalone, catalog and binary directories. The simulator ran under `$r`. The observation sweep was processed in disjoint chunks with `--diagnostic-limit` and `--earlier` before the final exact-ID check. The single command above processes the same set without intermediate files. To create a compact record, set `report=$(mktemp -d "$r/report.XXXXXX")` after the independent commands have produced their logs and ledgers. Run `python3 -B Roadmap/archive_current.py "$r/final" "$r" "$report"` using the two roots or pass the same root twice for a fresh single-directory run. Save both simulator cargo groups, discovery and the historical reconciliation output to `$r/simulator.log`. The archive requires the same diagnostic phases as this snapshot. It records file digests and preserves failures. `verify_record.py` checks the supplied compact snapshot without build artifacts. A nonzero result is expected for the recorded failures and open semantic reviews.

## Evidence and limits

- `source_inventory.py` checks the tracked files against the packet hashes and emits Swift parser locations plus syntactic review prompts for API visibility, optional chaining, short circuits, conditional compilation and related constructs. The latter pass is lexical. It can include comments, strings and type annotations and miss multiline or implicit behavior. Locations are review prompts, never a behavioral percentage. A catalog row number starts at one after the CSV header.
- `gap_inventory.py` preserves historical dispositions and maps the old lines to the current revision. `packet_report.py` compares those coordinates with the fresh linked export. Neither file treats disappearance of a missed line as proof of the corresponding outcome.
- `outcomes.tsv` describes reviewed contracts. `witnesses.tsv` links individual source obligations to Rust checks. Other assertion locations in the execution ledger are static search results, including local helpers. They do not prove that every assertion ran. A batch records the suite name and the actual input and observation arrays before comparison. A successful Cargo result is required separately. Two intentional range failures unwind before batch serialization. Their separate show-output capture must contain the exact fatal diagnostic for each ID, in addition to each original passing result. The ledger labels them as supplemental diagnostics and reports zero serialized batches.
- `fixture_controls.py` replays the captured response to the real Rust equality assertion and perturbs one fixture at a time. The assertion must fail for that fixture ID. `channel_controls.py` changes selected request bytes, identities, state and events. These simulated faults exercise the oracle. They do not establish production mutation coverage or candidate parity.
- `observation_sweep.py` replays the recorded adapter calls in order, then changes the first leaf of the first observation. A changed result may be outside a type's ordinary range. A panic during conversion is recorded separately from an assertion failure. A survivor requires review and is never a passing sensitivity result. The candidate trap protocol intentionally differs and cannot consume a captured Swift trap directly. The control checks the exact Rust-generated inputs before returning any observations. A time-dependent input or assertion can diverge on an unchanged replay.
- `trace_review.py` runs two supplementary Rust checks on unchanged real responses and individually challenges ten surviving observations. The discussion check validates every request byte for group 42, forum 43, absent network requests and the distinct thread IDs. The call check distinguishes rejected state blocks from unsuccessful participant cleanup. These checks use the logged reference data. They leave the original sensitivity result unchanged.
- `verify_current.py` requires a fresh source fingerprint, exact discovery, matching command lines, successful exits, nonempty observations, all stress rounds, fixture checks and complete reviewed coverage. An incomplete review exits nonzero even after successful execution. The case and source review denominators remain separate. Unknown API outcomes, system-only paths, production races, alternate build graphs and future candidate parity remain open.
