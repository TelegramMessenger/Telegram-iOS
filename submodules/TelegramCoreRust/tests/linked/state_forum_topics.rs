use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CREATE: &str = "messages.createForumTopic";
const BY_ID: &str = "messages.getForumTopicsByID";
const TOPICS: &str = "messages.getForumTopics";
const SAVED: &str = "messages.getSavedDialogs";
const HISTORY: &str = "messages.getHistory";
const EDIT: &str = "messages.editForumTopic";
const VECTOR: u32 = 0x1cb5c415;
const CHANNEL: i64 = 2 << 32;
const FORUM: i64 = CHANNEL + 42;
const PLAIN: i64 = CHANNEL + 43;
const MONO: i64 = CHANNEL + 44;
const HIDDEN_MONO: i64 = CHANNEL + 45;
const SELF: i64 = 1000;
const BOT: i64 = 21;
const HUMAN: i64 = 22;
const STRANGER: i64 = 23;
const WIDE: i64 = 9_007_199_254_740_993;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn input_channel(id: i64, hash: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(hash)])
}
fn input_forum() -> Bytes {
    input_channel(42, 2042)
}
fn updates(records: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}
fn topic_message(id: u32, date: u32, title: &str) -> Bytes {
    join(&[
        words(&[0x7a800e0a, 0, id, 0xa2a5371e]),
        long(42),
        words(&[date, 0x0d999256, 0]),
        text(title),
        words(&[0x6fb9f0]),
    ])
}
fn update_new(constructor: u32, message: Bytes) -> Bytes {
    join(&[words(&[constructor]), message, words(&[900, 1])])
}
fn forum_topic(id: u32, date: u32, title: &str) -> Bytes {
    join(&[
        words(&[0xfcdad815, 0, id, date, 0xa2a5371e]),
        long(42),
        text(title),
        words(&[7, 91, 61, 62, 7, 3, 4, 5, 0x59511722]),
        long(11),
        words(&[0x99622c0c, 0]),
    ])
}
fn forum_page(topics: &[Bytes], messages: &[Bytes]) -> Bytes {
    join(&[
        words(&[0xa9ce6e95, 0, topics.len() as u32]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[]),
        words(&[77]),
    ])
}
fn saved_message(peer: Bytes, id: u32, saved: i64, date: u32) -> Bytes {
    join(&[
        words(&[0xf901a47e, 1 << 28, 0, id]),
        peer,
        words(&[0x59511722]),
        long(saved),
        words(&[date]),
        text("kept"),
    ])
}
fn self_message(id: u32, saved: i64, date: u32) -> Bytes {
    saved_message(join(&[words(&[0x59511722]), long(SELF)]), id, saved, date)
}
fn saved_dialog(flags: u32, user: i64, top: u32) -> Bytes {
    join(&[
        words(&[0xbd87cb6c, flags, 0x59511722]),
        long(user),
        words(&[top]),
    ])
}
fn mono_dialog(flags: u32, user: i64, top: u32) -> Bytes {
    join(&[
        words(&[0x64407ea7, flags, 0x59511722]),
        long(user),
        words(&[top, 65, 66, 7, 3]),
    ])
}
fn empty_user(id: i64) -> Bytes {
    join(&[words(&[0xd3bc4b7a]), long(id)])
}
fn saved_body(dialogs: &[Bytes], messages: &[Bytes], users: &[Bytes]) -> Bytes {
    join(&[
        vector(dialogs),
        vector(messages),
        vector(&[]),
        vector(users),
    ])
}
fn peer(id: i64, kind: &str, hash: Option<i64>) -> Value {
    json!({"id": id, "kind": kind, "hash": hash})
}
fn peers() -> Value {
    json!([
        peer(FORUM, "forum", Some(2042)),
        peer(PLAIN, "channel", Some(2043)),
        peer(MONO, "monoforum", Some(2044)),
        peer(HIDDEN_MONO, "monoforum", None),
        peer(BOT, "bot", Some(1021)),
        peer(HUMAN, "user", Some(1022)),
        peer(STRANGER, "user", None),
        peer(SELF, "user", Some(2000)),
    ])
}
fn run(cases: &[(Value, Value)]) -> Vec<Value> {
    super::require_linked_backend();
    let inputs: Vec<_> = cases
        .iter()
        .map(|(replies, actions)| {
            let methods: Vec<_> = replies.as_object().unwrap().keys().collect();
            json!({"peers": peers(), "replies": replies, "methods": methods, "actions": actions})
        })
        .collect();
    crate::common::batch("linked-state_forum_topics", &inputs)
}
fn data(title: &str, icon: Option<&str>, color: u32, author: i64, created: u32) -> Value {
    json!([title, icon, color, author, created, false, 7, false, 61, 62, 91, false, false, false])
}
fn saved_data(author: i64, known: u32) -> Value {
    json!(["", null, 0, author, 0, true, 0, false, 0, 0, known, false, false, false])
}

