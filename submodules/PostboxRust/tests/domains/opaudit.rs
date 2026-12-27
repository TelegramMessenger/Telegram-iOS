use super::*;

fn audit_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn copy_destination_failure_leaves_the_original_fixture_untouched() {
    audit_case(
        "OPAUDIT01",
        vec![(json!(["opaudit", "copy"]), json!(["error", "a1", "b2"]))],
    );
}

#[test]
fn history_start_zero_length_and_unanchored_writes_leave_the_store_unchanged() {
    let channel = 12_884_901_930_i64;
    audit_case(
        "OPAUDIT02",
        vec![(
            json!([
                "opaudit",
                "tx",
                ["close", channel],
                ["holes", channel],
                ["read-holes", channel],
                ["mark-start", channel, 1],
                ["read-holes", channel],
                ["mark-start", channel, 3],
                ["read-holes", channel],
                ["put", 42, 7, 107, null],
                ["anchor", 42, 7]
            ]),
            json!([[1, 2, 3], [1, 2, 3], [3], true]),
        )],
    );
}

#[test]
fn mismatched_global_hole_and_answer_thread_do_not_import_unproved_data() {
    audit_case(
        "OPAUDIT03",
        vec![(
            json!([
                "opaudit",
                "tx",
                ["global-fill", 42, 7, 107, false],
                ["global-fill", 42, 7, 107, true],
                ["counter-reset", 42]
            ]),
            json!([false, true, [5, 0]]),
        )],
    );
}

#[test]
fn history_interest_chooses_index_read_associated_id_read_or_scroll() {
    audit_case(
        "OPAUDIT04",
        vec![
            (
                json!([
                    "opaudit",
                    "tx",
                    ["peer", 44],
                    ["peer", 45],
                    ["put", 44, 1, 101, null],
                    ["put", 44, 2, 102, null],
                    ["put", 45, 1, 201, null],
                    ["put", 45, 2, 202, null],
                    ["include", 45],
                    ["read", 45, 1, 201, 1, true]
                ]),
                json!([]),
            ),
            (
                json!(["opaudit", "history", "45"]),
                json!([["45", 0, 1, 201]]),
            ),
            (
                json!([
                    "opaudit",
                    "tx",
                    ["related", 45, 44, 2],
                    ["read", 44, 1, 101, 1, false]
                ]),
                json!([]),
            ),
            (
                json!(["opaudit", "history", "45"]),
                json!([["44", 0, 1, 101]]),
            ),
            (
                json!([
                    "opaudit",
                    "tx",
                    ["read", 44, 2, 102, 0, false],
                    ["read", 45, 2, 202, 0, true],
                    ["scroll", 45, 1, 201]
                ]),
                json!([]),
            ),
            (
                json!(["opaudit", "history", "45"]),
                json!([["45", 0, 1, 201]]),
            ),
        ],
    );
}

#[test]
fn pending_only_settings_and_inexact_story_top_commit_without_other_mutations() {
    audit_case(
        "OPAUDIT05",
        vec![
            (
                json!(["opaudit", "pending", ["pending", "42", 7, null]]),
                json!([]),
            ),
            (
                json!(["opaudit", "pending", ["get-settings", "42"]]),
                json!([[[7, null], [7, null]]]),
            ),
            (
                json!(["opaudit", "pending", ["pending", "42", null, null]]),
                json!([]),
            ),
            (
                json!(["opaudit", "pending", ["get-settings", "42"]]),
                json!([[null, null]]),
            ),
            (json!(["opaudit", "tx", ["story-top", 42, 9]]), json!([])),
            (
                json!(["opaudit", "tx", ["story-stats", 42]]),
                json!([[1, 1, true]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["opaudit", "pending", ["get-settings", "42"]]),
                json!([[null, null]]),
            ),
            (
                json!(["opaudit", "tx", ["story-stats", 42]]),
                json!([[1, 1, true]]),
            ),
        ],
    );
}

#[test]
fn fills_only_infer_missing_history_for_supported_spaces() {
    let top = i32::MAX - 1;
    let mut steps = Vec::new();
    for (thread, regular_tag, custom_tag, expected_space_holes) in [
        (Some(99), 0, None, json!([])),
        (None, 8, None, json!([])),
        (Some(99), 2, None, json!([])),
        (Some(99), 0, Some("aa"), json!([])),
        (Some(7), 8, Some("aa"), json!([])),
        (Some(7), 2, None, json!([[11, 39]])),
    ] {
        let custom_tags: Vec<_> = custom_tag.into_iter().collect();
        let message = json!([45, thread, regular_tag, custom_tags]);
        let moves = json!([
            ["close", null, 0, null, 1, top],
            ["anchor", 10],
            ["close", thread, regular_tag, custom_tag, 1, top],
            ["holes", thread, regular_tag, custom_tag, 1, 60],
            ["fill", thread, regular_tag, custom_tag, 40, 50, [message]],
            ["holes", thread, regular_tag, custom_tag, 1, 60],
            ["holes", null, 0, null, 1, 60],
            ["anchorRead"],
            ["rows", [45]]
        ]);
        steps.push((
            json!(["rulegaps", "swift", false, true, moves]),
            json!([
                [[], expected_space_holes, [[11, 44]], [10], [message]],
                [],
                []
            ]),
        ));
    }
    audit_case("OPAUDIT06", steps);
}
