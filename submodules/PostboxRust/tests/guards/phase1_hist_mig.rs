// Phase 1 D14/D03/D06/D10 guard tests
guards! {
    p1histmig_upgrade_18to19 => ("ValueBoxKey.swift", 56, "Assertion failed"),
    p1histmig_fetch_missing_message => ("MessageHistoryTable.swift", 3811),
    p1histmig_thread_index_missing_row => ("MessageThreadIndexTable.swift", 219, "Assertion failed"),
    p1histmig_reverse_index_clear_cache => ("ReverseIndexReferenceTable.swift", 235, "Assertion failed"),
}
