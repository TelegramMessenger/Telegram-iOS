use super::*;

fn run(case: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, case, op, reads, json!([]));
    }
    check(rows);
}

fn reopen() -> (Value, Value) {
    (json!(["restart"]), json!([]))
}

#[test]
fn undoing_text_and_timestamp_keeps_revision_but_removes_temporary_index() {
    run(
        "MBND01",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 4, 40, "first", null, 0],
                    ["edit", 4, 80, "draft", null, 0],
                    ["exact", 80],
                    ["exact", 40]
                ]),
                json!([4, null]),
            ),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["edit", 4, 40, "first", null, 0],
                    ["recent", 4]
                ]),
                json!([false]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["get", 4],
                    ["exact", 80],
                    ["exact", 40],
                    ["at", 1]
                ]),
                json!([[17, 0, 4, 40, "first", null, 0, 2], null, 4, null]),
            ),
        ],
    );
}

#[test]
fn skipped_updates_between_edits_do_not_consume_versions() {
    let middle = json!([17, 0, 1, 10, "middle", null, 0, 1]);
    run(
        "MBND02",
        vec![(
            json!([
                "messages",
                17,
                0,
                ["add", 1, 10, "start", null, 0],
                ["edit", 1, 10, "middle", null, 0],
                ["skip", 1],
                ["skip", 1],
                ["edit", 1, 10, "end", null, 0],
                ["get", 1]
            ]),
            json!([middle, middle, [17, 0, 1, 10, "end", null, 0, 2]]),
        )],
    );
}

#[test]
fn replayed_adds_replace_text_without_growing_history() {
    run(
        "MBND03",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 2, 20, "a", null, 0],
                    ["add", 2, 20, "b", null, 0],
                    ["add", 2, 20, "c", null, 0]
                ]),
                json!([]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["get", 2],
                    ["at", 0],
                    ["at", 1],
                    ["ids", 1, 3, 0, true]
                ]),
                json!([[17, 0, 2, 20, "c", null, 0, 2], 2, null, [2]]),
            ),
        ],
    );
}

#[test]
fn deleted_message_cannot_be_resurrected_by_a_late_edit() {
    run(
        "MBND04",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 3, 30, "old", null, 0],
                    ["delete", [3]],
                    ["edit", 3, 35, "late", null, 0],
                    ["skip", 3],
                    ["exists", 3],
                    ["recent", 3]
                ]),
                json!([false, true]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["get", 3],
                    ["exact", 30],
                    ["exact", 35],
                    ["stored", [3]],
                    ["recent", 3]
                ]),
                json!([null, null, null, [], false]),
            ),
        ],
    );
}

#[test]
fn reusing_deleted_id_starts_a_new_revision_sequence() {
    run(
        "MBND05",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 5, 50, "old", null, 1],
                    ["edit", 5, 51, "edited", null, 2],
                    ["delete", [5]]
                ]),
                json!([]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 5, 20, "new", null, 0],
                    ["get", 5],
                    ["exact", 50],
                    ["exact", 51],
                    ["exact", 20]
                ]),
                json!([[17, 0, 5, 20, "new", null, 0, 0], null, null, 5]),
            ),
        ],
    );
}

#[test]
fn moving_into_and_out_of_a_timestamp_tie_restores_both_neighbors() {
    run(
        "MBND06",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 2, 40, "a", null, 0],
                    ["add", 6, 40, "b", null, 0],
                    ["add", 4, 20, "c", null, 0],
                    ["edit", 4, 40, "c", null, 0],
                    ["at", 0],
                    ["at", 1],
                    ["at", 2],
                    ["exact", 40]
                ]),
                json!([6, 4, 2, 2]),
            ),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["edit", 4, 20, "c", null, 0],
                    ["at", 0],
                    ["at", 1],
                    ["at", 2],
                    ["at", 3],
                    ["exact", 20]
                ]),
                json!([6, 2, 4, null, 4]),
            ),
        ],
    );
}

