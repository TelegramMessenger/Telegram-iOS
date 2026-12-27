use super::*;

fn draft_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn drafts_render_in_matching_history_and_preserve_version_across_merges() {
    let root = json!(["42", null]);
    let initial = json!(["4294967298", 0, null, "72", 101, "one", ["0a"], false]);
    let extended = json!([
        "4294967298",
        0,
        null,
        "72",
        101,
        "one two",
        ["0a", "0b"],
        false
    ]);
    let switched = json!(["4294967298", 1, null, "72", 102, "moved", ["0c"], true]);
    let collision = json!(["65539", 1, null, "72", 103, "replacement", [], false]);
    let message = |stable_id, version, timestamp, text, attributes| {
        json!([
            "42",
            1,
            2_147_433_644,
            stable_id,
            version,
            null,
            "72",
            timestamp,
            text,
            attributes,
            true
        ])
    };
    let first = message(1, 100_000, 101, "one", json!(["0a"]));
    let second = message(1, 200_001, 101, "one two", json!(["0a", "0b"]));
    let echo = message(1, 300_002, 101, "one two", json!(["0a", "0b"]));
    let moved = message(1, 400_003, 102, "moved", json!(["0c"]));
    let replacement = message(2, 100_000, 103, "replacement", json!([]));
    let empty = json!([false, []]);
    let shown = |message| json!([false, [[message, false]]]);
    draft_case(
        "DRAFT01",
        vec![
            (json!(["drafts", "tx", ["peers", "42", "72"]]), json!([])),
            (
                json!(["drafts", "watch", "first", ["history", root, [0], null]]),
                json!([empty]),
            ),
            (
                json!(["drafts", "watch", "other", ["history", root, [1], null]]),
                json!([empty]),
            ),
            (
                json!(["drafts", "watch", "tagged", ["history", root, [0, 1], 8]]),
                json!([empty]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [root, "replace", initial]],
                    ["get", root],
                    ["history", root, [0]]
                ]),
                json!([
                    [[root, null]],
                    ["4294967298", 1, "72", 101, "one", ["0a"], false],
                    shown(&first)
                ]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[shown(&first)], [empty], []]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "extend", " two", ["0b"]]]]),
                json!([[[root, initial]]]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[shown(&second)], [empty], []]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "echo"]]]),
                json!([[[root, extended]]]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[shown(&echo)], [empty], []]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [root, "replace", switched]],
                    ["history", root, [0]]
                ]),
                json!([[[root, extended]], empty]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[empty], [shown(&moved)], []]),
            ),
            (
                json!(["drafts", "snapshot", ["typing", root]]),
                json!([moved]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "replace", collision]]]),
                json!([[[root, switched]]]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[empty], [shown(&replacement)], []]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "remove"]], ["get", root]]),
                json!([[[root, collision]], null]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[empty], [empty], []]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "remove"]]]),
                json!([[[root, null]]]),
            ),
            (
                json!(["drafts", "drain", "first", "other", "tagged"]),
                json!([[], [], []]),
            ),
            (
                json!(["drafts", "unwatch", "first", "other", "tagged"]),
                json!([]),
            ),
        ],
    );
}

#[test]
fn combining_multiple_draft_locations_receives_each_existing_value() {
    let root = json!(["42", null]);
    let topic_id = "9007199254740993";
    let topic = json!(["42", topic_id]);
    let absent = json!(["43", null]);
    let original = json!(["-1", 0, null, "99", 100, "root", ["00"], false]);
    let thread_draft = json!(["2", 0, topic_id, "72", 101, "topic", [], false]);
    let merged = json!(["-1", 0, null, "99", 100, "root!", ["00", "ff"], false]);
    let thread_message = json!([
        "42",
        1,
        2_147_433_645,
        2,
        100_000,
        topic_id,
        "72",
        101,
        "topic",
        [],
        true
    ]);
    let restored_author = json!([
        "42",
        1,
        2_147_433_647,
        1,
        200_001,
        null,
        "99",
        100,
        "root!",
        ["00", "ff"],
        true
    ]);
    draft_case(
        "DRAFT02",
        vec![
            (
                json!([
                    "drafts",
                    "tx",
                    ["peers", "42", "72"],
                    ["merge", [root, "replace", original]],
                    ["merge", [topic, "replace", thread_draft]]
                ]),
                json!([[[root, null]], [[topic, null]]]),
            ),
            (
                json!(["drafts", "watch", "root", ["typing", root]]),
                json!([null]),
            ),
            (
                json!(["drafts", "watch", "topic", ["typing", topic]]),
                json!([thread_message]),
            ),
            (
                json!(["drafts", "watch", "active", ["active"]]),
                json!([[root, topic]]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    [
                        "merge",
                        [absent, "remove"],
                        [topic, "remove"],
                        [root, "extend", "!", ["ff"]]
                    ],
                    ["get", root],
                    ["get", topic],
                    ["get", absent],
                    ["history", root, [0]]
                ]),
                json!([
                    [[root, original], [topic, thread_draft], [absent, null]],
                    ["-1", 1, "99", 100, "root!", ["00", "ff"], false],
                    null,
                    null,
                    [false, []]
                ]),
            ),
            (
                json!(["drafts", "drain", "root", "topic", "active"]),
                json!([[null], [null], [[root]]]),
            ),
            (json!(["drafts", "tx", ["peers", "99"]]), json!([])),
            (
                json!(["drafts", "snapshot", ["typing", root]]),
                json!([restored_author]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    ["history", root, [0]],
                    ["merge", [root, "remove"]]
                ]),
                json!([[false, [[restored_author, false]]], [[root, merged]]]),
            ),
            (
                json!(["drafts", "drain", "root", "topic", "active"]),
                json!([[null], [], [[]]]),
            ),
            (
                json!(["drafts", "unwatch", "root", "topic", "active"]),
                json!([]),
            ),
        ],
    );
}

#[test]
fn expired_active_draft_is_removed_and_stopped_draft_remains() {
    let active = json!(["42", null]);
    let stopped = json!(["42", "70"]);
    draft_case(
        "DRAFT03",
        vec![
            (
                json!([
                    "drafts",
                    "tx",
                    ["peers", "42", "72"],
                    [
                        "merge",
                        [
                            active,
                            "replace",
                            ["1", 0, null, "72", 100, "typing", [], false]
                        ]
                    ],
                    [
                        "merge",
                        [
                            stopped,
                            "replace",
                            ["2", 0, "70", "72", 100, "finished", [], true]
                        ]
                    ]
                ]),
                json!([[[active, null]], [[stopped, null]]]),
            ),
            (json!(["drafts", "await-expiry"]), json!([[active], []])),
            (
                json!(["drafts", "tx", ["get", active], ["get", stopped]]),
                json!([null, ["2", 2, "72", 100, "finished", [], true]]),
            ),
            (
                json!(["drafts", "snapshot", ["typing", stopped]]),
                json!([[
                    "42",
                    1,
                    2_147_433_645,
                    2,
                    100_000,
                    "70",
                    "72",
                    100,
                    "finished",
                    [],
                    true
                ]]),
            ),
        ],
    );
}
