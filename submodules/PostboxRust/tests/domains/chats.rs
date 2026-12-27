use super::*;

fn chat_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn seed_chats() -> (Value, Value) {
    (
        json!([
            "chats",
            "tx",
            ["peer", 11, "Alpha"],
            ["include", 11, 0, null],
            ["message", 11, 1, 120, "a"],
            ["peer", 12, "Beta"],
            ["include", 12, 0, null],
            ["message", 12, 1, 310, "b"],
            ["peer", 13, "Gamma"],
            ["include", 13, 0, null],
            ["message", 13, 1, 220, "c"],
            ["peer", 14, "Archive"],
            ["include", 14, 1, null],
            ["message", 14, 1, 250, "d"],
            ["pin", 0, [11, 13]]
        ]),
        json!([]),
    )
}

#[test]
fn pages_count_missing_peers_and_holes_before_rendering() {
    chat_case(
        "chats-pages",
        vec![
            seed_chats(),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 15, 0, null],
                    ["message", 15, 1, 400, "unknown"]
                ]),
                json!([]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["page", 0, 3],
                    ["page", 0, 4],
                    ["page", 1, 4]
                ]),
                json!([
                    [
                        [[11, 1, 120, 0], [13, 1, 220, 1], [15, 1, 400, -1]],
                        false,
                        [11, 13]
                    ],
                    [
                        [
                            [11, 1, 120, 0],
                            [13, 1, 220, 1],
                            [15, 1, 400, -1],
                            [12, 1, 310, -1]
                        ],
                        false,
                        [11, 13, 12]
                    ],
                    [[[14, 1, 250, -1]], false, [14]]
                ]),
            ),
            (json!(["chats", "tx", ["hole", 0, 12, 2, 350]]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "chats",
                    "tx",
                    ["page", 0, 3],
                    ["page", 0, 4],
                    ["page", 0, 5]
                ]),
                json!([
                    [
                        [[11, 1, 120, 0], [13, 1, 220, 1], [15, 1, 400, -1]],
                        false,
                        [11, 13]
                    ],
                    [
                        [[11, 1, 120, 0], [13, 1, 220, 1], [15, 1, 400, -1]],
                        true,
                        [11, 13]
                    ],
                    [
                        [
                            [11, 1, 120, 0],
                            [13, 1, 220, 1],
                            [15, 1, 400, -1],
                            [12, 1, 310, -1]
                        ],
                        true,
                        [11, 13, 12]
                    ]
                ]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["removeHole", 0, 12, 2, 350],
                    ["peer", 15, "Restored"]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["page", 0, 4]]),
                json!([[
                    [
                        [11, 1, 120, 0],
                        [13, 1, 220, 1],
                        [15, 1, 400, -1],
                        [12, 1, 310, -1]
                    ],
                    false,
                    [11, 13, 15, 12]
                ]]),
            ),
        ],
    );
}

#[test]
fn pin_permutations_and_archive_moves_preserve_independent_orders() {
    let mut steps = vec![seed_chats()];
    for pins in [
        vec![13, 11],
        vec![12, 11, 13],
        vec![13],
        vec![],
        vec![11, 12],
    ] {
        let mut rows = vec![];
        let mut ids = vec![];
        for (id, time) in [(12, 310), (13, 220), (11, 120)] {
            let pin = pins
                .iter()
                .position(|&p| p == id)
                .map(|p| p as i32)
                .unwrap_or(-1);
            rows.push([id, 1, time, pin]);
        }
        rows.sort_by_key(|r| if r[3] >= 0 { (0, r[3]) } else { (1, -r[2]) });
        ids.extend(rows.iter().map(|r| r[0]));
        steps.push((
            json!(["chats", "tx", ["pin", 0, pins], ["pin", 1, [14]]]),
            json!([]),
        ));
        steps.push((
            json!(["chats", "tx", ["pins", 0], ["pins", 1], ["page", 0, 10]]),
            json!([pins, [14], [rows, false, ids]]),
        ));
    }
    steps.extend([
        (
            json!(["chats", "tx", ["include", 12, 1, null], ["exclude", 13]]),
            json!([]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "chats",
                "tx",
                ["pins", 0],
                ["pins", 1],
                ["index", 12],
                ["index", 13],
                ["page", 0, 10],
                ["page", 1, 10]
            ]),
            json!([
                [11],
                [14],
                [1, 12, 1, 310, -1],
                null,
                [[[11, 1, 120, 0]], false, [11]],
                [[[14, 1, 250, 0], [12, 1, 310, -1]], false, [14, 12]]
            ]),
        ),
        (
            json!(["chats", "tx", ["include", 13, 0, null], ["pin", 1, []]]),
            json!([]),
        ),
        (
            json!(["chats", "tx", ["page", 0, 10], ["page", 1, 10]]),
            json!([
                [[[11, 1, 120, 0], [13, 1, 220, -1]], false, [11, 13]],
                [[[12, 1, 310, -1], [14, 1, 250, -1]], false, [12, 14]]
            ]),
        ),
    ]);
    chat_case("chats-pins", steps);
}