#[test]
fn deleting_first_tie_changes_exact_lookup_and_preserves_latest_predecessor() {
    run(
        "MBND07",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 8, 60, "a", null, 0],
                    ["add", 2, 60, "b", null, 0],
                    ["add", 4, 60, "c", null, 0],
                    ["exact", 60],
                    ["closest", 61],
                    ["delete", [2]]
                ]),
                json!([2, 8]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["exact", 60],
                    ["closest", 61],
                    ["closest", 59],
                    ["at", 1]
                ]),
                json!([4, 8, 4, 4]),
            ),
        ],
    );
}

#[test]
fn deleting_predecessor_switches_closest_to_forward_fallback() {
    run(
        "MBND08",
        vec![(
            json!([
                "messages",
                17,
                0,
                ["add", 1, 10, "a", null, 0],
                ["add", 2, 90, "b", null, 0],
                ["closest", 89],
                ["closest", 90],
                ["delete", [1]],
                ["closest", 89],
                ["closest", 90],
                ["delete", [2]],
                ["closest", 89]
            ]),
            json!([1, 1, 2, 2, null]),
        )],
    );
}

#[test]
fn closest_crosses_namespaces_while_exact_is_local() {
    run(
        "MBND09",
        vec![
            (
                json!(["messages", 17, 0, ["add", 1, 10, "a", null, 0]]),
                json!([]),
            ),
            (
                json!(["messages", 17, 1, ["add", 2, 80, "b", null, 0]]),
                json!([]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["closest", 79],
                    ["exact", 80],
                    ["exists", 2]
                ]),
                json!([2, null, false]),
            ),
            (
                json!([
                    "messages",
                    17,
                    1,
                    ["exact", 80],
                    ["delete", [2]],
                    ["closest", 79]
                ]),
                json!([2, 1]),
            ),
        ],
    );
}

#[test]
fn stored_filter_deduplicates_candidates_and_tracks_partial_restoration() {
    run(
        "MBND10",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 2, 60, "a", null, 0],
                    ["add", 6, 20, "b", null, 0],
                    ["stored", [6, 2, 6, 5, 2]],
                    ["deleteRange", 2, 6],
                    ["stored", [6, 2, 5]]
                ]),
                json!([[2, 6], []]),
            ),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 6, 30, "back", null, 0],
                    ["stored", [2, 6, 6]],
                    ["stored", []],
                    ["ids", 2, 6, 1, false]
                ]),
                json!([[6], [], [6]]),
            ),
        ],
    );
}

#[test]
fn sparse_range_limits_are_applied_after_deletion_in_both_directions() {
    run(
        "MBND11",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 1, 50, "a", null, 0],
                    ["add", 3, 40, "b", null, 0],
                    ["add", 6, 30, "c", null, 0],
                    ["add", 9, 20, "d", null, 0],
                    ["deleteRange", 3, 3]
                ]),
                json!([]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["ids", 1, 9, 2, false],
                    ["ids", 1, 9, 2, true],
                    ["ids", 3, 8, 1, true],
                    ["ids", 3, 3, 0, false],
                    ["at", 0]
                ]),
                json!([[1, 6], [9, 6], [6], [], 1]),
            ),
        ],
    );
}

#[test]
fn forgetting_recent_deletions_clears_all_namespaces_only_for_one_peer() {
    run(
        "MBND12",
        vec![
            (
                json!(["messages", 17, 1, ["delete", [3]], ["recent", 3]]),
                json!([true]),
            ),
            (
                json!(["messages", 18, 0, ["delete", [3]], ["recent", 3]]),
                json!([true]),
            ),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["delete", [3]],
                    ["forget"],
                    ["recent", 3]
                ]),
                json!([false]),
            ),
            (json!(["messages", 17, 1, ["recent", 3]]), json!([false])),
            (json!(["messages", 18, 0, ["recent", 3]]), json!([true])),
        ],
    );
}