#[test]
fn created_topics_are_resolved_and_their_history_is_marked_complete() {
    let service =
        |constructor, id| updates(&[update_new(constructor, topic_message(id, 120, "New"))]);
    let answers = run(&[(
        json!({
            (CREATE): ["TOPIC_REJECTED", updates(&[words(&[0x3354678f])]), service(0x62ba04d9, 55), service(0x1f2b0afd, 56)],
            (BY_ID): [forum_page(&[forum_topic(55, 120, "New")], &[topic_message(55, 120, "New")]), "CHANNEL_INVALID"]
        }),
        json!([
            {"op": "create", "peer": CHANNEL + 99, "title": "New", "color": 7},
            {"op": "create", "peer": STRANGER, "title": "New", "color": 7},
            {"op": "create", "peer": FORUM, "title": "New", "color": 7},
            {"op": "create", "peer": FORUM, "title": "New", "color": 7},
            {"op": "holes", "peer": FORUM, "thread": 55},
            {"op": "create", "peer": FORUM, "title": "New", "color": 7, "icon": WIDE.to_string()},
            {"op": "holes", "peer": FORUM, "thread": 55},
            {"op": "thread", "peer": FORUM, "thread": 55},
            {"op": "create", "peer": FORUM, "title": "Untitled", "color": 8, "titleMissing": true},
            {"op": "holes", "peer": FORUM, "thread": 56},
            {"op": "thread", "peer": FORUM, "thread": 56}
        ]),
    )]);
    let answer = &answers[0];
    assert_eq!(
        answer["trace"],
        json!([
            ["failed"],
            ["failed"],
            ["failed"],
            ["failed"],
            [[1, 2147483646]],
            [55, "completed"],
            [[1, 54]],
            data("New", None, 7, 11, 120),
            [56, "completed"],
            [],
            null
        ])
    );
    let request = |flags, title: &str, color, icon: Option<i64>| {
        join(&[
            words(&[0x2f98c3d5, flags]),
            input_forum(),
            text(title),
            words(&[color]),
            icon.map_or_else(Vec::new, long),
        ])
    };
    let sent: Vec<Bytes> = answer["payloads"][CREATE]
        .as_array()
        .unwrap()
        .iter()
        .map(|payload| {
            let bytes: Bytes = serde_json::from_value(payload.clone()).unwrap();
            bytes[..bytes.len() - 8].to_vec()
        })
        .collect();
    assert_eq!(
        sent,
        vec![
            request(1, "New", 7, None),
            request(1, "New", 7, None),
            request(9, "New", 7, Some(WIDE)),
            request(17, "Untitled", 8, None),
        ]
    );
    let by_id = |thread| {
        join(&[
            words(&[0xaf0a4a08]),
            input_forum(),
            vector(&[words(&[thread])]),
        ])
    };
    assert_eq!(answer["payloads"][BY_ID], json!([by_id(55), by_id(56)]));
}

