use super::*;

#[test]
fn deletion_without_counters_remembers_a_missing_message_without_history_events() {
    let mut rows = vec![];
    push(
        &mut rows,
        "HCX01",
        json!(["historychecks", "deletion"]),
        json!([false, true, 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn custom_tag_cleanup_removes_only_the_short_combined_tag_key() {
    let mut rows = vec![];
    push(
        &mut rows,
        "HCX02",
        json!(["historychecks", "metadata"]),
        json!([[true, true], [false, true]]),
        json!([]),
    );
    check(rows);
}
