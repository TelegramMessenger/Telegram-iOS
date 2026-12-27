use super::*;

fn conversion(case: &str, main: bool, batches: Value, expected: Value) {
    let mut rows = vec![];
    let mut op = vec![json!("convert"), json!(main)];
    op.extend(batches.as_array().unwrap().iter().cloned());
    push(&mut rows, case, Value::Array(op), expected, json!([]));
    check(rows);
}

#[test]
fn legacy_summary_conversion_subtracts_pending_reads_and_cleans_indexes() {
    conversion(
        "legacy-pending",
        true,
        json!([
            [
                ["peer", 10, true],
                ["add", 10, 4, 0, 7, 104, 34849, 7, "forward"],
                ["add", 10, 8, 0, null, 108, 0, 0]
            ],
            [
                ["pending", 10, 4, 0, 0, true],
                ["pending", 10, 4, 0, 1, true],
                ["pending", 10, 8, 0, 1, true]
            ],
            [
                ["summary", 10, null, 32, 0, 4, 11],
                ["summary", 10, 7, 32, 0, 2, 5],
                ["summary", 10, null, 2048, 0, 2, 6],
                ["summary", 10, 7, 32768, 0, 1, 9],
                ["summary", 10, null, 1, 0, 5, 12],
                ["hole", 10, null, 32, 1, 4],
                ["hole", 10, 7, 32, 2, 6],
                ["invalidate", 10, null, 32]
            ],
            [["invalid", 32]],
            [["holes", 10, null, 32], ["holes", 10, 7, 32]],
            [["convert", true]],
            [["flush"]],
            [["invalid", 32]],
            [
                ["keys"],
                ["stats", 10, null, 1],
                ["stats", 10, 7, 1],
                ["stats", 10, null, 2],
                ["stats", 10, 7, 4],
                ["legacy", 10, null, 32, 0],
                ["legacy", 10, 7, 32768, 0],
                ["legacy", 10, null, 1, 0],
                ["holes", 10, null, 32],
                ["holes", 10, 7, 32],
                ["get", 10, 4, 0]
            ],
            [["summary", 10, null, 32, 0, 99, 33]],
            [["convert", false], ["legacy", 10, null, 32, 0]]
        ]),
        json!([
            1,
            [[1, 4]],
            [[2, 6]],
            true,
            0,
            [[10, 0, 1], [10, 0, 2], [10, 7, 1], [10, 7, 4]],
            [3, 0, null, false, [[1, 11]], []],
            [1, 0, null, false, [[1, 8]], []],
            [1, 0, null, false, [[1, 8]], []],
            [0, 0, null, false, [[1, 9]], []],
            null,
            null,
            5,
            [],
            [],
            [1, 0, 7, "forward", "author"],
            true,
            99
        ]),
    );
}

#[test]
fn conversion_respects_existing_stats_namespace_forum_and_empty_history() {
    conversion(
        "legacy-eligibility",
        true,
        json!([
            [
                ["peer", 11, false],
                ["peer", 12, true],
                ["reset", 11, null, 1, 20, 4, true, []]
            ],
            [
                ["summary", 11, null, 32, 0, 2, 3],
                ["summary", 11, 5, 32, 0, 1, 4],
                ["summary", 12, 5, 32, 0, 1, 4],
                ["summary", 12, null, 2048, 2, 5, 18],
                ["summary", 13, null, 32, 0, 3, 0],
                ["summary", 13, null, 32768, 0, 0, 0]
            ],
            [["convert", true]],
            [
                ["keys"],
                ["stats", 11, null, 1],
                ["stats", 11, 5, 1],
                ["stats", 12, 5, 1],
                ["stats", 12, null, 2],
                ["stats", 13, null, 1],
                ["stats", 13, null, 4],
                ["legacy", 11, 5, 32, 0],
                ["legacy", 12, null, 2048, 2],
                ["legacy", 13, null, 32, 0]
            ]
        ]),
        json!([
            true,
            [[11, 0, 1], [12, 5, 1], [13, 0, 4]],
            [4, 0, null, true, [[1, 20]], []],
            null,
            [1, 0, null, false, [[1, 4]], []],
            null,
            null,
            [0, 0, null, false, [], []],
            null,
            null,
            null
        ]),
    );
}

