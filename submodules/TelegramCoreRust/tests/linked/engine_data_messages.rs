use serde_json::{json, Value};

fn observe(setup: Value, queries: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"setup": setup, "queries": queries});
    crate::common::batch("linked-engine_data_messages", &[input])[0].clone()
}

#[test]
fn stored_messages_are_read_singly_as_sets_groups_and_top_messages() {
    let result = observe(
        json!([
            ["user", [0, 5]],
            ["message", [[0, 5], 1], {"text": "one", "group": 70}],
            ["message", [[0, 5], 2], {"text": "two", "group": 70}],
            ["message", [[0, 5], 3], {"text": "three"}]
        ]),
        json!([
            ["messages", [[[0, 5], 3], [[0, 5], 1], [[0, 5], 9]]],
            ["group", [[0, 5], 2]],
            ["group", [[0, 5], 3]],
            ["group", [[0, 5], 9]],
            ["top", [[0, 5], [0, 6]]]
        ]),
    );
    assert_eq!(
        result,
        json!([
            [
                [[[0, 5], 3, "three"], [[0, 5], 1, "one"], null],
                [[[0, 5], 1], [[0, 5], 3], [[0, 5], 9]],
                [[[0, 5], 1, "one"], [[0, 5], 3, "three"]]
            ],
            [[[0, 5], 1, "one"], [[0, 5], 2, "two"]],
            [[[0, 5], 3, "three"]],
            [],
            [[[0, 5], 3, "three"], null]
        ])
    );
}

#[test]
fn read_states_drive_peer_counters_and_total_unread_counts() {
    let setup = json!([
        ["user", [0, 5]],
        ["user", [0, 6]],
        ["chatList", [0, 5], 0, null],
        ["chatList", [0, 6], 1, 2],
        ["message", [[0, 5], 3], {"text": "a"}],
        ["message", [[0, 6], 4], {"text": "b"}],
        ["readState", [0, 5], [2, 1, 3, 1, false]],
        ["readState", [0, 6], [4, 4, 4, 0, true]]
    ]);
    let result = observe(
        setup,
        json!([
            ["read", [[0, 5], [0, 6], [0, 7]], [[0, 5], 2]],
            ["total"],
            ["chatList", [[0, 5], [0, 6], [0, 7]]]
        ]),
    );
    assert_eq!(
        result,
        json!([
            [
                [[1, false, true, true, false, true, false], 1, 1, false],
                [[0, true, true, true, true, true, false], 0, 0, true],
                [[0, false, false, false, false, false, false], 0, 0, false]
            ],
            [[[0, 1, 0, 1], [0, 1, 0, 1]], [[0, 1, 0, 1], [0, 1, 0, 1]]],
            [
                [[null, 1003, 3], "root"],
                [[2, 1004, 4], "archive"],
                [null, null]
            ]
        ])
    );
}

#[test]
fn counter_values_built_by_callers_expose_their_read_positions() {
    let totals = json!([[[5, 0, 0, 5], [0, 0, 3, 3]], [[2, 0, 0, 2], [0, 0, 1, 1]]]);
    assert_eq!(
        observe(json!([]), json!([["counters", [[0, 5], 5]]])),
        json!([[
            [
                [2, true, true, true, true, false, false],
                [0, false, false, false, false, false, false],
                [0, false, false, false, false, false, true],
                [0, false, false, false, false, false, false]
            ],
            [1, -1],
            true,
            false,
            totals,
            totals
        ]])
    );
}

#[test]
fn tag_summaries_report_message_and_reaction_counts() {
    let result = observe(
        json!([
            ["summary", [0, 1000], null, 4, null, 6],
            ["summary", [0, 1000], null, 0, "a", 2],
            ["summary", [0, 1000], null, 0, "b", 3],
            ["summary", [0, 1000], 9, 4, null, 1]
        ]),
        json!([
            ["counts", [0, 1000], null, 4, ["b", "c", "a"]],
            ["counts", [0, 1000], 9, 4, ["a"]],
            ["counts", [0, 5], null, 4, []]
        ]),
    );
    assert_eq!(
        result,
        json!([
            [
                6,
                1,
                [3, null, 2],
                3,
                [["builtin(\"a\")", 2], ["builtin(\"b\")", 3]]
            ],
            [1, 1, [null], 1, []],
            [null, 1, [], 0, []]
        ])
    );
}

#[test]
fn thread_info_reads_the_stored_topic() {
    let result = observe(
        json!([
            ["message", [[2, 6], 4], {"text": "topic", "thread": 4}],
            ["thread", [2, 6], 4, "Topic"]
        ]),
        json!([["threadInfo", [2, 6], 4], ["threadInfo", [2, 6], 5]]),
    );
    assert_eq!(result, json!([["Topic", 8], null]));
}
