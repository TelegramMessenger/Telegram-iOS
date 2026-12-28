# Postbox transaction lifetime guard review

The pre-review D04 lifetime row in `reports/reachability.csv` listed 79 missed lines in `Postbox/Sources/Postbox.swift`. Source review found an ordinary data-dependent branch at 1301–1302 and 77 lines whose nil-owner path requires a transaction that is still undisposed. The isolated RL01 profile recorded two predicate visits at 1287 and one hit each at 1301 and 1302. Only these two verified hits were removed from the existing skip list.

## Owner release and cancellation

`Transaction.postbox` is weak at 32. The only initializer call is 4926, inside `PostboxImpl.internalTransaction`. The implementation is the active receiver across the callback at 4928 and the commit sequence at 4929–4931. Returning the transaction to the caller leaves `disposed` set at 4930 before any normal result delivery at 5008–5009. Even an `afterCommit` callback runs after that assignment at 4950–4956. Dropping the public `Postbox` wrapper releases its queue-local reference (`Postbox.swift:6366–6367, 6404–6421`, `SSignalKit/SwiftSignalKit/Source/QueueLocalObject.swift:16–20`). The in-flight implementation still owns its work through 4966–4970 or 4994–4998.

`Transaction.messageExists` has no disposal assertion at 75–80. VCK01 already observes the same seeded message as present during the transaction and absent after the implementation has been released. The same fixture retains its three late history completions (5058–5063, 5133–5138, 5156–5161) and hidden-chat action disposal (5999–6005). Its observations and Rust expectation stay the same.

Canceling a `transactionSignal` subscription before its queued body runs still allows that body to execute and commit. The signal queues the body at 4981–4985. Its meta disposable disposes the body's returned action when set at 4969, even if cancellation predates that assignment (`SSignalKit/SwiftSignalKit/Source/Disposable.swift:107–130`). The canceled subscriber suppresses next and completion. Cancellation therefore supplies a deterministic observation point without opening an undisposed nil-owner path.

## Reachable branch and registration

The conformance runner registers `tests/domains/reach_lifetime.rs` as `reach_lifetime`. The probe dispatches `reachlifetime` to `reachlifetime(op, box, directory)`. Case `RL01` is `reach_lifetime::cancelled_transaction_signal_commits_pins_and_chat_count_skips_missing_peer`.

The adapter starts and disposes the subscription on the Postbox queue before the enqueued body can run. The body writes one peer and pins it alongside a second ID with no peer record. Neither requires a raw database write. `ChatListTable.swift:238–256, 424–437` applies both pins at commit. `ChatListIndexTable.swift:11–23` supplies an index for a pin without history, and `ChatListTable.swift:750–765` passes both message-type rows to the count predicate. In `Postbox.swift:1286–1302`, the present peer counts and the missing peer takes 1301–1302. The predicate's explicit inclusion list is empty, so the fallback at 1305–1310 cannot count the missing peer. A following real transaction reads the raw disposal and subscriber events, sorted chat-list IDs, missing peer ID, and count. Independent Rust wrong-output controls change each of those fields in turn, including spurious next and completion events.

## Line-by-line outcomes

For each **blocked** row, the listed assertion runs before the weak lookup. Releasing the owner after the transaction encounters that assertion in the Debug probe. `getHole` also requires the Postbox queue at 144, and `MessageHistoryHoleIndexTable.containing(id:)` returns a nonoptional dictionary at 258, so an empty lookup cannot take 148. The trap at 1663 is specifically preceded by a `precondition` at 1661. The probe leaves the disposal flag under production control.