#[test]
fn fetching_a_topic_reports_progress_only_when_it_is_not_stored() {
    let answers = run(&[(
        json!({(BY_ID): [forum_page(&[forum_topic(12, 130, "Fetched")], &[topic_message(12, 130, "Fetched")]), "CHANNEL_INVALID"]}),
        json!([
            {"op": "seedThread", "peer": FORUM, "thread": 9, "title": "Stored", "icon": "3", "read": 1},
            {"op": "fetch", "peer": FORUM, "thread": 9},
            {"op": "fetch", "peer": FORUM, "thread": 12},
            {"op": "fetch", "peer": FORUM, "thread": 12},
            {"op": "fetch", "peer": FORUM, "thread": 13}
        ]),
    )]);
    assert_eq!(
        answers[0]["trace"],
        json!([
            null,
            [["result", "Stored", "3", 7], "completed"],
            ["progress", ["result", "Fetched", null, 7], "completed"],
            [["result", "Fetched", null, 7], "completed"],
            ["progress", ["result"], "completed"]
        ])
    );
    let by_id = |thread| {
        join(&[
            words(&[0xaf0a4a08]),
            input_forum(),
            vector(&[words(&[thread])]),
        ])
    };
    assert_eq!(answers[0]["payloads"][BY_ID], json!([by_id(12), by_id(13)]));
}

#[test]
fn topic_edit_failures_and_lists_of_peers_without_topics() {
    let answers = run(&[(
        json!({(TOPICS): [forum_page(&[forum_topic(9, 110, "Bot topic")], &[]), forum_page(&[], &[])], (SAVED): [], (EDIT): ["CHAT_ADMIN_REQUIRED"]}),
        json!([
            {"op": "close", "peer": FORUM, "thread": 9},
            {"op": "edit", "peer": CHANNEL + 99, "thread": 9},
            {"op": "close", "peer": STRANGER, "thread": 9},
            {"op": "hide", "peer": STRANGER, "thread": 1},
            {"op": "pin", "peer": STRANGER, "thread": 9},
            {"op": "page", "peer": CHANNEL + 99, "name": "a"},
            {"op": "page", "peer": HIDDEN_MONO, "name": "a"},
            {"op": "page", "peer": PLAIN, "name": "a"},
            {"op": "page", "peer": HUMAN, "name": "a"},
            {"op": "page", "peer": BOT, "name": "bot"},
            {"op": "page", "peer": FORUM, "name": "empty"},
            {"op": "observe", "peer": FORUM, "thread": 5}
        ]),
    )]);
    assert_eq!(
        answers[0]["trace"],
        json!([
            false, false, false, false, false, "generic", "generic", "generic", "generic",
            {
                "peer": BOT, "items": [[9, 91, 4, data("Bot topic", None, 7, 11, 110), [110, 9, 91], null]],
                "messages": [], "pins": [], "boundary": [110, 9, 91]
            },
            {"peer": FORUM, "items": [], "messages": [], "pins": [], "boundary": [0, 0, 1]},
            [[true, false, false, false], 0, true, false, [[5, "Row", 9, true]]]
        ])
    );
    assert_eq!(
        answers[0]["payloads"],
        json!({
            (TOPICS): [join(&[
                words(&[0xc68c219a, 0, 0xdde8a54c]),
                long(BOT),
                long(1021),
                words(&[0, 0, 0, 10]),
            ]), join(&[words(&[0xc68c219a, 0]), input_forum(), words(&[0, 0, 0, 10])])],
            (SAVED): [],
            (EDIT): [join(&[words(&[0xcecc1134, 4]), input_forum(), words(&[9, 0x997275b5])])]
        })
    );
}

