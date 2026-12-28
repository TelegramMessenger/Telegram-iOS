use serde_json::{json, Value};

type Bytes = Vec<u8>;
const TOPICS: &str = "messages.getForumTopicsByID";
const SAVED: &str = "messages.getSavedDialogsByID";
const VECTOR: u32 = 0x1cb5c415;
const CHANNEL: i64 = 2 << 32;
const FORUM: i64 = CHANNEL + 42;
const MONO: i64 = CHANNEL + 44;
const HIDDEN: i64 = CHANNEL + 45;
const LATER: i64 = CHANNEL + 46;
const HUMAN: i64 = 22;
const UNHASHED: i64 = 23;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn ints(values: &[u32]) -> Bytes {
    [words(&[VECTOR, values.len() as u32]), words(values)].concat()
}
fn input_channel(id: i64, hash: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(hash)].concat()
}
fn by_id(channel: i64, hash: i64, topics: &[u32]) -> Bytes {
    [
        words(&[0xaf0a4a08]),
        input_channel(channel, hash),
        ints(topics),
    ]
    .concat()
}
fn saved_by_id() -> Bytes {
    [
        words(&[0x6f6f9c96, 2]),
        input_channel(44, 2044),
        vector(&[[words(&[0xdde8a54c]), long(HUMAN), long(1022)].concat()]),
    ]
    .concat()
}
fn topic_message(id: u32, channel: i64, title: &str) -> Bytes {
    [
        words(&[0x7a800e0a, 0, id, 0xa2a5371e]),
        long(channel),
        words(&[500, 0x0d999256, 0]),
        text(title),
        words(&[0x6fb9f0]),
    ]
    .concat()
}
fn topic(id: u32, channel: i64, title: &str) -> Bytes {
    [
        words(&[0xfcdad815, 0, id, 500, 0xa2a5371e]),
        long(channel),
        text(title),
        words(&[7, 91, 61, 62, 7, 3, 4, 5, 0x59511722]),
        long(11),
        words(&[0x99622c0c, 0]),
    ]
    .concat()
}
fn page(topics: &[Bytes], messages: &[Bytes]) -> Bytes {
    [
        words(&[0xa9ce6e95, 0, topics.len() as u32]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[]),
        words(&[77]),
    ]
    .concat()
}
fn mono_answer() -> Bytes {
    let dialog = [
        words(&[0x64407ea7, 1 << 3 | 1 << 4, 0x59511722]),
        long(HUMAN),
        words(&[65, 63, 64, 2, 0]),
    ]
    .concat();
    let message = [
        words(&[0xf901a47e, 1 << 28, 0, 65, 0xa2a5371e]),
        long(44),
        words(&[0x59511722]),
        long(HUMAN),
        words(&[500]),
        text("kept"),
    ]
    .concat();
    [
        words(&[0xf83ae221]),
        vector(&[dialog]),
        vector(&[message]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn peer(id: i64, kind: &str, hash: Option<i64>) -> Value {
    json!({"id": id, "kind": kind, "hash": hash})
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_forum", &[input]).remove(0)
}

#[test]
fn pending_threads_dedupe_upgrade_to_refresh_and_read_older_entries() {
    let out = run(json!({"steps":[
        {"op":"delays","failures":[0, 1, 2, 24, 25, 26, 1000]},
        {"op":"pending"},
        {"op":"legacy","items":[[FORUM, 3], [FORUM, 4]]},
        {"op":"pending"},
        {"op":"add","peer":FORUM,"threads":[5, 3, 5]},
        {"op":"pending"},
        {"op":"add","peer":FORUM,"threads":[4, 6],"refresh":true},
        {"op":"pending"},
        {"op":"add","peer":FORUM,"threads":[4, 6],"refresh":false},
        {"op":"add","peer":MONO,"threads":[3]},
        {"op":"pending"}
    ]}));
    assert_eq!(
        out["trace"],
        json!([
            [0, 200, 400, 4800, 5000, 5000, 5000],
            [],
            [[FORUM, 3, false], [FORUM, 4, false]],
            [[FORUM, 3, false], [FORUM, 4, false], [FORUM, 5, false]],
            [
                [FORUM, 3, false],
                [FORUM, 4, true],
                [FORUM, 5, false],
                [FORUM, 6, true]
            ],
            [
                [FORUM, 3, false],
                [FORUM, 4, true],
                [FORUM, 5, false],
                [FORUM, 6, true],
                [MONO, 3, false]
            ]
        ])
    );
}

#[test]
fn retry_requests_missing_threads_settles_others_and_waits_for_unstored_peers() {
    let out = run(json!({
        "peers": [
            peer(FORUM, "forum", Some(2042)),
            peer(MONO, "monoforum", Some(2044)),
            peer(HIDDEN, "forum", None),
            peer(HUMAN, "user", Some(1022)),
            peer(UNHASHED, "user", None)
        ],
        "replies": {
            TOPICS: [
                page(
                    &[topic(5, 42, "Five"), [words(&[0x023f109b, 7])].concat()],
                    &[topic_message(5, 42, "Five")]
                ),
                page(&[topic(8, 46, "Late")], &[topic_message(8, 46, "Late")])
            ],
            SAVED: [mono_answer()]
        },
        "steps": [
            {"op":"seed","messages":[[FORUM, 3, 3], [FORUM, 7, 7]],"infos":[[FORUM, 3, "Three"], [FORUM, 7, "Seven"]]},
            {"op":"threads","keys":[[FORUM, 3], [FORUM, 7]]},
            {"op":"add","peer":FORUM,"threads":[3, 5]},
            {"op":"add","peer":FORUM,"threads":[7],"refresh":true},
            {"op":"add","peer":HUMAN,"threads":[1]},
            {"op":"add","peer":HIDDEN,"threads":[9]},
            {"op":"add","peer":LATER,"threads":[8]},
            {"op":"add","peer":MONO,"threads":[HUMAN]},
            {"op":"run"},
            {"op":"waitPending","count":2},
            {"op":"pending"},
            {"op":"threads","keys":[[FORUM, 3], [FORUM, 5], [FORUM, 7], [MONO, HUMAN]]},
            {"op":"store","peer":peer(LATER, "forum", Some(2046))},
            {"op":"waitPending","count":1},
            {"op":"pending"},
            {"op":"threads","keys":[[LATER, 8]]}
        ],
        "methods": [TOPICS, SAVED]
    }));
    assert_eq!(
        out["trace"],
        json!([
            [
                ["Three", 1, 0, 0, 0, 0, false, false],
                ["Seven", 1, 0, 0, 0, 0, false, false]
            ],
            true,
            [[HIDDEN, 9, false], [LATER, 8, false]],
            [
                ["Three", 1, 0, 0, 0, 0, false, false],
                ["Five", 500, 91, 7, 61, 62, false, false],
                ["Seven", 1, 0, 0, 0, 0, false, false],
                ["", 0, 65, 2, 63, 64, true, true]
            ],
            true,
            [[HIDDEN, 9, false]],
            [["Late", 500, 91, 7, 61, 62, false, false]]
        ])
    );
    assert_eq!(
        out["rpc"][TOPICS],
        json!([by_id(42, 2042, &[5, 7]), by_id(46, 2046, &[8])])
    );
    assert_eq!(out["rpc"][SAVED], json!([saved_by_id()]));
}

#[test]
fn a_failed_request_is_asked_again_and_a_long_list_goes_in_rounds_of_a_hundred() {
    let threads: Vec<u32> = (1..=101).collect();
    let out = run(json!({
        "peers": [peer(FORUM, "forum", Some(2042))],
        "replies": {TOPICS: ["TOPIC_BUSY", page(&[], &[]), page(&[], &[])]},
        "steps": [
            {"op":"add","peer":FORUM,"threads":threads},
            {"op":"run"},
            {"op":"waitPending","count":0},
            {"op":"waitRpc","method":TOPICS,"count":3}
        ],
        "methods": [TOPICS]
    }));
    assert_eq!(out["trace"], json!([true, true]));
    let first = by_id(42, 2042, &threads[..100]);
    assert_eq!(
        out["rpc"][TOPICS],
        json!([first, first, by_id(42, 2042, &[101])])
    );
}
