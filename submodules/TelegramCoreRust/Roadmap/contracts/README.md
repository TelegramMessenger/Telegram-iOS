# Offline edit, draft, send, pin and filter contracts

The [input chain](snapshot.json) starts at the [bounded snapshot](../bounded/snapshot.json). Before edits, all 1,732 input hashes matched. Only five Rust test files and five Swift observers changed in that inventory. Discovery preserved all 4,420 IDs in the reference ledger and added seven. The chain checks the original bounded snapshot, initial and final failures, and publication receipt by digest. The historical verifier still expects its original checkout. Run the verifier here for the current tree.

## Results

[Recorded schedules and replay checks](results.json) cover one serial launch and two five-thread launches of all seven additions, with 21 passes. All 25 earlier contracts from the same five modules passed with five threads. All 34 Python harness tests passed. The same synthetic stores and scripted transport were used with external networking denied.

- 0135 observed one applied completion, a Postbox version change from 0 to 1, server text and italic range, and no version or content change after refusal. The test checks both pending values and both request bodies.
- 0179, 0239 and 0327 covered a chat and a topic. After the clear upload drained, the fetched draft at the recorded clear time stayed absent. The next second restored the new draft. Each schedule recorded one clear request, empty subsequent upload logs, preserved media, both scroll indexes, opaque bytes and an unchanged sibling.
- 0290 mapped scheduled 7 to cloud 70 with one sent-ID batch and kept three unrelated rows.
- 0301 checked pin and unpin on separate synthetic stores with nonempty replies. Each public subscription delivered the initial rows and the targeted change. The unrelated row retained its original tags.
- 0317 and 0327 checked both disposal orders. The first disposal stayed silent, the last exposed the renamed filter, and only the explicit rename changed the pending sync operation.

Each unchanged replay passed before evaluating the [24 individual faults](changes.json). All 24 triggered assertion failures in the Rust module. The fault triples identify the zero-based batch, path into the response array, and replacement value. These are observation replay controls. They do not exercise production mutations, arbitrary timing, candidate parity or the full suite. The [earlier ordering failures](../bounded/README.md) remain open.

## Build history

The shared incremental SwiftPM build used the existing bounded-90ee cache. The first invocation exited 1 because the new edit binding inferred an optional manager. Swift also reported that the input changed during compilation. The second exited 1 because the draft channel initializer lacked username. With an explicit manager type and nil username the third invocation completed, producing the single shared test bundle. An early Cargo listing was superseded after the fixtures settled. The final listing and all executions used the completed test sources. No focused runtime failure occurred.

## Reproduce

From TelegramCoreRust, run the [instrumented offline build](../current-verification.md) with the existing cache root in place of its fresh SwiftPM scratch root. Use a fresh results directory and link only that build directory. The snapshot and receipt commands without arguments verify the saved records. The exercise commands use exact IDs and write new logs.

```sh
r=$(mktemp -d "$PWD/.build/contracts.XXXXXX")
ln -s "$PWD/.build/bounded-90ee/swiftpm" "$r/swiftpm"
python3 -B Roadmap/contracts/snapshot.py
python3 -B Roadmap/contracts/exercise.py "$r" linked-list
for phase in serial parallel repeat neighbors; do
  python3 -B Roadmap/contracts/exercise.py "$r" "$phase"
done
python3 -B Roadmap/contracts/controls.py "$r"
python3 -B Roadmap/contracts/receipt.py
python3 -B -m unittest discover
```

To check a fresh run without replacing the saved receipt, run the following command.

```sh
PYTHONPATH=Roadmap python3 -B -c 'import sys; from contracts.receipt import Path, check, receipt; print(check(receipt(Path(sys.argv[1]))))' "$r"
```
