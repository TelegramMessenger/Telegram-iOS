use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const TEAM: i64 = (1 << 32) | 30;
const FORUM: i64 = (2 << 32) | 40;
const TABS: i64 = (2 << 32) | 41;
const LINEAR: i64 = (2 << 32) | 42;
const LEFT: i64 = (2 << 32) | 43;
const MONO: i64 = (2 << 32) | 44;
const SEALED: i64 = (3 << 32) | 70;
const BASIC: i64 = (3 << 32) | 71;
const CLOSED: i64 = (3 << 32) | 72;

const FOREVER: i64 = 2147483647;
const LATER: i64 = 2000000000;

const MARK_UNREAD: &str = "messages.markDialogUnread";
const MARKS: &str = "messages.getDialogUnreadMarks";
const READ: &str = "messages.readHistory";
const CHANNEL_READ: &str = "channels.readHistory";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn request(constructor: u32, parts: &[Bytes]) -> Bytes {
    [words(&[constructor]), parts.concat()].concat()
}

fn peer_user(id: i64) -> Bytes {
    request(0xdde8a54c, &[long(id), long(id + 100)])
}

fn peers() -> Value {
    json!([
        {"id": ANN}, {"id": BOB}, {"id": TEAM}, {"id": FORUM, "forum": true},
        {"id": TABS, "forum": true, "tabs": true}, {"id": LINEAR, "forum": true},
        {"id": LEFT, "left": true}, {"id": MONO, "monoforum": true},
        {"id": SEALED, "user": ANN}, {"id": BASIC, "user": ANN}, {"id": CLOSED, "user": BOB}
    ])
}

fn secrets() -> Value {
    json!([
        {"peer": SEALED, "state": "layer"},
        {"peer": BASIC, "state": "basic"},
        {"peer": CLOSED, "state": "terminated"}
    ])
}

fn message(peer: i64, ns: i32, id: i32, extra: Value) -> Value {
    let mut fields = json!({"id": [peer, ns, id], "ts": id * 100});
    for (key, value) in extra.as_object().unwrap() {
        fields[key] = value.clone();
    }
    fields
}

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_read", &inputs)
}

fn case(fields: Value) -> Value {
    let mut input = json!({"peers": peers(), "secrets": secrets()});
    for (key, value) in fields.as_object().unwrap() {
        input[key] = value.clone();
    }
    if let Some(replies) = input.get("replies") {
        let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
        input["methods"] = json!(methods);
    }
    input
}

fn output(fields: Value) -> Value {
    let mut value = json!({
        "messages": [], "states": [], "threads": [], "operations": [], "pending": [],
        "requests": {}, "trace": []
    });
    for (key, field) in fields.as_object().unwrap() {
        value[key] = field.clone();
    }
    value
}

fn stored(attributes: Value, media: Value, pending: Value) -> Value {
    json!([attributes, media, pending])
}

