use super::*;

pub fn cases() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    vec![
        ("SP-D05-hole-intervals", hole_intervals()),
        ("SP-D05-hole-spaces", hole_spaces()),
        ("SP-D06-tag-indexes", tag_indexes()),
        ("SP-D06-tag-window-cap", tag_window_cap()),
        ("SP-D07-read-marks", read_marks()),
        ("SP-D07-read-recovery", read_recovery()),
        ("SP-D08-chat-pages", chat_pages()),
        ("SP-D09-operation-log", operation_log()),
        ("SP-D09-merged-order", merged_order()),
        ("SP-D10-peer-links", peer_links()),
    ]
}

fn restart() -> (Value, Value) {
    (json!(["restart"]), json!([]))
}

fn hole_intervals() -> Vec<(Value, Value)> {
    const LAST_ID: i32 = i32::MAX - 1;
    vec![
        (
            json!([
                "holes",
                "tx",
                ["close", 901, 0, null, [], 1, LAST_ID],
                ["list", 901, 0, null, [], 1, LAST_ID],
                ["contains", 901, 0, null, 1]
            ]),
            json!([[], {}]),
        ),
        (
            json!([
                "holes",
                "tx",
                ["open", 901, 0, null, [], 0, 0],
                ["open", 901, 0, null, [], i32::MAX, i32::MAX],
                ["list", 901, 0, null, [], 0, i32::MAX]
            ]),
            json!([[]]),
        ),
        (
            json!([
                "holes",
                "tx",
                ["open", 901, 0, null, [], LAST_ID - 2, i32::MAX],
                ["open", 901, 0, null, [], -2, 3],
                ["list", 901, 0, null, [], 2, LAST_ID - 1],
                ["contains", 901, 0, null, 1],
                ["contains", 901, 0, null, LAST_ID],
                ["contains", 901, 0, null, i32::MIN],
                ["contains", 901, 0, null, i32::MAX]
            ]),
            json!([[[2, 3], [LAST_ID - 2, LAST_ID - 1]],
                {".everywhere": [1, 3]}, {".everywhere": [LAST_ID - 2, LAST_ID]}, {}, {}]),
        ),
        (
            json!([
                "holes",
                "tx",
                ["open", 901, 0, null, [], 12, 15],
                ["open", 901, 0, null, [], 6, 10],
                ["open", 901, 0, null, [], 6, 10],
                ["open", 901, 0, null, [], 7, 9],
                ["list", 901, 0, null, [], 4, 16]
            ]),
            json!([[[6, 10], [12, 15]]]),
        ),
        (
            json!([
                "holes",
                "tx",
                ["open", 901, 0, null, [], 11, 11],
                ["list", 901, 0, null, [], 4, 16],
                ["close", 901, 0, null, [], 8, 13],
                ["close", 901, 0, null, [], 8, 13],
                ["list", 901, 0, null, [], 4, 16]
            ]),
            json!([[[6, 15]], [[6, 7], [14, 15]]]),
        ),
        restart(),
        (
            json!([
                "holes",
                "tx",
                ["list", 901, 0, null, [], 4, 16],
                ["contains", 901, 0, null, 7],
                ["contains", 901, 0, null, 8],
                ["contains", 901, 0, null, 14]
            ]),
            json!([[[6, 7], [14, 15]], {".everywhere": [6, 7]}, {}, {".everywhere": [14, 15]}]),
        ),
    ]
}

fn hole_spaces() -> Vec<(Value, Value)> {
    const LAST_ID: i32 = i32::MAX - 1;
    vec![
        (
            json!([
                "holes",
                "tx",
                ["close", 904, 0, null, [], 1, LAST_ID],
                ["close", 904, 0, 12, [], 1, LAST_ID],
                ["close", 904, 0, 12, ["ab", 2], 1, LAST_ID],
                ["close", 904, 0, 12, ["ab", 4], 1, LAST_ID],
                ["open", 904, 0, 12, [], 5, 8],
                ["open", 904, 0, 12, ["ab", 2], 7, 9],
                ["open", 904, 0, 12, ["ab", 4], 7, 9],
                ["close", 904, 0, 12, ["ab", 2], 8, 8]
            ]),
            json!([]),
        ),
        restart(),
        (
            json!([
                "holes",
                "tx",
                ["list", 904, 0, null, [], 5, 9],
                ["list", 904, 0, 12, [], 5, 9],
                ["list", 904, 0, 12, ["ab", 2], 5, 9],
                ["list", 904, 0, 12, ["ab", 4], 5, 9],
                ["contains", 904, 0, 12, 8]
            ]),
            json!([[], [[5, 8]], [[7, 7], [9, 9]], [[7, 9]], {}]),
        ),
    ]
}

