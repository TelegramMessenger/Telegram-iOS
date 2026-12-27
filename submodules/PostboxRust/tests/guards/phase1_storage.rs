// Phase 1 D02 Storage & recovery guard tests
guards! {
    p1storage_open_failure_wipe => ("SqliteValueBox.swift", 479, "Fatal error: Couldn't open database"),
    p1storage_test_db_wal_fail => ("SqliteValueBox.swift", 468, "Fatal error: Don't have write access to database folder"),
    p1storage_test_db_version_fail => ("SqliteValueBox.swift", 468, "Fatal error: Don't have write access to database folder"),
    p1storage_commit_non_utf8_error => ("SqliteValueBox.swift", 40, "Assertion failed"),
}
