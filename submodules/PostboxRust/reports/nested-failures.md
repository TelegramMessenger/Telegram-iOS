# Cleanup and nested verification failures

- The [original P2MB44 failure](boolean-failures.md) occurred before the wrong-output proxy injected a response. The assertion at SqliteValueBox.swift line 40 is still unexplained. It remains a separate failed execution.
- All three first schedule checks rejected their log parsing. A path fragment matched four log entries including the database existence check and the WAL existence check. Each probe exited successfully. Rust now selects the single opening event for each path, requires three completed initialization commits and checks cancellation against the reset scan ID. Those initial checks have no passing credit.
- Two preparation builds encountered an adapter changing during compilation and an incomplete replacement of the old file-digest helper. Final linked runs used the completed observation adapter. Early probe runs and their model receipts receive no final credit.