fn tag_indexes() -> Vec<(Value, Value)> {
    vec![
        (
            json!([
                "tags",
                62,
                "tx",
                ["get", 8],
                ["regular", 1, null],
                ["custom", "00ff", 71, 1],
                ["local", 2],
                ["summary", 1, null, null]
            ]),
            json!([null, [], [], [], null]),
        ),
        (
            json!([
                "tags",
                62,
                "tx",
                ["add", 8, 500, 1, 2, 0, ["00ff"], 71],
                ["add", 8, 500, 1, 2, 0, ["00ff"], 71],
                ["get", 8],
                ["regular", 1, 71],
                ["custom", "00ff", 71, 0],
                ["local", 2]
            ]),
            json!([[8, 500, 1, 2, 0, ["00ff"], 71], [8], [8], [[62, 8]]]),
        ),
        (
            json!([
                "tags",
                62,
                "tx",
                ["add", 9, 200, 1, 0, 0, ["00ff"], 71],
                ["add", 3, 500, 1, 0, 0, ["00ff"], 72],
                ["add", 4, 600, 2, 0, 0, ["00ff00"], 71],
                ["regular", 1, null],
                ["custom", "00ff", null, 0],
                ["custom", "00ff", 71, 1],
                ["custom", "00ff00", null, 1],
                ["id-range", 0, 0, 9, -1, false],
                ["id-range", 0, 3, 8, 2, true],
                ["range", 1, 0, 9, 2, true],
                ["thread-range", 71, 1, 0, 9, 1, false],
                ["regular", 1, 73]
            ]),
            json!([
                [8, 3, 9],
                [8, 3, 9],
                [8],
                [4],
                [3, 4, 8, 9],
                [8, 4],
                [8, 3],
                [9],
                []
            ]),
        ),
        (
            json!([
                "tags",
                62,
                "tx",
                ["edit", 7, 900, 1, 2, 0, ["00ff"], 71, 6],
                ["delete", 6],
                ["get", 6],
                ["get", 7],
                ["regular", 1, null],
                ["local", 2]
            ]),
            json!([null, null, [8, 3, 9], [[62, 8]]]),
        ),
        (
            json!([
                "tags",
                62,
                "tx",
                ["edit", 8, 100, 2, 0, 0, ["00ff00"], 71, 8],
                ["delete", 3],
                ["delete", 3]
            ]),
            json!([]),
        ),
        restart(),
        (
            json!([
                "tags",
                62,
                "tx",
                ["get", 8],
                ["get", 3],
                ["regular", 1, null],
                ["regular", 2, 71],
                ["custom", "00ff", 71, 0],
                ["custom", "00ff00", 71, 0],
                ["local", 2]
            ]),
            json!([
                [8, 100, 2, 0, 0, ["00ff00"], 71],
                null,
                [9],
                [4, 8],
                [9],
                [4, 8],
                []
            ]),
        ),
    ]
}

fn tag_window_cap() -> Vec<(Value, Value)> {
    let mut add = vec![json!("tags"), json!(64), json!("tx")];
    add.extend((1..=1001).map(|id| json!(["add", id, 1000 + id, 1, 0, 0, [], null])));
    vec![
        (Value::Array(add), json!([])),
        (
            json!([
                "tags",
                64,
                "tx",
                ["regular", 1, null],
                ["range", 1, 1, 2, 0, false]
            ]),
            json!([(2..=1001).rev().collect::<Vec<_>>(), [1, 2]]),
        ),
    ]
}