#[test]
fn extension_defers_conversion_and_keeps_tags() {
    conversion(
        "legacy-extension",
        false,
        json!([
            [["peer", 14, false], ["add", 14, 1, 0, null, 1, 32, 1]],
            [["summary", 14, null, 32, 0, 1, 10]],
            [
                ["convert", true],
                ["legacy", 14, null, 32, 0],
                ["get", 14, 1, 0],
                ["keys"]
            ]
        ]),
        json!([false, 1, [32, 1, null, "item", null], []]),
    );
}

#[test]
fn stored_membership_tracks_topic_transfers_reads_and_id_changes() {
    let empty = json!([0, 0, null, true, [], []]);
    let member = json!([1, 1, 15, true, [], [15]]);
    conversion(
        "counter-transfer",
        true,
        json!([
            [
                ["peer", 20, true],
                ["reset", 20, null, 1, 0, 0, true, []],
                ["reset", 20, 5, 1, 0, 0, true, []],
                ["reset", 20, 6, 1, 0, 0, true, []],
                ["reset", 20, null, 2, 0, 0, true, []],
                ["keys"]
            ],
            [
                ["add", 20, 15, 0, 5, 115, 0, 3],
                ["add", 20, 16, 1, 5, 116, 0, 3]
            ],
            [
                ["stats", 20, null, 1],
                ["stats", 20, 5, 1],
                ["stats", 20, 6, 1],
                ["stats", 20, null, 2]
            ],
            [["edit", 20, 15, 0, 6, 115, 0, 1]],
            [
                ["stats", 20, null, 1],
                ["stats", 20, 5, 1],
                ["stats", 20, 6, 1],
                ["stats", 20, null, 2]
            ],
            [["edit", 20, 18, 0, 6, 117, 0, 1, "renamed", 15]],
            [
                ["stats", 20, null, 1],
                ["stats", 20, 6, 1],
                ["get", 20, 15, 0]
            ],
            [["delete", 20, [18]]],
            [["stats", 20, null, 1], ["stats", 20, 6, 1]]
        ]),
        json!([
            [[20, 0, 1], [20, 0, 2], [20, 5, 1], [20, 6, 1]],
            member,
            member,
            empty,
            member,
            member,
            empty,
            member,
            empty,
            [1, 1, 18, true, [], [18]],
            [1, 1, 18, true, [], [18]],
            null,
            empty,
            empty
        ]),
    );
}

#[test]
fn reset_learns_answer_members_once_in_either_write_order() {
    conversion(
        "counter-answers",
        true,
        json!([
            [["add", 21, 9, 0, null, 9, 0, 1]],
            [
                ["reset", 21, null, 1, 9, 1, true, [9]],
                ["add", 21, 9, 0, null, 9, 0, 0, "read"]
            ],
            [["stats", 21, null, 1]],
            [
                ["reset", 21, null, 1, 9, 2, true, [9]],
                ["add", 21, 9, 0, null, 9, 0, 1, "mention"]
            ],
            [["stats", 21, null, 1]],
            [["reset", 21, null, 1, 9, 1, true, [9]]],
            [["stats", 21, null, 1], ["pending", 21, 9, 0, 0, true]],
            [["edit", 21, 9, 0, null, 9, 0, 0]],
            [["stats", 21, null, 1]],
            [["add", 21, 9, 0, null, 20, 0, 3]],
            [["stats", 21, null, 1], ["get", 21, 9, 0]]
        ]),
        json!([
            [1, 0, null, true, [[1, 9]], []],
            [2, 1, 9, true, [[1, 9]], [9]],
            [1, 1, 9, true, [], [9]],
            [0, 0, null, true, [], []],
            [0, 0, null, false, [], []],
            [0, 2, null, "item", null]
        ]),
    );
}

