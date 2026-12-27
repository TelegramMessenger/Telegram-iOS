use super::*;

fn folder_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn folder_seed() -> (Value, Value) {
    (
        json!([
            "chats",
            "tx",
            ["peer", 41, "A"],
            ["include", 41, 0, null],
            ["message", 41, 1, 100, "a"],
            ["peer", 42, "B"],
            ["include", 42, 0, null],
            ["message", 42, 1, 200, "b"],
            ["peer", 43, "C"],
            ["include", 43, 0, null],
            ["message", 43, 1, 300, "c"],
            ["peer", 44, "D"],
            ["include", 44, 1, null],
            ["message", 44, 1, 400, "d"],
            ["pin", 0, [41]]
        ]),
        json!([]),
    )
}

#[test]
fn newest_hole_tracks_only_effective_changes_in_its_group() {
    folder_case(
        "folders-holes",
        vec![
            (json!(["folders", "watch", "holes", 0]), json!([null])),
            (
                json!([
                    "folders",
                    "tx",
                    ["hole", 0, 200],
                    ["hole", 0, 100],
                    ["hole", 1, 500],
                    ["holes", 0],
                    ["holes", 1]
                ]),
                json!([[200, 100], [500]]),
            ),
            (json!(["folders", "drain"]), json!([200])),
            (
                json!([
                    "folders",
                    "tx",
                    ["hole", 0, 200],
                    ["move", 0, 100, 150],
                    ["move", 1, 500, 600],
                    ["move", 0, 999, 1000],
                    ["holes", 0]
                ]),
                json!([[200, 150]]),
            ),
            (json!(["folders", "drain"]), json!([])),
            (json!(["folders", "tx", ["move", 0, 200, 120]]), json!([])),
            (json!(["folders", "drain"]), json!([150])),
            (
                json!([
                    "folders",
                    "tx",
                    ["move", 0, 150, null],
                    ["move", 0, 120, null]
                ]),
                json!([]),
            ),
            (json!(["folders", "stop"]), json!([null])),
            (json!(["restart"]), json!([])),
            (json!(["folders", "watch", "holes", 1]), json!([600])),
            (
                json!(["folders", "tx", ["holes", 0], ["holes", 1]]),
                json!([[], [600]]),
            ),
            (json!(["folders", "stop"]), json!([])),
        ],
    );
}

#[test]
fn additional_items_roundtrip_order_flags_and_suppress_equal_replacements() {
    let original = json!([[42, true], [41, false]]);
    let reordered = json!([[41, false], [42, true]]);
    let changed = json!([[41, true], [42, true]]);
    folder_case(
        "folders-items",
        vec![
            (json!(["folders", "watch", "items", 0]), json!([[]])),
            (
                json!(["folders", "tx", ["replace", original], ["items"]]),
                json!([original]),
            ),
            (json!(["folders", "drain"]), json!([original])),
            (json!(["folders", "tx", ["replace", original]]), json!([])),
            (json!(["folders", "drain"]), json!([])),
            (json!(["folders", "tx", ["replace", reordered]]), json!([])),
            (json!(["folders", "drain"]), json!([reordered])),
            (json!(["folders", "tx", ["replace", changed]]), json!([])),
            (json!(["folders", "stop"]), json!([changed])),
            (json!(["restart"]), json!([])),
            (json!(["folders", "watch", "items", 0]), json!([changed])),
            (
                json!(["folders", "tx", ["replace", []], ["items"]]),
                json!([[]]),
            ),
            (json!(["folders", "stop"]), json!([[]])),
            (json!(["restart"]), json!([])),
            (json!(["folders", "tx", ["items"]]), json!([[]])),
        ],
    );
}

#[test]
fn extra_rows_require_history_or_opt_in_and_disappear_on_regular_inclusion() {
    folder_case(
        "folders-extra-rows",
        vec![
            (
                json!([
                    "chats",
                    "tx",
                    ["peer", 41, "A"],
                    ["peer", 42, "B"],
                    ["peer", 43, "C"],
                    ["message", 43, 1, 100, "a"]
                ]),
                json!([]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["replace", [[41, false], [42, true], [43, false]]]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "watch", "extras", 0, "all", []]),
                json!([[[42, true, null], [43, false, 1]]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["message", 41, 2, 200, "b"],
                    ["include", 43, 0, null]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "drain"]),
                json!([[[41, false, 2], [42, true, null]]]),
            ),
            (
                json!(["chats", "tx", ["delete", 41, 2], ["exclude", 43]]),
                json!([]),
            ),
            (
                json!(["folders", "stop"]),
                json!([[[42, true, null], [43, false, 1]]]),
            ),
            (
                json!(["folders", "watch", "extras", 1, "all", []]),
                json!([[]]),
            ),
            (
                json!([
                    "folders",
                    "watch",
                    "extras",
                    0,
                    "manual",
                    [[41, 42, 43], [], [], []]
                ]),
                json!([[]]),
            ),
            (json!(["folders", "stop"]), json!([])),
        ],
    );
}