fn read_marks() -> Vec<(Value, Value)> {
    let marked = json!([2, true, true, [[0, 10, 8, 10, 2, true]]]);
    let advanced = json!([1, false, true, [[0, 12, 12, 10, 1, false]]]);
    let merged = json!([
        1,
        true,
        true,
        [[0, 12, 12, 10, 1, false], [2, 5, 200, 9, 190, 0, true]]
    ]);
    vec![
        (json!(["counters", "read", 47, 0]), json!([null, null, 0])),
        (
            json!(["counters", "boundary", 47, 0, 10, 1000]),
            json!([null, null]),
        ),
        (
            json!(["counters", "ids", 47, 0, 10, 8, 10, 0, false]),
            json!([]),
        ),
        (json!(["counters", "add", 47, 0, [12, 14]]), json!([])),
        (json!(["counters", "add", 47, 0, [12]]), json!([])),
        (json!(["counters", "mark", 47, 0, true, false]), json!([])),
        (json!(["counters", "mark", 47, 0, true, false]), json!([])),
        (
            json!(["counters", "read", 47, 0]),
            json!([marked, marked, 2]),
        ),
        (json!(["counters", "incoming", 47, 0, 12]), json!([])),
        (json!(["counters", "incoming", 47, 0, 10]), json!([])),
        (json!(["counters", "outgoing", 47, 0, 12]), json!([])),
        (json!(["counters", "outgoing", 47, 0, 7]), json!([])),
        (
            json!(["counters", "read", 47, 0]),
            json!([advanced, advanced, 1]),
        ),
        (
            json!(["counters", "indices", 47, 2, 5, 200, 9, 190, 0, true]),
            json!([]),
        ),
        (
            json!(["counters", "boundary", 47, 0, 12, 99999]),
            json!([true, true]),
        ),
        (
            json!(["counters", "boundary", 47, 0, 13, 0]),
            json!([false, false]),
        ),
        (
            json!(["counters", "boundary", 47, 2, 5, 200]),
            json!([true, false]),
        ),
        (
            json!(["counters", "boundary", 47, 2, 6, 200]),
            json!([false, false]),
        ),
        (
            json!(["counters", "boundary", 47, 2, 100, 180]),
            json!([true, true]),
        ),
        (
            json!(["counters", "boundary", 47, 3, 1, 0]),
            json!([false, false]),
        ),
        restart(),
        (
            json!(["counters", "read", 47, 0]),
            json!([merged, merged, 1]),
        ),
    ]
}

fn read_recovery() -> Vec<(Value, Value)> {
    let zero = json!([0, false, false, [[0, 1, 1, 6, 0, false]]]);
    vec![
        (json!(["counters", "incoming", 48, 0, 3]), json!([])),
        (
            json!(["counters", "sync", 48, 0]),
            json!([["validate"], ["validate"]]),
        ),
        (
            json!(["counters", "ids", 48, 0, 1, 1, 1, 0, false]),
            json!([]),
        ),
        (json!(["counters", "add", 48, 0, [3, 4, 6]]), json!([])),
        (
            json!(["counters", "ids", 48, 0, 1, 1, 6, 1, false]),
            json!([]),
        ),
        (
            json!(["counters", "delete", 48, 0, [3, 4, 6, 6, 7]]),
            json!([]),
        ),
        (json!(["counters", "read", 48, 0]), json!([zero, zero, 0])),
        restart(),
        (
            json!(["counters", "sync", 48, 0]),
            json!([["validate"], ["validate"]]),
        ),
        (json!(["counters", "ack", 48, 0]), json!([])),
        (json!(["counters", "sync", 48, 0]), json!([null, null])),
    ]
}

