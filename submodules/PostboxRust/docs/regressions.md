# Postbox regression contracts

The [four original regressions](../tests/regressions.rs) must pass unchanged. They launch the Swift probe directly. The [conformance suite](../tests/conformance.rs) carries the same requirements for Swift, a candidate, and both directions of a database handoff. No backend may opt into the former failure behavior. See the [run log](../reports/verification.txt) and [rewrite readiness](../reports/STATUS.md) for scope.

## Album membership after separator deletion

[MessageHistoryTable.swift](../../Postbox/Sources/MessageHistoryTable.swift) scans upward from the deleted separator. It used to search for the lower group ID, so it stopped at the first upper member. For matching grouping keys with distinct group IDs, the scan now rewrites the contiguous upper run to the lower ID. The existing removal path publishes the changed IDs through `.UpdateGroupInfos`.

[HB06](../tests/domains/holdback.rs) requires a single initial album [1, 3], separate groups around message 2, and one Generic update reuniting both entries after deletion. Point lookup, a fresh view and a reopened store must agree. [CURBUG-ALBUM](../tests/domains/current_bugs.rs) checks both members of each half, including the full upper run, after deletion and restart. Neither trace may retain the former split.

## Folder pins across archive moves

[ChatListViewState.swift](../../Postbox/Sources/ChatListViewState.swift) maps operations from multiple groups into one peer space. The destination insert could run before the source removal at the same folder index. Peer spaces now remove existing rows first and apply one deferred insert per peer. Initial loading keeps the first occurrence of each pin. Group spaces still handle their own operations, and duplicate-index assertions remain active.

[replay-pins](../tests/domains/replaychats.rs) checks the complete ordered rows and the underlying group index. The first store combines a message update and archive move with exclusion and reinsertion. The second reverses the operation and pin orders, repeats a pin and moves the archived chat back. [P1CTX-03](../tests/domains/phase1_chat_tx.rs) requires one row for four occurrences of peer 6030. Its separate four-peer group must still replay successfully and show four entries. The [Swift guard](../tests/guards/current_bugs.rs) requires nine successful replies. A trap or a missing callback fails. The original regression independently requires 12 fresh processes to succeed.

## Same-handle vacuum

[SqliteValueBox.swift](../../Postbox/Sources/SqliteValueBox.swift) formerly left the cached page-count statement at SQLITE_ROW until the next size read. A deferred reset releases that read before returning. The existing vacuum and WAL checkpoint path stays intact.

[D02-query-size](../tests/domains/queries.rs) checks repeated positive sizes, vacuum on the same handle, all three rows by count, exact bytes for key 02, then shrinkage and an empty table after clearing and vacuuming. The Swift guard also checks standalone vacuum followed by size, vacuum and size without reopening. No diagnostic is accepted in place of a result. A replacement must release every cached statement on every exit path. Same-handle vacuum after get, range, count, exists and read must preserve committed rows and checkpoint the WAL. The size regression alone cannot establish every statement lifetime.

## Invalidation ordering

[InvalidatedMessageHistoryTagsSummaryTable.swift](../../Postbox/Sources/InvalidatedMessageHistoryTagsSummaryTable.swift) formerly returned inequality for differing namespaces, making each key precede the other. The comparator now orders by peer, namespace, tag mask, thread and custom tag. Present thread IDs and custom tags still precede absent values.

[TG05](../tests/domains/taggaps.rs) requires [true, false] for namespaces 0 and 1, [false, false] for identical custom keys and exact mixed-namespace sorting with existing tag and thread ties. [CURBUG-NAMESPACE](../tests/domains/current_bugs.rs) independently checks equality, namespace direction and peer precedence. The replacement must maintain irreflexivity, asymmetry, transitivity and consistency with equality across all five fields.

## Fingerprint review

The [source manifest](../resources/baseline.csv) changes only the four Swift files above. The [trace catalog](../resources/corpus.csv) changes only the seven named traces. HB06 and both CURBUG tests have new names to describe their corrected expectations. The archive and vacuum contracts now exercise the previously omitted operations. The [coverage exclusions](../resources/skips.tsv) drop the deleted peer-hole branch and the now reachable group update. Retained chat-list ranges follow the same source statements after the 17-line reduction. The guard line numbers move with those statements.