#[test]
fn saved_dialog_pages_order_by_their_newest_message_and_stop_at_an_unchanged_boundary() {
    let dialogs = [
        saved_dialog(4, 17, 91),
        mono_dialog(8, 18, 92),
        saved_dialog(0, 16, 40),
    ];
    let messages = [self_message(91, 17, 500), self_message(92, 18, 300)];
    let users = [empty_user(17), empty_user(18)];
    let body = saved_body(&dialogs, &messages, &users);
    let full = join(&[words(&[0xf83ae221]), body.clone()]);
    let slice = join(&[words(&[0x44ba9dd9, 40]), body]);
    let empty = |header: &[u32]| join(&[words(header), saved_body(&[], &[], &[])]);
    let answers = run(&[(
        json!({(SAVED): [full.clone(), slice.clone(), full, slice, empty(&[0xf83ae221]), empty(&[0x44ba9dd9, 0])]}),
        json!([
            {"op": "page", "peer": SELF, "name": "full"},
            {"op": "page", "peer": SELF, "name": "slice"},
            {"op": "page", "peer": SELF, "name": "same", "offset": [1, 16, 40]},
            {"op": "page", "peer": SELF, "name": "same", "offset": [1, 16, 40]},
            {"op": "page", "peer": SELF, "name": "empty"},
            {"op": "page", "peer": SELF, "name": "empty"},
            {"op": "write", "name": "full"},
            {"op": "state", "peer": SELF, "threads": [17, 18, 16]}
        ]),
    )]);
    let items = json!([
        [17, 91, 0, saved_data(17, 91), [500, 17, 91], 17],
        [
            18,
            92,
            3,
            ["", null, 0, SELF, 0, true, 7, true, 65, 66, 92, false, false, false],
            [300, 18, 92],
            18
        ],
        [16, 40, 0, saved_data(16, 40), [1, 16, 40], null]
    ]);
    let rows = json!([[SELF, 91, 17, 500], [SELF, 92, 18, 300]]);
    let page = |pins: Value, boundary: Value| json!({"peer": SELF, "items": items, "messages": rows, "pins": pins, "boundary": boundary});
    let blank =
        json!({"peer": SELF, "items": [], "messages": [], "pins": [], "boundary": [0, 0, 1]});
    assert_eq!(
        answers[0]["trace"],
        json!([
            page(json!([17]), json!([1, 16, 40])),
            page(json!([17]), json!([1, 16, 40])),
            page(json!(null), json!([0, 0, 1])),
            page(json!(null), json!([0, 0, 1])),
            blank,
            blank,
            null,
            {
                "pins": [17], "boundary": [1, 16, 40],
                "threads": [saved_data(17, 91), ["", null, 0, SELF, 0, true, 7, true, 65, 66, 92, false, false, false], null]
            }
        ])
    );
    let request = |date, id| join(&[words(&[0x1e91fc99, 0, date, id, 0x7f3b18ea, 10]), long(0)]);
    assert_eq!(
        answers[0]["payloads"][SAVED],
        json!([
            request(0, 0),
            request(0, 0),
            request(1, 40),
            request(1, 40),
            request(0, 0),
            request(0, 0)
        ])
    );
}

#[test]
fn writing_a_forum_page_keeps_local_reads_and_marks_the_topic_start() {
    let page = forum_page(
        &[forum_topic(9, 110, "Older")],
        &[topic_message(9, 110, "Older")],
    );
    let answers = run(&[(
        json!({(TOPICS): [page]}),
        json!([
            {"op": "seedThread", "peer": FORUM, "thread": 9, "title": "Local", "read": 80},
            {"op": "page", "peer": FORUM, "name": "forum"},
            {"op": "holes", "peer": FORUM, "thread": 9},
            {"op": "write", "name": "forum"},
            {"op": "holes", "peer": FORUM, "thread": 9},
            {"op": "state", "peer": FORUM, "threads": [9]}
        ]),
    )]);
    let trace = &answers[0]["trace"];
    assert_eq!(trace[2], json!([[1, 2147483646]]));
    assert_eq!(trace[4], json!([[9, 2147483646]]));
    assert_eq!(
        trace[5],
        json!({
            "pins": [], "boundary": [110, 9, 91],
            "threads": [["Older", null, 7, 11, 110, false, 4, false, 80, 62, 91, false, false, false]]
        })
    );
}