fn chat_pages() -> Vec<(Value, Value)> {
    vec![
        (
            json!(["chats", "tx", ["index", 11], ["page", 0, 1], ["pins", 0]]),
            json!([null, [[], false, []], []]),
        ),
        (
            json!([
                "chats",
                "tx",
                ["peer", 11, "Older pin"],
                ["include", 11, 0, null],
                ["message", 11, 1, 100, "a"],
                ["peer", 12, "Lower peer"],
                ["include", 12, 0, null],
                ["message", 12, 1, 300, "b"],
                ["peer", 13, "Higher peer"],
                ["include", 13, 0, null],
                ["message", 13, 1, 300, "c"],
                ["include", 14, 0, null],
                ["message", 14, 2, 300, "missing peer"],
                ["pin", 0, [11]]
            ]),
            json!([]),
        ),
        (
            json!([
                "chats",
                "tx",
                ["pin", 0, [11]],
                ["message", 13, 1, 300, "c"]
            ]),
            json!([]),
        ),
        (
            json!(["chats", "tx", ["page", 0, 2], ["page", 0, 4], ["pins", 0]]),
            json!([
                [[[11, 1, 100, 0], [14, 2, 300, -1]], false, [11]],
                [
                    [
                        [11, 1, 100, 0],
                        [14, 2, 300, -1],
                        [13, 1, 300, -1],
                        [12, 1, 300, -1]
                    ],
                    false,
                    [11, 13, 12]
                ],
                [11]
            ]),
        ),
        (
            json!([
                "chats",
                "tx",
                ["hole", 0, 15, 1, 350],
                ["hole", 0, 15, 1, 350],
                ["removeHole", 0, 15, 2, 350],
                ["delete", 11, 2],
                ["exclude", 16]
            ]),
            json!([]),
        ),
        restart(),
        (
            json!([
                "chats",
                "tx",
                ["page", 0, 1],
                ["page", 0, 2],
                ["page", 0, 0],
                ["index", 11],
                ["index", 16]
            ]),
            json!([
                [[[11, 1, 100, 0]], false, [11]],
                [[[11, 1, 100, 0]], true, [11]],
                [
                    [
                        [11, 1, 100, 0],
                        [14, 2, 300, -1],
                        [13, 1, 300, -1],
                        [12, 1, 300, -1]
                    ],
                    true,
                    [11, 13, 12]
                ],
                [0, 11, 1, 100, 0],
                null
            ]),
        ),
        (
            json!([
                "chats",
                "tx",
                ["removeHole", 0, 15, 1, 350],
                ["peer", 14, "Resolved"]
            ]),
            json!([]),
        ),
        (
            json!(["chats", "tx", ["page", 0, 2]]),
            json!([[[[11, 1, 100, 0], [14, 2, 300, -1]], false, [11, 14]]]),
        ),
    ]
}

fn operation_log() -> Vec<(Value, Value)> {
    vec![
        (
            json!([
                "ops",
                "tx",
                ["log-list", "51", 255, 0],
                ["log-next", "51", 255]
            ]),
            json!([[], 0]),
        ),
        (
            json!([
                "ops",
                "tx",
                ["log-add", "51", 255, i32::MAX, false, "old"],
                ["log-add", "51", 255, i32::MAX, false, "last"],
                ["log-add", "51", 255, 0, false, "first"],
                ["log-add", "52", 255, 0, false, "sibling"],
                ["log-add", "51", 0, 0, false, "other tag"],
                ["log-list", "51", 255, 1],
                ["log-list", "51", 255, 0],
                ["log-next", "51", 255]
            ]),
            json!([
                [["51", 0, null, "first"]],
                [["51", 0, null, "first"], ["51", i32::MAX, null, "last"]],
                0
            ]),
        ),
        (
            json!([
                "ops",
                "tx",
                ["log-update", "51", 255, 40, "move", "ghost"],
                ["log-remove", "51", 255, 40],
                ["log-reset", "51", 255, 4],
                ["log-add", "51", 255, null, true, "queued"],
                ["log-list", "51", 255, 2],
                ["log-next", "51", 255]
            ]),
            json!([
                null,
                false,
                [["51", 0, null, "first"], ["51", 4, 1, "queued"]],
                5
            ]),
        ),
        (
            json!([
                "ops",
                "tx",
                ["log-cut", "51", 255, i32::MAX - 1],
                ["log-list", "51", 255, 0]
            ]),
            json!([[["51", i32::MAX, null, "last"]]]),
        ),
        restart(),
        (
            json!([
                "ops",
                "tx",
                ["log-list", "51", 255, 0],
                ["log-next", "51", 255],
                ["log-list", "52", 255, 0],
                ["log-list", "51", 0, 0],
                ["log-cut", "51", 255, i32::MAX],
                ["log-list", "51", 255, 0]
            ]),
            json!([
                [["51", i32::MAX, null, "last"]],
                5,
                [["52", 0, null, "sibling"]],
                [["51", 0, null, "other tag"]],
                []
            ]),
        ),
        (
            json!([
                "ops",
                "tx",
                ["log-add", "51", 255, null, true, "resumed"],
                ["log-list", "51", 255, 0],
                ["log-next", "51", 255]
            ]),
            json!([[["51", 5, 2, "resumed"]], 6]),
        ),
    ]
}