| Missed lines | `Transaction` operation | Source outcome |
| --- | --- | --- |
| 71–72 | `addMessages` | Blocked at 67, empty ID map |
| 148 | `getHole` | Blocked at 145, empty holes map |
| 167 | `getHoles` (range) | Blocked at 165, empty index set |
| 191 | `getCustomTagHoles` | Blocked at 189, empty index set |
| 359–360 | `messageIdsForGlobalIds` | Blocked at 355, empty IDs |
| 367–368 | `failedMessageIds` | Blocked at 363, empty IDs |
| 383–384 | `getAllUnsentAndFailedMessageIds` | Blocked at 379, empty IDs |
| 554–555 | `applyInteractiveReadMaxIndex` | Blocked at 550, empty IDs |
| 568–569 | `applyOutgoingReadMaxIndex` | Blocked at 564, empty IDs |
| 676 | `getPeerChatListInclusion` | Blocked at 672, `.notIncluded` |
| 684 | `getAssociatedPeerIds` | Blocked at 680, empty peers |
| 709 | `messageIdsInRange` | Blocked at 707, empty IDs |
| 728 | `messageIndicesWithTag` | Blocked at 725, empty indices |
| 742 | `messageIndicesInThread` | Blocked at 739, empty indices |
| 763–764 | `getChatListPeers` | Blocked at 759, empty peers |
| 772–773 | `getUnreadChatListPeerIds` | Blocked at 768, empty IDs |
| 814 | `getPeerIdsAndNotificationSettingsWithBehaviorTimestampLessThanOrEqualTo` | Blocked at 812, empty settings |
| 855–856 | `getContactPeerIds` | Blocked at 851, empty IDs |
| 864–865 | `isPeerContact` | Blocked at 860, `false` |
| 903–904 | `getRecentPeerIds` | Blocked at 899, empty IDs |
| 957–958 | `getItemCollectionsInfos` | Blocked at 953, empty infos |
| 971–972 | `getItemCollectionItems` | Blocked at 967, empty items |
| 986–987 | `getCollectionsItems` | Blocked at 976, empty collections |
| 1029–1030 | `searchItemCollection` | Blocked at 1006, empty items |
| 1048–1049 | `getOrderedListItemIds` | Blocked at 1044, empty IDs |
| 1057–1058 | `getOrderedListItems` | Blocked at 1053, empty items |
| 1135 | `filterStoredMessageIds` | Blocked at 1131, empty ID set |
| 1143 | `filterStoredMediaIds` | Blocked at 1139, empty ID set |
| 1176–1177 | `operationLogGetNextEntryLocalIndex` | Blocked at 1172, zero |
| 1195–1196 | `operationLogRemoveEntry` | Blocked at 1191, `false` |
| 1249–1250 | `getPinnedItemIds` | Blocked at 1245, empty IDs |
| 1265–1266 | `getTotalUnreadState` | Blocked at 1261, empty absolute and filtered counters |
| 1272 | `getChatCountMatchingPredicate` | Blocked at 1270, zero |
| 1301–1302 | `getChatCountMatchingPredicate` | Reachable through a chat-list row with no peer record, `false` |
| 1320–1321 | `enumerateMediaMessages` | Blocked at 1316, two empty maps and no next bound |
| 1329–1330 | `enumerateMedia` | Blocked at 1325, two empty maps and no next bound |
| 1343–1344 | `searchMessages` | Blocked at 1339, empty messages |
| 1358–1359 | `unorderedItemListDifference` | Blocked at 1354, nil metadata and empty change lists |
| 1367–1368 | `unorderedItemListApplyDifference` | Blocked at 1363, `false` |
| 1376–1377 | `getAllNoticeEntries` | Blocked at 1372, empty notices |
| 1385–1386 | `getNoticeEntry` | Blocked at 1381, nil |
| 1438 | `runLegacyMessageCounterConversion` | Blocked at 1436, `false` |
| 1608 | `getMessageIndicesWithTag` | Blocked at 1606, empty indices |
| 1620 | `getMessages` | Blocked at 1618, empty messages |
| 1628 | `getMessagesWithThreadId` | Blocked at 1626, empty messages |
| 1636 | `getMessagesWithCustomTag` | Blocked at 1634, empty messages |
| 1663 | `getMessagesHistoryViewState` | Blocked at 1661, nil-owner precondition failure |
| 1737 | `getChatListNamespaceEntries` | Blocked at 1735, empty entries |
| 1745 | `getTopChatListEntries` | Blocked at 1743, empty entries |
| 1766 | `getTopChatListIndices` | Blocked at 1764, empty indices and no hole |

## Focused conformance

All 15 tests passed in a single serial run using the offline Swift Debug probe on synthetic stores. The selection included RL01 with its six wrong-output checks, VCK01, the existing queued-suspension case, eight filegaps tests and four queued delivery and cancellation cases. The original ViewChecks and Filegaps fixtures are unchanged. The common operation dispatch table offsets the additional Swift code. Across the adapter the line count went from 37,814 to 37,788.

For both the custom and cached representation signal, Rust checks that the active context keeps the owner alive before the queue barrier opens and that the owner releases after the queue drains. Canceling before delivery emits only the initial incomplete zero-size value, leaves the exact input bytes at the temporary source and creates no cache file. Allowing delivery emits the initial value, a complete four-byte value and completion, moves the bytes into the cache and removes the source. These paired outcomes do not demonstrate execution of the weak-owner fallback at MediaBox.swift 1654–1655 or 1848–1849.

Run from PostboxRust with an isolated debug probe in `POSTBOX_SWIFT`, the Swift backend and fresh evidence directories.

```sh
cargo test --locked --offline --test conformance -- --test-threads=1 reach_media:: reach_lifetime:: filegaps:: view_checks::history_signals_complete mediagaps::mediagaps_queued
```

A preliminary build used a changing adapter file list while the filesystem draft was withdrawn. No execution result was taken from that build. The [filesystem review](reach-filesystem.md) and [unused-code audit](reach-unused.md) describe the remaining scope. The [prior timeouts and SQLite assertion](adapter-failures.md) remain unexplained.

## Separate full conformance run

On the same synthetic Swift Debug probe, `POSTBOX_PHASE_TRACE=1 python3 -B scripts/parallel.py` passed 6,642 of 6,642 tests exactly once. The separately selected Swift guards passed 213 of 213 and the original regression target passed four of four. The full-run verifier checked 9,257 Swift batches and 213 diagnostic processes. All 6,636 preexisting request and comparison hashes were identical. Five new request and response pairs matched the focused schedule. Across 6,641 traces, 30,750 steps comprised 30,747 compared replies and three interruptions. The API counter table remained byte-identical. See the [full phase receipts](reach-full.csv) for P1M07 and P2C-PITR-06.

| Metric | Prior run | This run |
| --- | ---: | ---: |
| Mapped Swift lines executed | 53,688 | 53,688 |
| Misses originally labeled lifetime guard | 79 | 77 |
| Misses labeled unused | 609 | 609 |
| Reviewed skipped lines | 1,079 | 1,077 |
| Other missed lines | 35 | 37 |

The full profiles gained Postbox.swift 1301–1302 and lost MessageHistoryViewState.swift 587–588. The latter remain open and unexplained. No other line changed status. The [strict gate](progress.md) still exits 1 with 1,114 missed lines of 54,802, 266 missed functions, 815 missed regions and no branch measurement. The two new hits alone do not establish a net increase. There is no new native filesystem fault coverage. Immutable-file and append-only rotation drafts were withdrawn before execution. No additional source investigation or scenarios were undertaken after the scope restriction.

Probe SHA-256 `b7a5e42203374e8bdcdddbf2da58847000688513437b0785cd0ebebfb4ce273c`. Scope SHA-256 `a4053075f4ca294eed50fa9a80cc3888efb6c0b7ebf45705525346ab12e3f037`.