#[test]
fn write_ahead_and_clear_notes_are_consumed_only_after_version_changes() {
    conversion(
        "counter-notes",
        true,
        json!([
            [
                ["version", 30, null, 1],
                ["reset", 30, null, 1, 12, 0, true, []],
                ["ahead", 30, null, 1, 50],
                ["reset", 30, 2, 2, 20, 2, true, []],
                ["ahead", 30, 2, 2, 30],
                ["reset", 31, null, 4, 0, 0, true, []],
                ["ahead", 31, null, 4, 90]
            ],
            [
                ["takeAhead", 30],
                ["note", 30, null, 1, 10],
                ["note", 30, 2, 2, 9],
                ["drop", 31, null, 4]
            ],
            [["flush"]],
            [
                ["list", 30],
                ["forget", 30, 2, 2],
                ["stats", 30, null, 1],
                ["stats", 30, 2, 2],
                ["stats", 31, null, 4]
            ],
            [
                ["takeClear", 10],
                ["takeAhead", 30],
                ["touch", 30, null, 1],
                ["touch", 30, 2, 2],
                ["touch", 31, null, 4]
            ],
            [
                ["takeClear", 10],
                ["takeAhead", 100],
                ["takeClear", 10],
                ["takeAhead", 100]
            ]
        ]),
        json!([
            null,
            [],
            [[30, 0, 1], [30, 2, 2]],
            [0, 0, null, false, [], []],
            [2, 0, null, true, [[1, 20]], []],
            [0, 0, null, false, [], []],
            [],
            [],
            [[30, 0, 1]],
            [[30, 0, 1]],
            [],
            []
        ]),
    );
}

#[test]
fn counter_deletion_and_partial_clears_preserve_unaffected_topics() {
    conversion(
        "counter-removals",
        true,
        json!([
            [
                ["peer", 40, true],
                ["reset", 40, null, 1, 20, 4, true, []],
                ["reset", 40, 5, 1, 20, 2, true, []],
                ["reset", 40, 6, 1, 20, 2, true, []],
                ["member", 40, 5, 1, 30, true]
            ],
            [["delete", 40, [30, 30]], ["stats", 40, 5, 1]],
            [["dates", 40, 5, 10, 14]],
            [
                ["stats", 40, null, 1],
                ["stats", 40, 5, 1],
                ["stats", 40, 6, 1]
            ],
            [["clear", 40, 5]],
            [["stats", 40, 5, 1], ["stats", 40, 6, 1]],
            [["range", 40, 6, 12]],
            [["stats", 40, 6, 1], ["stats", 40, null, 1]],
            [["confirm", 40, null, 1, true], ["delete", 40, [17]]],
            [["stats", 40, null, 1]],
            [["clear", 40, null]],
            [["stats", 40, null, 1], ["stats", 40, 6, 1]]
        ]),
        json!([
            [2, 0, null, true, [[1, 20]], []],
            [4, 0, null, false, [[1, 20]], []],
            [2, 0, null, false, [[1, 20]], []],
            [2, 0, null, true, [[1, 20]], []],
            [0, 0, null, false, [], []],
            [2, 0, null, true, [[1, 20]], []],
            [2, 0, null, false, [[1, 5], [13, 20]], []],
            [4, 0, null, false, [[1, 5], [13, 20]], []],
            [4, 0, null, false, [[1, 5], [13, 20]], []],
            [0, 0, null, false, [], []],
            [0, 0, null, false, [], []]
        ]),
    );
}

#[test]
fn partial_conversion_preserves_an_unconfigured_reaction_summary() {
    conversion(
        "mentions-only",
        true,
        json!([
            "mentions",
            [
                ["summary", 10, null, 32, 0, 4, 11],
                ["summary", 10, null, 2048, 0, 2, 6]
            ],
            [["convert", true]],
            [["flush"]],
            [
                ["keys"],
                ["stats", 10, null, 1],
                ["stats", 10, null, 2],
                ["legacy", 10, null, 32, 0],
                ["legacy", 10, null, 2048, 0]
            ]
        ]),
        json!([
            true,
            [[10, 0, 1]],
            [4, 0, null, false, [[1, 11]], []],
            null,
            null,
            2
        ]),
    )
}
