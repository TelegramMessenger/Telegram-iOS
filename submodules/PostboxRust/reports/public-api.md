# Postbox public API evidence

[Declaration inventory](../resources/public_api.csv) · [Reviewed links](../resources/api_evidence.csv) · [Case counters](api-profiles.csv) · [Execution](STATUS.md)

Every executable declaration has a review. A blank case records a specific gap.
Mapped rows identify the overload, a Rust case and the observation under review.
The verifier checks the test declaration and behavior catalog. These links do not prove every
input, execution or assertion. Unverified declarations may have incidental coverage.
The inventory uses a Swift source scanner. It does not resolve conditional compilation or types.

| Domain | Executable | Named case | Unverified | Declaration only |
|---|---:|---:|---:|---:|
| D01 Coding | 116 | 116 | 0 | 17 |
| D02 ValueBox and recovery | 97 | 92 | 5 | 38 |
| D03 Schema | 0 | 0 | 0 | 0 |
| D04 Transactions and subscriptions | 392 | 392 | 0 | 88 |
| D05 Holes and anchors | 17 | 17 | 0 | 48 |
| D06 Tag and derived indexes | 10 | 10 | 0 | 31 |
| D07 Read state and counters | 33 | 33 | 0 | 48 |
| D08 Chat list | 22 | 22 | 0 | 75 |
| D09 Queues | 9 | 9 | 0 | 42 |
| D10 Peers | 62 | 62 | 0 | 107 |
| D11 Media and files | 200 | 200 | 0 | 111 |
| D12 Stories | 13 | 13 | 0 | 24 |
| D13 Lists and cache | 20 | 20 | 0 | 59 |
| D14 History | 128 | 128 | 0 | 255 |
| D15 Utilities | 13 | 13 | 0 | 3 |
| Total | 1132 | 1127 | 5 | 946 |
