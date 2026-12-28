# Postbox public API evidence

[Declaration inventory](../resources/public_api.csv) · [Reviewed links](../resources/api_evidence.csv) · [Case counters](api-profiles.csv) · [Execution](STATUS.md)

Each executable declaration is keyed by source file, line, and symbol. Mapped rows
cite a Rust assertion about the declaration’s result or effect. A blank pair of case
fields records an evidence gap. The verifier checks the ledger against the Swift
source inventory, Rust test declarations, and behavior catalog. Per-case source
counters provide a separate execution check. The source scanner leaves overload type
resolution and conditional compilation to review.

The audit reconciled all 1,132 declaration reviews with the source inventory
and the 1,127 archived profile links. The archived run recorded 1,098 declaration
counters and 29 body or accessor counters across 302 Rust tests. Two ledger
decisions changed after tracing the Swift observations into Rust expectations.

- `NoticeTable.clearMemoryCache` has a clean-cache conformance assertion and a
  [paired Debug guard](../tests/guards/current_bugs.rs). The guard requires the
  clean reply followed by the exact assertion when the pending key is retained.
- `SimpleDictionary.init(_:)` now cites the peer-map equality test. The original
  test expects unequal results for every map-backed instance, which also holds
  if initialization drops the input. The peer-map case observes matching and
  differing maps. See the current profile ledger for execution.

Five empty hooks have observable no-op contracts. Their Rust fixtures check exact
table metadata, row bytes and counts around the call, silence during the call, and
committed values after restart. The strict gate accepts only the designated invariant
for each of these declarations while its body is empty. Each uses `invariant_case`
in the ledger and `invariant_test` in the inventory. The `rust_case` and
`covering_test` fields stay empty, so these contracts confer zero execution credit.
Omitting an empty hook can yield the same observations. The synthetic controls
check that the comparator rejects changed observations.

| Domain | Executable | Direct mappings | Observable no-ops | Unverified | Declaration only |
|---|---:|---:|---:|---:|---:|
| D01 Coding | 116 | 116 | 0 | 0 | 17 |
| D02 ValueBox and recovery | 97 | 92 | 5 | 0 | 38 |
| D03 Schema | 0 | 0 | 0 | 0 | 0 |
| D04 Transactions and subscriptions | 392 | 392 | 0 | 0 | 88 |
| D05 Holes and anchors | 17 | 17 | 0 | 0 | 48 |
| D06 Tag and derived indexes | 10 | 10 | 0 | 0 | 31 |
| D07 Read state and counters | 33 | 33 | 0 | 0 | 48 |
| D08 Chat list | 22 | 22 | 0 | 0 | 75 |
| D09 Queues | 9 | 9 | 0 | 0 | 42 |
| D10 Peers | 62 | 62 | 0 | 0 | 107 |
| D11 Media and files | 200 | 200 | 0 | 0 | 111 |
| D12 Stories | 13 | 13 | 0 | 0 | 24 |
| D13 Lists and cache | 20 | 20 | 0 | 0 | 59 |
| D14 History | 128 | 128 | 0 | 0 | 255 |
| D15 Utilities | 13 | 13 | 0 | 0 | 3 |
| Total | 1132 | 1127 | 5 | 0 | 946 |
