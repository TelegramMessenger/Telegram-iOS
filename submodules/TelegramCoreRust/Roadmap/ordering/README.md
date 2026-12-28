# Call delivery and folder synchronization

The [fixed reference](results.json) passed all 34 original schedules, five additional six-process stress groups, 77 neighboring linked cases and 34 Python checks. Four unchanged control replays passed. All 15 isolated faults triggered Rust assertion failures. Each scheduled execution counted once. The [historical seven failures](../bounded/final.json) remain unchanged.

| Schedule | Prior production with revised observer | Fixed original groups | Fixed stress |
|---|---:|---:|---:|
| Paused dropping subscriber | 0/3 | 3/3 | 5/5 |
| Coalesced foreign entry and pull | 0/3 | 3/3 | 5/5 |
| Immediate folder startup | 2/3 | 3/3 | 5/5 |

## Regression and fixes

Before building either production change, the two updated Swift test objects were relinked with the previous bundle's production objects. The pause had waited for a later subscriber to receive termination before letting dropping finish. Serial delivery would make that wait circular. The new checkpoint releases the held discard, waits until the scripted transport has returned from delivering the reply, and samples ringing states on the manager queue. On that queue the sample runs inline. Elsewhere it queues behind the delivered reply. Both waits share the original 20-second deadline. The recorded discard checkpoint falls inside every paused interval. The original Rust checks still require dropping before termination.

On old production, all three slow runs delivered termination first and three coalesced runs lost the pull. One immediate startup also lost it. Replaying those nine original observations through the exact bounded probe used on fixed production reproduced all nine outcomes. The earlier probe and the final probe have separate binary digests.

- **TelegramCore/Sources/State/CallSessionManager.swift** defers confirmation and discard callbacks onto the manager's serial dispatch queue. A per-call publication queue drains a snapshot of both subscriber groups before a reentrant publication. Signal disposal still guards callbacks.
- **TelegramCore/Sources/TelegramEngine/Peers/ChatListFiltering.swift** reads the whole coalesced range. It removes foreign entries in the transaction before sending the oldest valid sync and restricts answer cleanup to valid indices. Foreign-only ranges retain the existing commit path. Each fixed observation saw one pull with no foreign entry remaining at dispatch.

## Verification and files

One shared offline incremental SwiftPM build used the [reference flags](../current-verification.md) and the existing bounded-90ee cache. All tests used synthetic accounts. The [input chain](snapshot.json) covers the two changed source rows in `Roadmap/files.csv` and observers `SwiftTests/TelegramCoreRustTests/LinkedCallsRinging.swift` and `OfflineAccountCase.swift`. The historical [contract snapshot](../contracts/snapshot.json) and its receipts remain separate. The current verifier in `Roadmap/contracts/snapshot.py` checks both generations. The receipt readers in `Roadmap/contracts/full.py` and `receipt.py` select the historical generation explicitly.

This directory contains the scheduling, neighbor, old-trace replay and verification scripts, the input snapshot and compact results. From TelegramCoreRust run `python3 -B Roadmap/ordering/verify.py` and `python3 -B -m unittest discover`. The earlier 4,427-case full run and its coverage predate these fixes. This check did not repeat the full suite or establish parity with a replacement backend.
