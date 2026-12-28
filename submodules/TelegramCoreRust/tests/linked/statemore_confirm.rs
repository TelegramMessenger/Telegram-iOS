use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const USER: [i64; 2] = [0, 7];
const GROUP: [i64; 2] = [1, 8];
const BOT: [i64; 2] = [0, 20];
const CHANNEL: [i64; 2] = [2, 10];
const SECRET: [i64; 2] = [3, 9];
const GET: &str = "messages.getMessages";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn message(id: u32, user: i64, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id, 0x59511722]),
        user.to_le_bytes().to_vec(),
        words(&[500]),
        text(body),
    ]
    .concat()
}
fn topic_reply(id: u32, user: i64, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 1 << 3, 0, id, 0x59511722]),
        user.to_le_bytes().to_vec(),
        words(&[0xddb5ab75, 1 << 3 | 1 << 4, 2, 500]),
        text(body),
    ]
    .concat()
}
fn empty(id: u32) -> Bytes {
    words(&[0x90a6ca84, 0, id])
}
fn answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn slice(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x5f206716, 0, 1]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn channel_messages(messages: &[Bytes]) -> Bytes {
    [
        words(&[0xc776ba4e, 0, 3, 1]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn request(ids: &[u32]) -> Bytes {
    let ids: Vec<Bytes> = ids.iter().map(|id| words(&[0xa676a322, *id])).collect();
    [words(&[0x63c66506]), vector(&ids)].concat()
}
fn id(peer: [i64; 2], value: i32) -> Value {
    json!([peer, CLOUD, value])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_confirm", &[input])
        .into_iter()
        .next()
        .expect("no output")
}

#[test]
fn stored_private_messages_are_confirmed_in_id_order_and_answers_for_other_chats_are_left() {
    let output = run(json!({
        "replies": [[GET, [
            "INTERNAL_ERROR",
            answer(&[message(3, 7, "three"), empty(4), message(5, 9, "elsewhere"), message(3, 7, "again"), message(77, 7, "unasked")])
        ]]],
        "steps": [
            ["confirm", [id(USER, 5), id(GROUP, 4), id(USER, 3), id(USER, 3), id(CHANNEL, 1), id(SECRET, 2), [USER, LOCAL, 2]]],
            ["payloads", GET],
            ["confirm", [id(CHANNEL, 1), [USER, LOCAL, 2]]],
            ["once", []]
        ]
    }));
    let empty = json!({"existing": [], "missing": []});
    assert_eq!(
        output,
        json!([
            {"existing": [[id(USER, 3), "three", null]], "missing": [id(GROUP, 4)]},
            [request(&[3, 4, 5]), request(&[3, 4, 5])],
            empty,
            empty
        ])
    );
}

#[test]
fn a_confirmation_retries_past_the_logging_threshold_and_a_not_modified_answer_confirms_nothing() {
    let mut replies: Vec<Value> = (0..11).map(|_| json!("INTERNAL_ERROR")).collect();
    replies.push(json!(words(&[0x74535f21, 1])));
    let output = run(json!({
        "replies": [[GET, replies]],
        "steps": [["confirm", [id(USER, 3)]], ["payloads", GET]]
    }));
    assert_eq!(
        output,
        json!([
            {"existing": [], "missing": []},
            vec![request(&[3]); 12]
        ])
    );
}

#[test]
fn a_single_attempt_passes_the_first_error_on_and_reads_every_answer_shape() {
    let output = run(json!({
        "forumBots": [20],
        "replies": [[GET, [
            "FLOOD_WAIT_3",
            slice(&[topic_reply(6, 20, "topic"), empty(7)]),
            channel_messages(&[message(8, 7, "eight")]),
            answer(&[topic_reply(6, 20, "retried")])
        ]]],
        "steps": [
            ["once", [id(BOT, 6), id(BOT, 7)]],
            ["once", [id(BOT, 6), id(BOT, 7), id(CHANNEL, 1), [USER, LOCAL, 2]]],
            ["once", [id(USER, 8)]],
            ["confirm", [id(BOT, 6)]]
        ]
    }));
    assert_eq!(
        output,
        json!([
            {"error": "FLOOD_WAIT_3"},
            {"existing": [[id(BOT, 6), "topic", 2]], "missing": [id(BOT, 7)]},
            {"existing": [[id(USER, 8), "eight", null]], "missing": []},
            {"existing": [[id(BOT, 6), "retried", 2]], "missing": []}
        ])
    );
}

#[test]
fn a_confirmation_deletes_only_unchanged_messages_and_their_cached_files() {
    let output = run(json!({
        "messages": [
            {"id": id(USER, 3), "file": 901},
            {"id": id(USER, 5)},
            {"id": id(CHANNEL, 2)}
        ],
        "steps": [
            ["apply", [id(USER, 3), id(USER, 5), id(CHANNEL, 2), id(USER, 40)], [id(USER, 3), id(CHANNEL, 2)], 901]
        ]
    }));
    assert_eq!(
        output,
        json!([[true, [id(USER, 3), id(CHANNEL, 2)], false]])
    );
}

#[test]
fn the_ghost_tail_is_every_stored_cloud_message_above_each_listed_chats_top() {
    let mut messages: Vec<Value> = (1..=6).map(|n| json!({"id": id(USER, n)})).collect();
    for n in 1..=3 {
        messages.push(json!({"id": id(CHANNEL, n)}));
    }
    messages.push(json!({"id": id(GROUP, 1)}));
    messages.push(json!({"id": id(GROUP, 2)}));
    messages.push(json!({"id": id(SECRET, 1)}));
    messages.push(json!({"id": id(BOT, 4)}));
    messages.push(json!({"id": [USER, LOCAL, 9]}));
    let output = run(json!({
        "messages": messages,
        "steps": [[
            "ghost",
            [USER, CHANNEL, SECRET],
            [id(USER, 2), id(CHANNEL, 1), [BOT, LOCAL, 50]],
            [id(CHANNEL, 2), id(USER, 1), [BOT, LOCAL, 60]],
            [GROUP, BOT],
            2
        ]]
    }));
    assert_eq!(
        output,
        json!([[
            [id(USER, 2), id(CHANNEL, 2)],
            [
                id(USER, 3),
                id(USER, 4),
                id(USER, 5),
                id(USER, 6),
                id(BOT, 4),
                id(GROUP, 1),
                id(GROUP, 2),
                id(CHANNEL, 3)
            ]
        ]])
    );
}

#[test]
fn a_sent_copy_takes_its_cloud_id_only_once_nothing_is_missing_below_it() {
    let output = run(json!({
        "messages": [
            {"id": id(USER, 2), "text": "two"},
            {"id": id(USER, 20), "text": "twenty"},
            {"id": [USER, LOCAL, 101], "text": "ten", "tagged": true, "deferred": [10, null]},
            {"id": [USER, LOCAL, 102], "text": "early", "tagged": true, "deferred": [8, 999]},
            {"id": [USER, LOCAL, 103], "text": "plain", "tagged": true},
            {"id": [USER, LOCAL, 104], "text": "merged", "tagged": true, "deferred": [20, 5]},
            {"id": [USER, LOCAL, 105], "text": "held", "tagged": true, "deferred": [30, 50]}
        ],
        "steps": [[
            "deferred",
            USER,
            [[25, 28], [1, 1]],
            100,
            [[1, null], [3, null], [10, 101], [10, 100], [20, 999], [30, null]],
            [[USER, LOCAL, 101], [USER, LOCAL, 103], [USER, LOCAL, 999], id(USER, 2)]
        ]]
    }));
    let local = |value: i32| json!([USER, LOCAL, value]);
    assert_eq!(
        output,
        json!([[
            [false, true, false, true, true, false],
            [id(USER, 10), local(103), local(999), id(USER, 2)],
            [
                [id(USER, 2), "two", false, false],
                [id(USER, 10), "ten", false, false],
                [id(USER, 20), "merged", false, false],
                [local(102), "early", true, true],
                [local(103), "plain", true, false],
                [local(105), "held", true, true]
            ]
        ]])
    );
}