#[test]
fn overlapping_range_deletions_record_missing_endpoints_without_hiding_neighbors() {
    run(
        "MBND13",
        vec![(
            json!([
                "messages",
                17,
                0,
                ["add", 1, 10, "a", null, 0],
                ["add", 4, 40, "b", null, 0],
                ["add", 8, 80, "c", null, 0],
                ["deleteRange", 2, 5],
                ["deleteRange", 4, 7],
                ["recent", 1],
                ["recent", 2],
                ["recent", 4],
                ["recent", 7],
                ["recent", 8],
                ["ids", 1, 8, 0, true]
            ]),
            json!([false, true, true, true, false, [8, 1]]),
        )],
    );
}

#[test]
fn same_id_in_another_peer_survives_edit_and_deletion() {
    run(
        "MBND14",
        vec![
            (
                json!(["messages", 17, 0, ["add", 5, 50, "shared", null, 1]]),
                json!([]),
            ),
            (
                json!(["messages", 18, 0, ["add", 5, 50, "shared", null, 1]]),
                json!([]),
            ),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["edit", 5, 60, "changed", null, 2],
                    ["search", "shared", null, true],
                    ["delete", [5]]
                ]),
                json!([[[18, 0, 5]]]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    18,
                    0,
                    ["get", 5],
                    ["search", "changed", null, true],
                    ["exact", 50]
                ]),
                json!([[18, 0, 5, 50, "shared", null, 1, 0], [], 5]),
            ),
        ],
    );
}

#[test]
fn undoing_tagged_text_edit_restores_only_original_search_hits() {
    run(
        "MBND15",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 1, 10, "red fox", null, 1],
                    ["edit", 1, 10, "blue bird", null, 2],
                    ["search", "blue", 2, false],
                    ["search", "red", 1, false]
                ]),
                json!([[[17, 0, 1]], []]),
            ),
            (
                json!(["messages", 17, 0, ["edit", 1, 10, "red fox", null, 1]]),
                json!([]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["search", "red", 1, false],
                    ["search", "red", 2, false],
                    ["search", "blue", null, true]
                ]),
                json!([[[17, 0, 1]], [], []]),
            ),
        ],
    );
}

#[test]
fn empty_text_edit_removes_search_entry_but_preserves_history_row() {
    run(
        "MBND16",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 4, 40, "needle", null, 1],
                    ["search", "needle", null, false],
                    ["edit", 4, 40, "", null, 0]
                ]),
                json!([[[17, 0, 4]]]),
            ),
            reopen(),
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["search", "needle", null, true],
                    ["get", 4],
                    ["at", 0]
                ]),
                json!([[], [17, 0, 4, 40, "", null, 0, 1], 4]),
            ),
        ],
    );
}

#[test]
fn reintroducing_album_separator_splits_previously_joined_groups() {
    run(
        "MBND17",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 1, 10, "a", 77, 0],
                    ["add", 2, 20, "gap", null, 0],
                    ["add", 3, 30, "b", 77, 0],
                    ["delete", [2]],
                    ["group", 1]
                ]),
                json!([[1, 3]]),
            ),
            (
                json!(["messages", 17, 0, ["add", 2, 20, "gap", null, 0]]),
                json!([]),
            ),
            reopen(),
            (
                json!(["messages", 17, 0, ["group", 1], ["group", 2], ["group", 3]]),
                json!([[1], [2], [3]]),
            ),
        ],
    );
}

#[test]
fn reversing_atomic_album_rekey_preserves_original_message_versions() {
    run(
        "MBND18",
        vec![
            (
                json!([
                    "messages",
                    17,
                    0,
                    ["add", 1, 10, "a", 77, 0],
                    ["add", 2, 20, "b", 77, 0],
                    ["regroup", [2, 1], 88],
                    ["get", 2]
                ]),
                json!([[17, 0, 2, 20, "b", 88, 0, 0]]),
            ),
            (
                json!(["messages", 17, 0, ["regroup", [1, 2], 77]]),
                json!([]),
            ),
            reopen(),
            (
                json!(["messages", 17, 0, ["group", 2], ["get", 1], ["get", 2]]),
                json!([
                    [1, 2],
                    [17, 0, 1, 10, "a", 77, 0, 0],
                    [17, 0, 2, 20, "b", 77, 0, 0]
                ]),
            ),
        ],
    );
}