#[test]
fn inclusion_floors_and_empty_pins_survive_message_deletion() {
    chat_case(
        "chats-inclusion",
        vec![
            (
                json!([
                    "chats",
                    "tx",
                    ["peer", 11, "A"],
                    ["peer", 12, "B"],
                    ["include", 11, 0, 200],
                    ["include", 12, 0, null]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["index", 11], ["index", 12]]),
                json!([[0, 11, 0, 200, -1], null]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["pin", 0, [12]],
                    ["message", 11, 1, 100, "old"]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["index", 11], ["index", 12]]),
                json!([[0, 11, 0, 200, -1], [0, 12, 0, 0, 0]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["message", 11, 2, 200, "equal"],
                    ["message", 12, 1, 250, "new"]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["index", 11], ["index", 12]]),
                json!([[0, 11, 2, 200, -1], [0, 12, 1, 250, 0]]),
            ),
            (
                json!(["chats", "tx", ["delete", 11, 2], ["delete", 12, 1]]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["chats", "tx", ["index", 11], ["index", 12]]),
                json!([[0, 11, 0, 200, -1], [0, 12, 0, 0, 0]]),
            ),
            (
                json!(["chats", "tx", ["pin", 0, []], ["include", 11, 0, null]]),
                json!([]),
            ),
            (
                json!(["chats", "tx", ["index", 11], ["index", 12]]),
                json!([[0, 11, 1, 100, -1], null]),
            ),
        ],
    );
}

#[test]
fn folder_and_server_pin_marks_are_strict_and_process_local() {
    chat_case(
        "chats-marks",
        vec![
            (
                json!([
                    "chats",
                    "tx",
                    ["marks"],
                    ["folderSince", 11, 0],
                    ["pinsSince", 1, 0]
                ]),
                json!([[0, 0], false, null]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["noteFolder", 11],
                    ["notePins", 0, [12, 11]],
                    ["marks"]
                ]),
                json!([[1, 1]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["noteFolder", 12],
                    ["notePins", 1, [14]],
                    ["folderSince", 11, 1],
                    ["folderSince", 12, 1],
                    ["pinsSince", 0, 0],
                    ["pinsSince", 0, 1],
                    ["pinsSince", 1, 1],
                    ["pinsSince", 1, 2],
                    ["marks"]
                ]),
                json!([false, true, [12, 11], null, [14], null, [2, 2]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["noteFolder", 11],
                    ["notePins", 0, []],
                    ["folderSince", 11, 1],
                    ["folderSince", 11, 3],
                    ["pinsSince", 0, 0],
                    ["pinsSince", 1, 2],
                    ["marks"],
                    ["pins", 1]
                ]),
                json!([true, false, [], null, [3, 3], []]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "chats",
                    "tx",
                    ["marks"],
                    ["folderSince", 11, 0],
                    ["pinsSince", 1, 0]
                ]),
                json!([[0, 0], false, null]),
            ),
        ],
    );
}

#[test]
fn filtered_view_readds_main_pin_as_ordinary_chat_without_duplicates() {
    chat_case(
        "chats-filter",
        vec![
            seed_chats(),
            (
                json!(["chats", "watch", 0, 13, [], [], [], []]),
                json!([[[11, 1, 120, -1, 1], [12, 1, 310, -1, 1]]]),
            ),
            (json!(["chats", "tx", ["allow", 13]]), json!([])),
            (
                json!(["chats", "drain"]),
                json!([[
                    [11, 1, 120, -1, 1],
                    [13, 1, 220, -1, 1],
                    [12, 1, 310, -1, 1]
                ]]),
            ),
            (
                json!(["chats", "tx", ["message", 13, 2, 460, "next"]]),
                json!([]),
            ),
            (
                json!(["chats", "drain"]),
                json!([[
                    [11, 1, 120, -1, 1],
                    [12, 1, 310, -1, 1],
                    [13, 2, 460, -1, 2]
                ]]),
            ),
            (json!(["chats", "stop"]), json!([])),
            (json!(["chats", "tx", ["delete", 13, 2]]), json!([])),
            (json!(["chats", "drain"]), json!([])),
            (
                json!(["chats", "watch", 0, 11, [11], [13], [14, 12], [1]]),
                json!([[[11, 1, 120, -1, 1], [12, 1, 310, 1, 1], [14, 1, 250, 0, 1]]]),
            ),
            (json!(["chats", "stop"]), json!([])),
        ],
    );
}

#[test]
fn tail_emits_one_snapshot_per_batch_and_restores_previous_top() {
    chat_case(
        "chats-tail",
        vec![
            seed_chats(),
            (
                json!(["chats", "watch", 0]),
                json!([[[12, 1, 310, -1, 1], [13, 1, 220, 1, 1], [11, 1, 120, 0, 1]]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["pin", 0, []],
                    ["message", 11, 2, 410, "new"],
                    ["message", 12, 2, 340, "other"]
                ]),
                json!([]),
            ),
            (
                json!(["chats", "drain"]),
                json!([[
                    [13, 1, 220, -1, 1],
                    [12, 2, 340, -1, 2],
                    [11, 2, 410, -1, 2]
                ]]),
            ),
            (
                json!(["chats", "tx", ["delete", 11, 2], ["include", 12, 1, null]]),
                json!([]),
            ),
            (
                json!(["chats", "drain"]),
                json!([[[11, 1, 120, -1, 1], [13, 1, 220, -1, 1]]]),
            ),
            (json!(["chats", "stop"]), json!([])),
            (
                json!(["chats", "watch", 1]),
                json!([[[14, 1, 250, -1, 1], [12, 2, 340, -1, 2]]]),
            ),
            (json!(["chats", "stop"]), json!([])),
        ],
    );
}
