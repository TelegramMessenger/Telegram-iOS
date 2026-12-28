use serde_json::{json, Value};

const USER: [i64; 2] = [0, 7];
const GROUP: [i64; 2] = [1, 8];
const FORUM: [i64; 2] = [2, 10];
const MONOFORUM: [i64; 2] = [2, 11];
const PLAIN: [i64; 2] = [2, 12];
const SECRET: [i64; 2] = [3, 9];

fn run(name: &str, transactions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-statemore_tally",
        &[json!({"transactions": transactions})],
    )
    .into_iter()
    .next()
    .unwrap_or_else(|| panic!("no output for {name}"))
}

fn channels() -> Value {
    json!([
        ["channel", FORUM, "forum", 5],
        ["channel", MONOFORUM, "monoforum", 5],
        ["channel", PLAIN, "plain", null]
    ])
}

fn reset(peer: [i64; 2], thread: Option<i64>, top: i32, counts: [i32; 3]) -> Value {
    json!(["write", peer, thread, top, counts, "reset", null, false, null])
}

fn state(peer: [i64; 2], thread: Option<i64>, kind: &str) -> Value {
    json!(["state", peer, thread, kind])
}

#[test]
fn chats_keep_every_kind_and_only_forum_and_monoforum_threads_keep_theirs() {
    let all = json!(["mention", "reaction", "poll"]);
    let actual = run(
        "kinds",
        json!([
            channels(),
            [
                ["kinds", SECRET, null],
                ["kinds", USER, null],
                ["kinds", USER, 1],
                ["kinds", FORUM, 1],
                ["kinds", MONOFORUM, 1],
                ["kinds", PLAIN, 1],
                ["kinds", PLAIN, null],
                reset(SECRET, None, 20, [2, 1, 1]),
                reset(MONOFORUM, Some(1), 20, [2, 1, 1]),
                ["one", MONOFORUM, 1, "mention", 20, 4],
                ["one", PLAIN, 1, "reaction", 20, 4],
                reset(PLAIN, None, 0, [2, 1, 1]),
                reset(GROUP, None, 0, [0, 0, 0]),
                ["forget", USER, null, "mention"]
            ],
            [
                state(SECRET, None, "mention"),
                state(MONOFORUM, Some(1), "mention"),
                state(MONOFORUM, Some(1), "reaction"),
                state(PLAIN, Some(1), "reaction"),
                state(PLAIN, None, "mention"),
                state(GROUP, None, "mention"),
                state(USER, None, "mention")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [[], all, [], all, ["reaction"], [], all],
            [
                null,
                null,
                [1, 0, true, [[1, 20]], []],
                null,
                null,
                [0, 0, true, [], []],
                null
            ]
        ])
    );
}

#[test]
fn a_page_confirms_an_equal_count_and_resets_a_different_or_raced_one() {
    let actual = run(
        "pages",
        json!([
            channels(),
            [[
                "write",
                FORUM,
                null,
                20,
                [2, 1, 0],
                "reset",
                [18, 19],
                false,
                null
            ]],
            [
                state(FORUM, None, "mention"),
                state(FORUM, None, "reaction"),
                state(FORUM, None, "poll"),
                ["forget", FORUM, null, "mention"]
            ],
            [
                state(FORUM, None, "mention"),
                [
                    "write",
                    FORUM,
                    null,
                    30,
                    [2, 1, 0],
                    "page",
                    null,
                    false,
                    null
                ]
            ],
            [
                state(FORUM, None, "mention"),
                [
                    "write",
                    FORUM,
                    null,
                    30,
                    [3, 1, 0],
                    "page",
                    null,
                    false,
                    null
                ]
            ],
            [
                state(FORUM, None, "mention"),
                ["mark"],
                ["keptOut", FORUM, null, 4, "mention"]
            ],
            [[
                "write",
                FORUM,
                null,
                40,
                [5, 2, 0],
                "page",
                null,
                true,
                null
            ]],
            [
                state(FORUM, None, "mention"),
                state(FORUM, None, "reaction")
            ],
            [[
                "write",
                FORUM,
                null,
                40,
                [5, 2, 0],
                "reset",
                null,
                true,
                null
            ]],
            [state(FORUM, None, "mention")]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [
                [2, 0, true, [[1, 20]], []],
                [1, 0, true, [[1, 20]], []],
                [0, 0, true, [], []]
            ],
            [[2, 0, false, [[1, 20]], []]],
            [[2, 0, true, [[1, 20]], []]],
            [[3, 0, true, [[1, 30]], []]],
            [],
            [[3, 0, false, [[1, 30]], []], [2, 0, true, [[1, 40]], []]],
            [],
            [[5, 0, true, [[1, 40]], []]]
        ])
    );
}

#[test]
fn a_key_written_ahead_of_the_store_is_forgotten_when_it_moves_before_catching_up() {
    let actual = run(
        "ahead",
        json!([
            channels(),
            [
                ["aheadPts", USER, 9],
                ["aheadPts", FORUM, null],
                ["aheadPts", PLAIN, 9],
                ["aheadPts", FORUM, 5],
                ["aheadPts", FORUM, 9]
            ],
            [
                ["write", FORUM, null, 20, [2, 2, 2], "reset", null, false, 9],
                ["write", USER, null, 20, [1, 0, 0], "reset", null, false, 9],
                [
                    "write",
                    MONOFORUM,
                    null,
                    20,
                    [1, 1, 1],
                    "reset",
                    null,
                    false,
                    9
                ]
            ],
            [["member", FORUM, null, 3, ["mention"], false], ["catchUp"]],
            [
                state(FORUM, None, "mention"),
                state(FORUM, None, "reaction"),
                state(USER, None, "mention"),
                state(MONOFORUM, None, "reaction")
            ],
            [["channel", MONOFORUM, "monoforum", 9], ["catchUp"]],
            [
                ["member", MONOFORUM, null, 3, ["reaction"], false],
                ["member", USER, null, 3, ["mention"], false],
                ["catchUp"]
            ],
            [
                state(MONOFORUM, None, "reaction"),
                state(USER, None, "mention")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [null, null, null, null, 9],
            [],
            [],
            [
                [2, 0, false, [[1, 20]], []],
                [2, 0, true, [[1, 20]], []],
                [1, 0, true, [[1, 20]], []],
                [1, 0, true, [[1, 20]], []]
            ],
            [],
            [],
            [[1, 0, false, [[1, 20]], []], [1, 0, false, [[1, 20]], []]]
        ])
    );
}

#[test]
fn unattributed_ids_forget_only_common_box_keys_that_could_count_them() {
    let actual = run(
        "unattributed",
        json!([
            channels(),
            [["store", [0, 6], 9, true], ["store", [0, 6], 10, false]],
            [
                reset(USER, None, 20, [2, 0, 0]),
                reset(GROUP, None, 20, [2, 0, 0]),
                reset([0, 6], None, 9, [1, 0, 0]),
                reset([0, 5], None, 20, [0, 0, 0]),
                reset(FORUM, None, 20, [2, 0, 0])
            ],
            [
                ["member", GROUP, null, 3, ["mention"], true],
                ["member", GROUP, null, 4, ["mention"], true]
            ],
            [
                state(USER, None, "mention"),
                state(GROUP, None, "mention"),
                state([0, 6], None, "mention"),
                state([0, 5], None, "mention")
            ],
            [["forgetUnattributed"]],
            [
                state(USER, None, "mention"),
                state(GROUP, None, "mention"),
                state([0, 6], None, "mention"),
                state([0, 5], None, "mention"),
                state(FORUM, None, "mention")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [],
            [],
            [
                [2, 0, true, [[1, 20]], []],
                [2, 2, false, [[1, 20]], [3, 4]],
                [1, 1, true, [], [9]],
                [0, 0, true, [], []]
            ],
            [],
            [
                [2, 0, false, [[1, 20]], []],
                [2, 0, false, [[1, 20]], []],
                [1, 1, true, [], [9]],
                [0, 0, true, [], []],
                [2, 0, true, [[1, 20]], []]
            ]
        ])
    );
}

#[test]
fn a_too_long_channel_forgets_every_key_of_the_chat_and_its_threads() {
    let actual = run(
        "too long",
        json!([
            channels(),
            [
                reset(FORUM, None, 20, [1, 1, 0]),
                reset(FORUM, Some(3), 15, [1, 0, 0]),
                reset(MONOFORUM, None, 20, [1, 0, 0])
            ],
            [["forgetTooLong", []], ["forgetTooLong", [FORUM, PLAIN]]],
            [
                state(FORUM, None, "mention"),
                state(FORUM, None, "reaction"),
                state(FORUM, None, "poll"),
                state(FORUM, Some(3), "mention"),
                state(MONOFORUM, None, "mention")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [],
            [
                [1, 0, false, [[1, 20]], []],
                [1, 0, false, [[1, 20]], []],
                [0, 0, false, [], []],
                [1, 0, false, [[1, 15]], []],
                [1, 0, true, [[1, 20]], []]
            ]
        ])
    );
}

#[test]
fn a_kept_out_push_unconfirms_the_chat_and_thread_keys_and_moves_their_versions() {
    let actual = run(
        "kept out",
        json!([
            channels(),
            [
                reset(FORUM, None, 20, [1, 1, 0]),
                reset(FORUM, Some(3), 15, [1, 1, 0])
            ],
            [
                ["version", FORUM, null, "reaction"],
                ["version", FORUM, 3, "reaction"],
                ["keptOut", FORUM, 3, 4, "reaction"]
            ],
            [
                state(FORUM, None, "reaction"),
                state(FORUM, Some(3), "reaction"),
                state(FORUM, None, "mention"),
                ["version", FORUM, null, "reaction"],
                ["version", FORUM, 3, "reaction"]
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [1, 1],
            [
                [1, 0, false, [[1, 20]], []],
                [1, 0, false, [[1, 15]], []],
                [1, 0, true, [[1, 20]], []],
                2,
                2
            ]
        ])
    );
}

#[test]
fn drift_is_reported_only_for_a_confirmed_count_with_no_local_read() {
    let actual = run(
        "drift",
        json!([
            channels(),
            [
                ["accountPts", 30],
                reset(USER, None, 20, [2, 0, 0]),
                reset(GROUP, None, 20, [2, 0, 0]),
                reset(FORUM, None, 20, [0, 3, 0])
            ],
            [
                ["forget", GROUP, null, "mention"],
                ["readAll", USER, "reaction", null],
                ["drift", USER, null, "mention", 2, 31],
                ["drift", USER, null, "mention", 5, 31],
                ["drift", GROUP, null, "mention", 5, 31],
                ["drift", [0, 1], null, "mention", 5, 31],
                ["drift", FORUM, null, "reaction", 1, null],
                ["readAll", USER, "mention", null],
                ["drift", USER, null, "mention", 5, 31]
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [
                null,
                [
                    2,
                    5,
                    31,
                    30,
                    "<key>: confirmed 2, server 5, answer pts 31, stored pts 30"
                ],
                null,
                null,
                [
                    3,
                    1,
                    null,
                    5,
                    "<key>: confirmed 3, server 1, answer pts none, stored pts 5"
                ],
                null
            ]
        ])
    );
}

#[test]
fn a_pending_local_read_of_the_kind_keeps_the_server_count_out() {
    let actual = run(
        "pending",
        json!([
            channels(),
            [
                ["store", USER, 4, false],
                ["store", GROUP, 4, false],
                reset(USER, None, 20, [2, 2, 2]),
                reset(GROUP, None, 20, [2, 2, 2])
            ],
            [
                ["pendingAction", USER, 4, "consume"],
                ["pendingAction", GROUP, 4, "react"],
                ["readAll", PLAIN, "poll", 3],
                ["pendingRead", USER, null, "mention"],
                ["pendingRead", USER, null, "reaction"],
                ["pendingRead", GROUP, null, "mention"],
                ["pendingRead", GROUP, null, "reaction"],
                ["pendingRead", GROUP, null, "poll"],
                ["pendingRead", PLAIN, null, "poll"],
                ["pendingRead", PLAIN, null, "reaction"],
                ["pendingRead", PLAIN, null, "mention"],
                ["queuedReadAll", PLAIN, 8, "poll"],
                ["queuedReadAll", PLAIN, null, "reaction"],
                ["queuedReadAll", PLAIN, null, "mention"],
                ["queuedReadAll", USER, null, "poll"],
                [
                    "write",
                    USER,
                    null,
                    30,
                    [7, 7, 7],
                    "page",
                    null,
                    false,
                    null
                ],
                reset(GROUP, None, 30, [7, 7, 7])
            ],
            [
                state(USER, None, "mention"),
                state(USER, None, "reaction"),
                state(GROUP, None, "mention"),
                state(GROUP, None, "reaction"),
                state(GROUP, None, "poll")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [true, false, false, true, true, true, false, false, true, false, false, false],
            [
                [2, 0, false, [[1, 20]], []],
                [7, 0, true, [[1, 30]], []],
                [7, 0, true, [[1, 30]], []],
                [2, 0, false, [[1, 20]], []],
                [2, 0, false, [[1, 20]], []]
            ]
        ])
    );
}

#[test]
fn an_unstored_message_joins_no_counter_while_its_delete_is_queued() {
    let actual = run(
        "queued",
        json!([
            channels(),
            [
                reset(PLAIN, None, 20, [1, 0, 0]),
                reset(FORUM, None, 20, [2, 0, 0]),
                reset(FORUM, Some(3), 20, [1, 0, 0])
            ],
            [
                ["queueRemove", PLAIN, null, [5]],
                ["queueClear", FORUM, 3, 10, null],
                ["queueClear", GROUP, null, 10, null],
                ["queueClear", USER, null, 10, 1],
                ["queued", PLAIN, null, 5],
                ["queued", PLAIN, null, 6],
                ["queued", FORUM, 3, 10],
                ["queued", FORUM, 3, 11],
                ["queued", FORUM, null, 10],
                ["queued", FORUM, 4, 10],
                ["queued", GROUP, 2, 10],
                ["queued", USER, null, 10],
                ["scheduledMember", PLAIN, 7],
                ["member", PLAIN, null, 5, ["mention"], true],
                ["member", FORUM, 3, 8, ["mention"], true],
                ["member", PLAIN, null, 6, ["mention"], true]
            ],
            [
                state(PLAIN, None, "mention"),
                state(FORUM, None, "mention"),
                state(FORUM, Some(3), "mention")
            ],
            [
                ["queueClear", FORUM, 3, 10, null],
                ["member", FORUM, 3, 8, ["mention"], false]
            ],
            [
                state(FORUM, None, "mention"),
                state(FORUM, Some(3), "mention")
            ]
        ]),
    );
    assert_eq!(
        actual,
        json!([
            [],
            [],
            [true, false, true, false, false, false, true, false],
            [
                [1, 1, false, [[1, 20]], [6]],
                [2, 0, true, [[1, 20]], []],
                [1, 0, true, [[1, 20]], []]
            ],
            [],
            [[2, 0, false, [[1, 20]], []], [1, 0, false, [[1, 20]], []]]
        ])
    );
}

#[test]
fn a_message_counts_unseen_attributes_and_a_kept_out_copy_is_seen() {
    let every = json!({"mention": [false, false], "reaction": [false, true], "poll": true});
    let actual = run(
        "membership",
        json!([[
            ["kindsOf", every],
            ["kindsOf", {"mention": [true, false], "reaction": [false], "poll": false}],
            ["kindsOf", {"mention": [false, true], "poll": null}],
            ["keptVersion", ["mention", "reaction", "poll"], every],
            ["keptVersion", ["reaction"], every],
            ["keptVersion", ["mention", "poll"], {"mention": [true, false], "reaction": [true], "poll": false}]
        ]]),
    );
    assert_eq!(
        actual,
        json!([[
            ["mention", "reaction", "poll"],
            [],
            [],
            {"attributes": 3, "media": 1, "mention": [false, true], "reaction": [false, false], "poll": false},
            {"attributes": 3, "media": 1, "mention": [false, false], "reaction": [false, false], "poll": true},
            {"attributes": 3, "media": 1, "mention": [true, false], "reaction": [true], "poll": false}
        ]])
    );
}