#[test]
fn consuming_secret_content_and_timers_queues_read_receipts_by_layer() {
    let messages = json!([
        message(
            SEALED,
            2,
            1,
            json!({"random": 111, "attributes": [["content", false]]})
        ),
        message(SEALED, 2, 2, json!({"attributes": [["content", false]]})),
        message(
            SEALED,
            2,
            3,
            json!({"random": 333, "attributes": [["remove", 10, null]]})
        ),
        message(
            SEALED,
            2,
            4,
            json!({"random": 444, "attributes": [["clear", 10, null]]})
        ),
        message(
            SEALED,
            2,
            5,
            json!({"random": 555,
            "attributes": [["content", false], ["remove", 30, null]]})
        ),
        message(
            BASIC,
            2,
            1,
            json!({"random": 666, "attributes": [["remove", 10, null]]})
        ),
        message(
            CLOSED,
            2,
            1,
            json!({"random": 777,
            "attributes": [["content", false], ["remove", 10, null]]})
        ),
        message(
            ANN,
            0,
            1,
            json!({"outgoing": true, "attributes": [["content", false]]})
        ),
        message(
            ANN,
            0,
            2,
            json!({"attributes": [["remove", 10, null]], "media": ["video", 30]})
        ),
        message(ANN, 0, 3, json!({"attributes": [["remove", 10, LATER]]})),
        message(
            ANN,
            0,
            4,
            json!({"attributes": [["clear", FOREVER, null]], "media": ["video", 30]})
        ),
        message(
            ANN,
            0,
            5,
            json!({"attributes": [["mention", false, false], ["content", false]]})
        ),
    ]);
    let ids: Vec<Value> = messages
        .as_array()
        .unwrap()
        .iter()
        .map(|message| message["id"].clone())
        .collect();
    let mut actions: Vec<Value> = ids
        .iter()
        .map(|id| json!({"do": "consume", "message": id}))
        .collect();
    actions.push(json!({"do": "consume", "message": [ANN, 0, 99]}));
    actions.push(json!({"do": "settle"}));
    let result = run(vec![case(json!({
        "messages": messages,
        "actions": actions,
        "reportMessages": ids,
        "reportOperations": [SEALED, BASIC, CLOSED, ANN]
    }))]);
    let plain = |attributes: Value| stored(attributes, json!([]), json!([]));
    assert_eq!(
        result,
        vec![output(json!({
            "messages": [
                plain(json!([["content", true]])),
                plain(json!([["content", true]])),
                plain(json!([["remove", 10, "now"]])),
                plain(json!([["clear", 10, "now"]])),
                plain(json!([["content", true], ["remove", 30, "now"]])),
                plain(json!([["remove", 10, "now"]])),
                plain(json!([["content", true], ["remove", 10, "now"]])),
                plain(json!([["content", false]])),
                stored(json!([["remove", 30, "now"]]), json!(["file"]), json!([])),
                plain(json!([["remove", 10, LATER]])),
                stored(json!([]), json!(["expired file"]), json!([])),
                stored(json!([["mention", false, true], ["content", true]]), json!([]), json!(["mention"])),
            ],
            "operations": [
                [
                    ["secretRead", "layer144", [111]],
                    ["secretRead", "layer144", [333]],
                    ["secretRead", "layer144", [444]],
                    ["secretRead", "layer144", [555]],
                    ["secretRead", "layer144", [555]]
                ],
                [["secretRead", "layer8", [666]]],
                [],
                [["consume", [5]]]
            ],
            "trace": [true, true, true, true, true, true, true, true, true, true, true, true, true]
        }))]
    );
}

#[test]
fn a_server_content_read_expires_view_once_media_by_the_read_date() {
    let media = |id: i32, attributes: Value, media: Value| {
        message(
            ANN,
            0,
            id,
            json!({"attributes": attributes, "media": media}),
        )
    };
    let messages = json!([
        media(
            1,
            json!([["content", false], ["mention", false, false], ["reactions"]]),
            json!(["poll"])
        ),
        media(2, json!([["remove", FOREVER, null]]), json!(["image"])),
        media(3, json!([["remove", 10, null]]), json!(["voice", 5])),
        media(4, json!([["remove", 10, null]]), json!(["round", 5])),
        media(5, json!([["remove", 10, null]]), json!(["music", 5])),
        media(6, json!([["remove", 10, null]]), json!(["image"])),
        media(7, json!([["clear", 10, null]]), json!(["image"])),
        media(8, json!([["clear", FOREVER, null]]), json!(["voice", 5])),
        media(9, json!([["clear", 10, null]]), json!(["round", 5])),
        media(10, json!([["clear", 10, null]]), json!(["video", 30])),
        media(11, json!([["remove", 3600, null]]), json!(["image"])),
        message(
            SEALED,
            2,
            1,
            json!({"attributes": [
            ["content", false], ["remove", 10, null], ["clear", 10, null], ["reactions"]
        ], "media": ["image"]})
        ),
        media(12, json!([["remove", 10, null]]), json!(["image"])),
    ]);
    let remote = |peer: i64, ns: i32, id: i32, date: Value| json!({"do": "remote", "message": [peer, ns, id], "date": date});
    let mut actions = vec![json!({"do": "consume", "message": [ANN, 0, 1]})];
    for id in 1..=11 {
        let date = if id == 6 { LATER } else { 100 };
        actions.push(remote(ANN, 0, id, json!(date)));
    }
    actions.push(remote(SEALED, 2, 1, json!(100)));
    actions.push(remote(ANN, 0, 12, Value::Null));
    actions.push(remote(ANN, 0, 99, json!(100)));
    let result = run(vec![case(
        json!({"messages": messages, "actions": actions}),
    )]);
    let expired = |timer: &str, timeout: i64, kind: &str| {
        stored(
            json!([[timer, timeout, 100]]),
            json!([format!("expired {kind}")]),
            json!([]),
        )
    };
    assert_eq!(
        result,
        vec![output(json!({
            "trace": [
                true,
                stored(
                    json!([["content", true], ["mention", true, false], ["reactions", false]]),
                    json!([["poll", false]]),
                    json!([])
                ),
                expired("remove", FOREVER, "image"),
                expired("remove", 10, "voiceMessage"),
                expired("remove", 10, "videoMessage"),
                expired("remove", 10, "file"),
                stored(json!([["remove", 10, LATER]]), json!(["image"]), json!([])),
                expired("clear", 10, "image"),
                expired("clear", FOREVER, "voiceMessage"),
                expired("clear", 10, "videoMessage"),
                expired("clear", 10, "file"),
                stored(json!([["remove", 3600, null]]), json!(["image"]), json!([])),
                stored(
                    json!([["content", true], ["remove", 10, 100], ["clear", 10, 100], ["reactions", true]]),
                    json!(["image"]),
                    json!([])
                ),
                stored(json!([["remove", 10, "now"]]), json!(["image"]), json!([])),
                null
            ]
        }))]
    );
}

