# Migration process interruptions and page recovery

[Five Rust tests](../tests/page_crash.rs) passed against the unmodified Swift implementation. Each uses a fresh synthetic store and separate processes for setup, migration and inspection. Rust supplies the 96 message bodies, 96 tag rows and three neighboring preference values. Each migration uses the registered [22-to-23 conversion](../../Postbox/Sources/PostboxUpgrade_22to23.swift). The [binding](../TestSupport/adapter/Phase3Migrations.swift) returns the in-transaction version and master client at the chosen progress callback, or after commit, and exits with code 77 without closing the database. Rust checks the exit status and marker before reopening. Ordinary assertion failures and timeouts cannot satisfy an interruption.

| Process boundary | Version before exit | WAL commits | Reopened version |
|---|---:|---|---:|
| 25% reported progress | 22 | None | 22 |
| 100% reported progress, before commit | 23 | None | 22 |
| Commit returned | 23 | Final frame only | 23 |

Rust verifies an unchanged main file at the interruption and multiple complete WAL frames. A fresh process opens the same store without removal on error. Rust checks version, master client 6318, the exact sorted keys in all five tables, all 195 values byte for byte and empty temporary tables 99 and 100. The changed key order swaps the timestamp and namespace. [Receipt hashes](pages.csv) bind each setup, exit and inspection to the run.

## Simulated file damage

Two additional tests start from the committed WAL. Removing the final half-page and the shared-memory index recovers version 22. Damaging the main schema page's B-tree type byte while a committed page-one frame exists recovers version 23. These changes affect only synthetic files after process exit. They demonstrate recovery from those two file states. They do not interrupt a kernel write, test power loss, or establish recovery during file replacement at every registered upgrade. RECOVERY-PAGES stays open. The separate [modified-source tests](fault-audit.md) and the populated 18-to-19 diagnostic have no credit here.