#[test]
fn peer_queries_combine_manual_overrides_contacts_unread_and_early_exit() {
    folder_case(
        "folders-query",
        vec![
            folder_seed(),
            (
                json!([
                    "folders",
                    "tx",
                    ["contacts", [42, 43, 44]],
                    ["read", 41, 0, true],
                    ["read", 42, 0, false],
                    ["read", 43, 3, false],
                    ["read", 44, 2, false]
                ]),
                json!([]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["query", 0, "all", [], []],
                    ["query", 0, "all", [], [41]],
                    ["query", 0, "contacts", [[], [], [], []], []],
                    ["query", 0, "unread", [[], [], [], []], []]
                ]),
                json!([
                    [41, 43, 42],
                    [41, 43],
                    [41],
                    [43, 42],
                    [43],
                    [43],
                    [43, 42],
                    [43],
                    [43],
                    [41, 43],
                    [41, 43],
                    [41]
                ]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["query", 0, "contacts", [[], [43], [41], []], []],
                    ["query", 0, "manual", [[41, 42, 43], [41], [], []], [43]],
                    ["query", 1, "contacts", [[], [], [], []], []],
                    ["query", 1, "contacts", [[], [], [], [1]], []]
                ]),
                json!([
                    [41, 42],
                    [41],
                    [41],
                    [42],
                    [],
                    [],
                    [],
                    [],
                    [],
                    [44],
                    [44],
                    [44]
                ]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["read", 41, 0, false],
                    ["read", 43, 0, false]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "tx", ["query", 0, "all", [], []]]),
                json!([[41, 43, 42], [], []]),
            ),
        ],
    );
}

#[test]
fn folder_membership_reacts_to_mentions_without_a_message_change() {
    folder_case(
        "folders-attention",
        vec![
            folder_seed(),
            (
                json!([
                    "folders",
                    "tx",
                    ["counter", 41, "m", 2],
                    ["read", 43, 1, false],
                    ["counter", 42, "r", 3]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "watch", "rows", 0, "attention", [[], [], [], []]]),
                json!([[[41, null], [43, null]]]),
            ),
            (json!(["folders", "tx", ["counter", 41, "m", 0]]), json!([])),
            (json!(["folders", "drain"]), json!([[[43, null]]])),
            (json!(["folders", "tx", ["counter", 42, "m", 1]]), json!([])),
            (
                json!(["folders", "stop"]),
                json!([[[42, null], [43, null]]]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["query", 0, "attention", [[], [], [], []], []]
                ]),
                json!([[43, 42], [43], [43]]),
            ),
        ],
    );
}

#[test]
fn chat_list_counter_projection_follows_membership_only_for_requested_kinds() {
    folder_case(
        "folders-counters",
        vec![
            (
                json!([
                    "chats",
                    "tx",
                    ["peer", 41, "A"],
                    ["include", 41, 0, null],
                    ["message", 41, 1, 100, "a"]
                ]),
                json!([]),
            ),
            (
                json!([
                    "folders",
                    "tx",
                    ["counter", 41, "m", 2],
                    ["counter", 41, "r", 1],
                    ["counter", 41, "p", 5]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "watch", "counters", 0, "all", []]),
                json!([[[41, 2, 1, null]]]),
            ),
            (
                json!(["folders", "tx", ["member", 41, "m", 10, true]]),
                json!([]),
            ),
            (json!(["folders", "drain"]), json!([[[41, 3, 1, null]]])),
            (
                json!([
                    "folders",
                    "tx",
                    ["member", 41, "m", 10, false],
                    ["counter", 41, "r", 3]
                ]),
                json!([]),
            ),
            (json!(["folders", "stop"]), json!([[[41, 2, 3, null]]])),
        ],
    );
}

#[test]
fn forum_row_updates_titles_and_counts_topics_without_replacing_messages() {
    folder_case(
        "folders-forum",
        vec![
            (
                json!([
                    "threads",
                    0,
                    "tx",
                    ["peers", true, []],
                    ["put", 10, 1, "a"],
                    ["put", 20, 2, "b"],
                    ["topic", 10, 3, false, "a0"],
                    ["topic", 20, 0, false, "b0"]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["include", 9500, 0, null]]),
                json!([]),
            ),
            (
                json!(["folders", "watch", "forum", 0, "all", []]),
                json!([[[9500, 1, "b0", ["b0", "a0"]]]]),
            ),
            (
                json!(["threads", 0, "tx", ["topic", 20, 0, false, "b0"]]),
                json!([]),
            ),
            (json!(["folders", "drain"]), json!([])),
            (
                json!(["threads", 0, "tx", ["topic", 10, 3, false, "a1"]]),
                json!([]),
            ),
            (
                json!(["folders", "drain"]),
                json!([[[9500, 1, "b0", ["b0", "a1"]]]]),
            ),
            (
                json!(["threads", 0, "tx", ["topic", 20, 4, false, "b2"]]),
                json!([]),
            ),
            (
                json!(["folders", "drain"]),
                json!([[[9500, 2, "b2", ["b2", "a1"]]]]),
            ),
            (
                json!([
                    "threads",
                    0,
                    "tx",
                    ["topic", 10, 0, false, "a1"],
                    ["topic", 20, 0, false, "b2"]
                ]),
                json!([]),
            ),
            (
                json!(["folders", "stop"]),
                json!([[[9500, 0, "b2", ["b2", "a1"]]]]),
            ),
        ],
    );
}