fn forum_case(state_in: i32, count: i32, index: i32) -> Value {
    let in_thread = |id: i32, thread: i64| message(FORUM, 0, id, json!({"thread": thread}));
    let thread = |id: i64, unread: i32, read: i32, known: i32| json!({"peer": FORUM, "id": id, "unread": unread, "read": read, "known": known});
    case(json!({
        "messages": [
            in_thread(8, 400), in_thread(9, 500), in_thread(10, 100), in_thread(11, 200),
            in_thread(12, 100), in_thread(15, 200), message(FORUM, 0, 17, json!({})),
            in_thread(22, 400), in_thread(25, 200), in_thread(30, 300)
        ],
        "threads": [
            thread(100, 2, 0, 0), thread(200, 3, 10, 25), thread(300, 1, 17, 30),
            thread(400, 1, 8, 22), thread(500, 0, 0, 9)
        ],
        "states": [{"peer": FORUM, "in": state_in, "known": 30, "count": count}],
        "actions": [{"do": "maxIndex", "message": [FORUM, 0, index], "ts": index * 100}],
        "reportStates": [FORUM],
        "reportThreads": [[FORUM, 100], [FORUM, 200], [FORUM, 300], [FORUM, 400], [FORUM, 500]]
    }))
}

#[test]
fn reading_a_forum_to_an_index_reads_each_topic_only_that_far() {
    let result = run(vec![forum_case(1, 2, 17), forum_case(19, 0, 12)]);
    assert_eq!(
        result,
        vec![
            output(json!({
                "states": [[[0, 17, 0, false]]],
                "threads": [
                    [0, false, 12, 12], [1, false, 15, 25], [1, false, 17, 30],
                    [1, false, 8, 22], [0, false, 0, 9]
                ],
                "trace": [true]
            })),
            output(json!({
                "states": [[[0, 19, 0, false]]],
                "threads": [
                    [0, false, 12, 12], [3, false, 10, 25], [1, false, 17, 30],
                    [1, false, 8, 22], [0, false, 0, 9]
                ],
                "trace": [true]
            }))
        ]
    );
}