#[test]
fn filling_saved_messages_loads_every_hole_and_rebuilds_the_dialog_list() {
    let history = |messages: &[Bytes]| {
        join(&[
            words(&[0x1d73e7ea]),
            vector(messages),
            vector(&[]),
            vector(&[]),
            vector(&[]),
        ])
    };
    let answers = run(&[(
        json!({(HISTORY): [
            history(&[self_message(15, 17, 300), self_message(12, 18, 200), self_message(10, 17, 100)]),
            history(&[]),
            history(&[])
        ]}),
        json!([
            {"op": "seedThread", "peer": SELF, "thread": 18, "title": "Local", "read": 5},
                        {"op": "fill"},
            {"op": "state", "peer": SELF, "threads": [17, 18]},
            {"op": "seedLoose", "peer": SELF, "thread": 5},
            {"op": "fill"}
        ]),
    )]);
    assert_eq!(
        answers[0]["trace"],
        json!([
            null,
            true,
            {
                "pins": [], "boundary": [0, 0, 1],
                "threads": [saved_data(SELF, 0), ["", null, 0, SELF, 0, true, 4, false, 5, 0, 0, false, false, false]]
            },
            null,
            true
        ])
    );
    let request = |from| {
        join(&[
            words(&[0x4423e6c5, 0xdde8a54c]),
            long(SELF),
            long(2000),
            words(&[from, 0, 0, 100, from, 0]),
            long(0),
        ])
    };
    assert_eq!(
        answers[0]["payloads"][HISTORY],
        json!([request(18), request(10), request(5)])
    );
}

#[test]
fn merging_a_saved_page_deletes_removed_dialogs_and_writes_the_pins() {
    let dialogs = [mono_dialog(0, 18, 92), saved_dialog(4, 17, 91)];
    let messages = [self_message(91, 17, 500), self_message(92, 18, 300)];
    let full = join(&[words(&[0xf83ae221]), saved_body(&dialogs, &messages, &[])]);
    let slice = join(&[
        words(&[0x44ba9dd9, 40]),
        saved_body(&dialogs, &messages, &[]),
    ]);
    let answers = run(&[(
        json!({(SAVED): [full, slice]}),
        json!([
            {"op": "seedThread", "peer": SELF, "thread": 30, "title": "Gone", "read": 0},
            {"op": "seedThread", "peer": SELF, "thread": 31, "title": "Kept", "read": 0},
            {"op": "page", "peer": SELF, "name": "full"},
            {"op": "page", "peer": SELF, "name": "slice"},
            {"op": "merge", "name": "slice", "removed": [30]},
            {"op": "state", "peer": SELF, "threads": [17, 18, 30]}
        ]),
    )]);
    let trace = &answers[0]["trace"];
    let mono = json!(["", null, 0, SELF, 0, true, 7, false, 65, 66, 92, false, false, false]);
    let items = json!([
        [18, 92, 3, mono, [300, 18, 92], null],
        [17, 91, 0, saved_data(17, 91), [500, 17, 91], null]
    ]);
    assert_eq!(trace[2]["items"], items);
    assert_eq!(trace[3]["items"], items);
    assert_eq!(trace[2]["boundary"], json!([300, 18, 92]));
    assert_eq!(trace[3]["boundary"], json!([300, 18, 92]));
    assert_eq!(trace[4], json!([[31, 31], [91, 17], [92, 18]]));
    assert_eq!(
        trace[5],
        json!({"pins": [17], "boundary": [300, 18, 92], "threads": [saved_data(17, 91), mono, null]})
    );
}
