// Phase 1 D14 Message history, D03 Migrations, D06 Tags, D10 Peers conformance tests
use super::*;

#[test]
fn clear_thread_history_skips_unreadable_message_rows() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1HM01",
        json!(["p1histmig", "clear-thread-missing-message", 9701, 55]),
        json!([false, true, false, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn view_state_associated_updates_preserve_intermediate_entries() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1HM02",
        json!(["p1histmig", "view-state-intermediate-associated", 9702]),
        json!([true, false, true]),
        json!([]),
    );
    check(rows);
}