#[test]
fn reads_without_a_server_state_or_from_secret_message_ids_do_nothing() {
    let result = run(vec![case(json!({
        "messages": [
            message(LEFT, 0, 5, json!({})), message(ANN, 0, 6, json!({})),
            message(SEALED, 2, 7, json!({}))
        ],
        "states": [
            {"peer": LEFT, "in": 0, "known": 5, "count": 1},
            {"peer": ANN, "in": 0, "known": 9, "count": 1}
        ],
        "actions": [
            {"do": "maxIndex", "message": [LEFT, 0, 5], "ts": 500},
            {"do": "maxMessage", "message": [LEFT, 0, 5]},
            {"do": "maxMessage", "message": [SEALED, 2, 7]},
            {"do": "maxMessage", "message": [ANN, 0, 9]}
        ],
        "reportStates": [LEFT, ANN]
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "states": [[[0, 0, 1, false]], [[0, 9, 0, false]]],
            "trace": [true, false, false, true]
        }))]
    );
}

#[test]
fn reading_a_secret_chat_starts_only_message_auto_delete_countdowns() {
    let ids = [1, 2, 3, 4].map(|id| json!([SEALED, 2, id]));
    let result = run(vec![case(json!({
        "messages": [
            message(SEALED, 2, 1, json!({"attributes": [["remove", 30, null]]})),
            message(SEALED, 2, 2, json!({"attributes": [["remove", 30, null]], "media": ["image"]})),
            message(SEALED, 2, 3, json!({"attributes": [["remove", 30, LATER]]})),
            message(SEALED, 2, 4, json!({}))
        ],
        "states": [{"peer": SEALED, "secret": true, "count": 4}],
        "actions": [{"do": "maxIndex", "message": [SEALED, 2, 4], "ts": 400}],
        "reportMessages": ids,
        "reportStates": [SEALED]
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "messages": [
                stored(json!([["remove", 30, "now"]]), json!([]), json!([])),
                stored(json!([["remove", 30, null]]), json!(["image"]), json!([])),
                stored(json!([["remove", 30, LATER]]), json!([]), json!([])),
                stored(json!([]), json!([]), json!([])),
            ],
            "states": [[[2, 4, 0, false]]],
            "trace": [true]
        }))]
    );
}

fn toggle(peer: i64, value: Value) -> Value {
    json!({"do": "toggle", "peers": [peer], "value": value})
}

fn toggled(actions: Vec<Value>) -> Value {
    case(json!({
        "messages": [
            message(ANN, 0, 5, json!({})), message(ANN, 0, 8, json!({})),
            message(TABS, 0, 7, json!({"thread": 100})), message(LINEAR, 0, 6, json!({"thread": 100}))
        ],
        "threads": [
            {"peer": TABS, "id": 100, "unread": 1, "read": 0, "known": 0},
            {"peer": LINEAR, "id": 100, "unread": 1, "read": 0, "known": 0}
        ],
        "states": [
            {"peer": ANN, "in": 5, "known": 30, "count": 2},
            {"peer": BOB, "in": 0, "known": 0, "count": 0, "marked": true},
            {"peer": TABS, "in": 0, "known": 7, "count": 1},
            {"peer": LINEAR, "in": 0, "known": 6, "count": 1},
            {"peer": SEALED, "secret": true, "count": 0}
        ],
        "asMessages": [LINEAR],
        "actions": actions,
        "reportStates": [ANN, BOB, TABS, LINEAR, SEALED],
        "reportThreads": [[TABS, 100], [LINEAR, 100]]
    }))
}

#[test]
fn toggling_the_unread_mark_reads_to_the_server_top_or_marks_the_chat() {
    let result = run(vec![
        toggled(vec![
            toggle(ANN, Value::Null),
            toggle(BOB, Value::Null),
            toggle(TABS, Value::Null),
            toggle(LINEAR, json!(false)),
            toggle(99, Value::Null),
        ]),
        toggled(vec![
            toggle(ANN, json!(true)),
            toggle(ANN, json!(false)),
            toggle(ANN, json!(false)),
            toggle(ANN, Value::Null),
            toggle(ANN, json!(true)),
            toggle(SEALED, Value::Null),
            toggle(TABS, json!(false)),
            toggle(TABS, json!(true)),
        ]),
    ]);
    assert_eq!(
        result[0]["states"],
        json!([
            [[0, 30, 0, false]],
            [[0, 0, 0, false]],
            [[0, 7, 0, false]],
            [[0, 6, 0, false]],
            [[2, 0, 0, false]]
        ])
    );
    assert_eq!(
        result[0]["threads"],
        json!([[1, false, 0, 0], [1, false, 0, 0]])
    );
    assert_eq!(result[0]["pending"], json!([]));
    assert_eq!(
        result[1]["states"],
        json!([
            [[0, 30, 0, true]],
            [[0, 0, 0, true]],
            [[0, 7, 0, true]],
            [[0, 0, 1, false]],
            [[2, 0, 0, true]]
        ])
    );
}

