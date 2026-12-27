use super::*;

#[test]
fn recently_removed_keys_reused_and_partial_edits_ignored() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA01",
        json!(["messageaudit", "recent", 701]),
        json!([100, true, null, false, 2]),
        json!([]),
    );
    check(rows);
}
#[test]
fn namespace_allocation_after_commit_reuses_only_matching_id_sequence() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA02",
        json!(["messageaudit", "next", 702]),
        json!([1]),
        json!([]),
    );
    push(
        &mut rows,
        "MA02",
        json!(["messageaudit", "allocate", 702]),
        json!([1, 2, 2]),
        json!([]),
    );
    check(rows);
}
#[test]
fn grouped_prepend_timestamp_copy_and_cross_peer_enumeration() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA03",
        json!(["messageaudit", "rows", 703]),
        json!([20, 20, 99, 2, 7, true, true, 1, 3, 3, 3, 4, [2, 3]]),
        json!([]),
    );
    check(rows);
}
#[test]
fn read_maxima_in_single_transaction_without_top_message() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA04",
        json!(["messageaudit", "read", 704]),
        json!([[2, 4], [5, 6], [], []]),
        json!([]),
    );
    check(rows);
}
#[test]
fn negative_tail_and_rekey_to_an_occupied_id_with_distinct_timestamp() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA05",
        json!(["messageaudit", "index", 705]),
        json!([
            0,
            true,
            true,
            [[1, 20, 2, 40], [2, 30]],
            true,
            [2, 4],
            [5, 6],
            [],
            []
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn restoring_a_different_namespace_preserves_empty_poll_counter() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA06",
        json!(["messageaudit", "counter", 706]),
        json!([200, []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn insert_reemits_empty_saved_threads_but_isolated_removal_does_not() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA07",
        json!(["messageaudit", "saved", 707]),
        json!([[0, 0], 38, false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn filtered_ranges_exclude_negative_ids_sorted_after_the_positive_lower_bound() {
    let mut rows = vec![];
    push(
        &mut rows,
        "MA08",
        json!(["messageaudit", "signed", 708]),
        json!([[2], [3], 20]),
        json!([]),
    );
    check(rows);
}