fn merged_order() -> Vec<(Value, Value)> {
    let first = json!(["51", 9, 1, "older"]);
    let second = json!(["52", 0, 2, "other peer"]);
    let third = json!(["51", 2, 3, "newer"]);
    vec![
        (
            json!([
                "ops",
                "tx",
                ["log-add", "51", 8, 9, true, "older"],
                ["log-add", "52", 8, null, true, "other peer"],
                ["log-add", "51", 8, 2, true, "newer"],
                ["log-list", "51", 8, 0]
            ]),
            json!([[third, first]]),
        ),
        (
            json!(["ops", "watch", "merged", "all", 8, null, 2]),
            json!([[first, second]]),
        ),
        (
            json!(["ops", "watch", "merged", "one-peer", 8, "51", 2]),
            json!([[first, third]]),
        ),
        (json!(["ops", "unwatch", "all", "one-peer"]), json!([])),
    ]
}

fn peer_links() -> Vec<(Value, Value)> {
    const WIDE_PEER: i64 = 34_359_738_375;
    vec![
        (
            json!([
                "peers",
                "tx",
                ["associated", 7],
                ["get", 20],
                ["cached", 20],
                ["contactIds"],
                ["isContact", 20]
            ]),
            json!([[], null, null, [0, []], false]),
        ),
        (
            json!([
                "peers",
                "tx",
                ["put", WIDE_PEER, "Wide", 7, 8, true],
                ["put", 20, "Small", 7, null, false],
                ["put", 20, "Small", 7, null, false],
                ["contacts", WIDE_PEER, 20, WIDE_PEER, 20],
                ["contactCount", 31],
                ["cache", 20, [], null],
                ["get", WIDE_PEER]
            ]),
            json!([[WIDE_PEER, "Wide", 7, 8, true]]),
        ),
        (
            json!([
                "peers",
                "tx",
                ["associated", 7],
                ["associated", 8],
                ["contactIds"],
                ["cached", 20],
                ["cached", 21]
            ]),
            json!([[20, WIDE_PEER], [], [31, [20, WIDE_PEER]], [[], null], null]),
        ),
        (
            json!([
                "peers",
                "tx",
                ["reject", WIDE_PEER, "Rejected", 8, 7, false],
                ["reject", 21, "Absent", 7, null, false],
                ["cache", 20, null, null],
                ["get", WIDE_PEER],
                ["get", 21],
                ["associated", 7],
                ["associated", 8],
                ["cached", 20]
            ]),
            json!([
                [WIDE_PEER, "Wide", 7, 8, true],
                null,
                [20, WIDE_PEER],
                [],
                [[], null]
            ]),
        ),
        (
            json!([
                "peers",
                "tx",
                ["put", WIDE_PEER, "Moved", 8, 7, false],
                ["put", 20, "Detached", null, 8, true],
                ["contacts"],
                ["get", WIDE_PEER],
                ["associated", 7],
                ["associated", 8]
            ]),
            json!([[WIDE_PEER, "Moved", 8, 7, false], [20, WIDE_PEER], []]),
        ),
        restart(),
        (
            json!([
                "peers",
                "tx",
                ["associated", 7],
                ["associated", 8],
                ["get", WIDE_PEER],
                ["get", 20],
                ["contactIds"],
                ["isContact", WIDE_PEER],
                ["cached", 20]
            ]),
            json!([
                [],
                [WIDE_PEER],
                [WIDE_PEER, "Moved", 8, 7, false],
                [20, "Detached", null, 8, true],
                [31, []],
                false,
                [[], null]
            ]),
        ),
    ]
}