fn topic_case(actions: Vec<Value>, replies: Value) -> Value {
    case(json!({
        "messages": [
            message(FORUM, 0, 10, json!({"thread": 100})), message(FORUM, 0, 11, json!({"thread": 200})),
            message(FORUM, 0, 12, json!({"thread": 300})), message(MONO, 0, 9, json!({"thread": BOB})),
            message(ANN, 0, 5, json!({}))
        ],
        "threads": [
            {"peer": FORUM, "id": 100, "unread": 2, "read": 0, "known": 0},
            {"peer": FORUM, "id": 200, "unread": 0, "read": 0, "known": 0, "marked": true},
            {"peer": FORUM, "id": 300, "unread": 1, "read": 0, "known": 0},
            {"peer": MONO, "id": BOB, "unread": 2, "read": 0, "known": 0}
        ],
        "actions": actions,
        "replies": replies,
        "reportThreads": [[FORUM, 100], [FORUM, 200], [FORUM, 300], [MONO, BOB]]
    }))
}

fn toggle_thread(peer: i64, thread: i64, value: Value) -> Value {
    json!({"do": "toggleThread", "peer": peer, "thread": thread, "value": value})
}

#[test]
fn toggling_a_forum_reads_every_unread_topic_and_keeps_topic_marks() {
    let result = run(vec![
        topic_case(vec![toggle(FORUM, json!(true))], json!({})),
        topic_case(
            vec![
                toggle_thread(FORUM, 100, json!(true)),
                toggle_thread(FORUM, 100, Value::Null),
                toggle_thread(ANN, 100, json!(true)),
                toggle_thread(99, 100, json!(true)),
                toggle_thread(FORUM, 999, json!(true)),
                json!({"do": "markThread", "peer": FORUM, "thread": 200}),
                json!({"do": "markThread", "peer": FORUM, "thread": 300}),
                json!({"do": "markThread", "peer": ANN, "thread": 300}),
                json!({"do": "markThread", "peer": 99, "thread": 300}),
                json!({"do": "markThread", "peer": FORUM, "thread": 999}),
            ],
            json!({}),
        ),
    ]);
    assert_eq!(
        result[0],
        output(json!({
            "threads": [[0, false, 10, 10], [0, true, 0, 0], [0, false, 12, 12], [2, false, 0, 0]],
            "pending": [[FORUM, 300, 12], [FORUM, 100, 10]],
            "trace": [true]
        }))
    );
    assert_eq!(
        result[1],
        output(json!({
            "threads": [[0, false, 10, 10], [0, true, 0, 0], [0, false, 12, 12], [2, false, 0, 0]],
            "pending": [[FORUM, 100, 10], [FORUM, 300, 12]],
            "trace": [true, true, true, true, true, true, true, true, true, true]
        }))
    );
}

#[test]
fn marking_a_monoforum_thread_unread_omits_the_parent_channel() {
    let result = run(vec![topic_case(
        vec![
            toggle_thread(MONO, BOB, json!(true)),
            toggle_thread(MONO, BOB, json!(false)),
            toggle_thread(MONO, BOB, Value::Null),
            json!({"do": "settle"}),
        ],
        json!({MARK_UNREAD: [words(&[0x997275b5]), words(&[0x997275b5])]}),
    )]);
    let mark = request(
        0x8c5006f8,
        &[words(&[1]), words(&[0xfcaafeb7]), peer_user(20)],
    );
    assert_eq!(result[0]["threads"][3], json!([0, true, 9, 9]));
    assert_eq!(result[0]["pending"], json!([[MONO, BOB, 9]]));
    assert_eq!(result[0]["requests"], json!({MARK_UNREAD: [mark, mark]}));
}

#[test]
fn clearing_unseen_mentions_and_reactions_queues_server_reads_outside_secret_chats() {
    let clear = |name: &str, peer: i64| json!({"do": name, "peer": peer});
    let result = run(vec![case(json!({
        "messages": [
            message(ANN, 0, 5, json!({"attributes": [["mention", false, false]]})),
            message(ANN, 0, 6, json!({"attributes": [["reactions"]]})),
            message(SEALED, 2, 7, json!({"attributes": [["mention", false, false]]}))
        ],
        "counters": [
            {"peer": ANN, "kind": "mention", "count": 1},
            {"peer": ANN, "kind": "reaction", "count": 1},
            {"peer": SEALED, "kind": "mention", "count": 1}
        ],
        "actions": [
            clear("clearMentions", ANN), clear("clearReactions", ANN),
            clear("clearMentions", SEALED), clear("clearReactions", SEALED),
            json!({"do": "settle"})
        ],
        "reportOperations": [ANN, SEALED]
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "operations": [[["mentions", 6, null], ["reactions", 6, null], ["pollVotes", 6, null]], []],
            "trace": [true, true, true, true]
        }))]
    );
}

#[test]
fn reading_a_folder_reads_every_unread_chat_in_it() {
    let result = run(vec![case(json!({
        "messages": [
            message(ANN, 0, 5, json!({})), message(BOB, 0, 3, json!({})),
            message(TEAM, 0, 7, json!({})), message(FORUM, 0, 9, json!({}))
        ],
        "states": [
            {"peer": ANN, "in": 0, "known": 5, "count": 1},
            {"peer": BOB, "in": 3, "known": 3, "count": 0, "marked": true},
            {"peer": TEAM, "in": 0, "known": 7, "count": 1},
            {"peer": FORUM, "in": 9, "known": 9, "count": 0}
        ],
        "include": [ANN, BOB, TEAM, FORUM],
        "actions": [{"do": "markAll"}],
        "reportStates": [ANN, BOB, TEAM, FORUM]
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "states": [
                [[0, 5, 0, false]], [[0, 3, 0, false]], [[0, 7, 0, false]], [[0, 9, 0, false]]
            ],
            "trace": [true]
        }))]
    );
}

#[test]
fn reading_all_server_marked_dialogs_sends_a_read_for_each_known_peer() {
    let dialog =
        |constructor: u32, id: i64| request(0xe56dbf05, &[request(constructor, &[long(id)])]);
    let marks = [
        words(&[VECTOR, 5]),
        dialog(0x59511722, 10),
        dialog(0x36c6019a, 30),
        dialog(0xa2a5371e, 40),
        request(0x2f65c8e4, &[long(5)]),
        dialog(0x59511722, 99),
    ]
    .concat();
    let affected = words(&[0x84d19185, 3, 1]);
    let action = json!({"do": "markAllRemote"});
    let result = run(vec![
        case(json!({
            "actions": [action],
            "replies": {
                MARKS: [marks],
                READ: [affected, "PEER_ID_INVALID"],
                CHANNEL_READ: ["CHANNEL_PRIVATE"]
            }
        })),
        case(json!({
            "actions": [action],
            "replies": {MARKS: ["FLOOD_WAIT_2"], READ: [], CHANNEL_READ: []}
        })),
    ]);
    let max = |value: i32| value.to_le_bytes().to_vec();
    assert_eq!(
        result,
        vec![
            output(json!({
                "requests": {
                    MARKS: [words(&[0x21202222, 0])],
                    READ: [
                        request(0x0e306d3a, &[peer_user(10), max(2147483646)]),
                        request(0x0e306d3a, &[request(0x35a95cb9, &[long(30)]), max(2147483646)])
                    ],
                    CHANNEL_READ: [request(
                        0xcc104937,
                        &[request(0xf35aec28, &[long(40), long(240)]), max(2147483646)]
                    )]
                },
                "trace": [true]
            })),
            output(json!({
                "requests": {MARKS: [words(&[0x21202222, 0])], READ: [], CHANNEL_READ: []},
                "trace": [true]
            }))
        ]
    );
}

#[test]
fn content_and_read_marks_keep_forward_headers_and_reach_basic_layer_chats() {
    let forwarded = |peer: i64, ns: i32, id: i32, mut extra: Value| {
        extra["forward"] = json!(BOB);
        message(peer, ns, id, extra)
    };
    let timer = json!([["content", false], ["remove", 3600, null]]);
    let result = run(vec![case(json!({
        "messages": [
            message(BASIC, 2, 5, json!({"random": 901, "attributes": [["content", false]]})),
            message(BASIC, 2, 6, json!({"random": 902, "attributes": [["clear", 10, null]]})),
            forwarded(ANN, 0, 6, json!({"attributes": [["content", false]]})),
            forwarded(ANN, 0, 7, json!({"attributes": [["clear", 10, null]], "media": ["image"]})),
            forwarded(SEALED, 2, 8, json!({"attributes": timer})),
            forwarded(SEALED, 1, 9, json!({"outgoing": true, "attributes": timer})),
            message(SEALED, 1, 10, json!({"outgoing": true, "attributes": [["content", false]]})),
            message(SEALED, 1, 11, json!({"attributes": timer}))
        ],
        "states": [{"peer": SEALED, "secret": true, "local": true, "count": 1}],
        "actions": [
            {"do": "consume", "message": [BASIC, 2, 5]},
            {"do": "consume", "message": [BASIC, 2, 6]},
            {"do": "consume", "message": [ANN, 0, 6]},
            {"do": "remote", "message": [ANN, 0, 7], "date": 100},
            {"do": "outgoingRead", "peer": SEALED, "ts": 10000, "date": LATER},
            {"do": "maxIndex", "message": [SEALED, 2, 8], "ts": 800}
        ],
        "reportMessages": [
            [BASIC, 2, 5], [BASIC, 2, 6], [ANN, 0, 6], [SEALED, 2, 8],
            [SEALED, 1, 9], [SEALED, 1, 10], [SEALED, 1, 11]
        ],
        "reportOperations": [BASIC, ANN]
    }))]);
    let plain = |attributes: Value| stored(attributes, json!([]), json!([]));
    let kept = |attributes: Value| json!([attributes, [], [], BOB]);
    assert_eq!(
        result,
        vec![output(json!({
            "messages": [
                plain(json!([["content", true]])),
                plain(json!([["clear", 10, "now"]])),
                kept(json!([["content", true]])),
                kept(json!([["content", false], ["remove", 3600, "now"]])),
                kept(json!([["content", false], ["remove", 3600, LATER]])),
                plain(json!([["content", false]])),
                plain(timer)
            ],
            "operations": [
                [["secretRead", "layer8", [901]], ["secretRead", "layer8", [902]]],
                [["consume", [6]]]
            ],
            "trace": [
                true, true, true,
                json!([[["clear", 10, 100]], ["expired image"], [], BOB]),
                true, true
            ]
        }))]
    );
}

#[test]
fn topic_marks_ignore_a_topic_without_a_server_message() {
    let result = run(vec![case(json!({
        "messages": [message(FORUM, 1, 5, json!({"thread": 77, "outgoing": true}))],
        "threads": [{"peer": FORUM, "id": 77, "unread": 2, "read": 0, "known": 0}],
        "actions": [
            {"do": "toggleThread", "peer": FORUM, "thread": 77, "value": true},
            {"do": "markThread", "peer": FORUM, "thread": 77},
            {"do": "toggle", "peers": [FORUM]}
        ],
        "reportThreads": [[FORUM, 77]]
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "threads": [[2, false, 0, 0]],
            "trace": [true, true, true]
        }))]
    );
}

#[test]
fn reading_all_server_marked_dialogs_with_none_marked_sends_nothing_more() {
    let result = run(vec![case(json!({
        "actions": [{"do": "markAllRemote"}],
        "replies": {MARKS: [words(&[VECTOR, 0])], READ: [], CHANNEL_READ: []}
    }))]);
    assert_eq!(
        result,
        vec![output(json!({
            "requests": {MARKS: [words(&[0x21202222, 0])], READ: [], CHANNEL_READ: []},
            "trace": [true]
        }))]
    );
}
