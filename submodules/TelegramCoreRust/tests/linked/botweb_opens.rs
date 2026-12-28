use serde_json::{json, Value};

const DISCUSSION: &str = "messages.getDiscussionMessage";
const REPLIES: &str = "messages.getReplies";
const POSTS: &str = "channels.getMessages";
const GROUP: i64 = (2_i64 << 32) | 42;
const POST: i64 = (2_i64 << 32) | 41;
const NO_HASH: i64 = (2_i64 << 32) | 44;
const FILLED: i64 = 2147483646;
type Bytes = Vec<u8>;

fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut bytes = vec![s.len() as u8];
    bytes.extend_from_slice(s.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn channel(id: i64) -> Bytes {
    [w(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn user_peer(id: i64) -> Bytes {
    [w(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn discussion(peer: Bytes, id: u32) -> Bytes {
    [w(&[0x446972fd]), peer, w(&[id])].concat()
}
fn channel_messages(channel_id: i64, id: u32) -> Bytes {
    [
        w(&[0xad8c9a23, 0xf35aec28]),
        long(channel_id),
        long(channel_id + 2000),
        vector(vec![w(&[0xa676a322, id])]),
    ]
    .concat()
}
fn around(peer: i64, thread: u32, anchor: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(peer),
        w(&[thread, anchor, 0, (-20_i32) as u32, 40, 0x7fffffff, 1, 0, 0]),
    ]
    .concat()
}
fn oldest(peer: i64, thread: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(peer),
        w(&[thread, 1, 0, (-40_i32) as u32, 40, 0x7ffffffe, 0, 0, 0]),
    ]
    .concat()
}
fn core_oldest(thread: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(42),
        w(&[thread, 1, 0, (-40_i32) as u32, 40, 0x7fffffff, 0, 0, 0]),
    ]
    .concat()
}
fn record(channel_id: i64, id: u32, thread: Option<u32>) -> Bytes {
    let flags = if thread.is_some() { 8 } else { 0 };
    let mut result = [w(&[0xf901a47e, flags, 0, id, 0xa2a5371e]), long(channel_id)].concat();
    if let Some(thread) = thread {
        result.extend(w(&[0xddb5ab75, 18, thread, thread]));
    }
    result.extend(w(&[100 + id]));
    result.extend(text("reply"));
    result
}
fn user_record(user: i64, id: u32) -> Bytes {
    [
        w(&[0xf901a47e, 0, 0, id, 0x59511722]),
        long(user),
        w(&[100 + id]),
        text("reply"),
    ]
    .concat()
}
fn forwarded() -> Bytes {
    [
        w(&[0xf901a47e, 0x800004, 0, 20, 0xa2a5371e]),
        long(42),
        w(&[0x4e4df4bb, 16, 100, 0xa2a5371e]),
        long(41),
        w(&[10, 120]),
        text("head"),
        w(&[0x83d60fc2, 12, 8, 1, 94, 61]),
    ]
    .concat()
}
fn answer(
    records: Vec<Bytes>,
    max: Option<u32>,
    inbox: Option<u32>,
    outbox: Option<u32>,
    unread: u32,
) -> Bytes {
    let flags =
        max.is_some() as u32 | ((inbox.is_some() as u32) << 1) | ((outbox.is_some() as u32) << 2);
    [
        w(&[0xa6341782, flags]),
        vector(records),
        w(max.as_slice()),
        w(inbox.as_slice()),
        w(outbox.as_slice()),
        w(&[unread]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn page(records: Vec<Bytes>) -> Bytes {
    [
        w(&[0x1d73e7ea]),
        vector(records),
        vector(vec![]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn open(peer: i64, id: u32) -> Value {
    json!({"op":"open","peer":peer,"id":id})
}
fn linked(peer: i64, id: u32, at: u32, core: bool) -> Value {
    json!({"op":"open","peer":peer,"id":id,"at":at,"core":core})
}
fn core_open(peer: i64, id: u32) -> Value {
    json!({"op":"open","peer":peer,"id":id,"core":true})
}
fn stored(peer: i64, id: u32, thread: Option<u32>) -> Value {
    json!({"peer":peer,"id":id,"thread":thread})
}
fn thread_holes(thread: u32, ids: &[u32]) -> Value {
    json!({"op":"threadHoles","peer":GROUP,"thread":thread,"ids":ids})
}
fn comments_of_post(max: u32, filled: Value, anchor: Value, unavailable: bool) -> Value {
    json!([
        true,
        [
            GROUP,
            20,
            [POST, 10],
            true,
            false,
            false,
            max,
            null,
            null,
            0,
            filled,
            anchor,
            unavailable,
            20
        ]
    ])
}
fn group_thread(max: u32, unread: u32, filled: Value, anchor: Value) -> Value {
    json!([
        true,
        [
            GROUP, 20, null, false, false, false, max, null, null, unread, filled, anchor, false,
            20
        ]
    ])
}
fn post_with_replies(max: u32, read: Option<u32>) -> Value {
    let mut post = stored(POST, 10, None);
    post["replies"] = json!({"peer":GROUP,"max":max,"read":read});
    post
}

fn observe(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs: Vec<Value> = inputs
        .into_iter()
        .map(|mut input| {
            input["channels"] = json!([
                {"peer":GROUP},
                {"peer":POST,"broadcast":true},
                {"peer":NO_HASH,"noHash":true}
            ]);
            input
        })
        .collect();
    crate::common::batch("linked-botweb_opens", &inputs)
}

#[test]
fn private_chat_threads_have_no_effective_message_unless_the_bot_has_topics() {
    let observed = observe(vec![json!({
        "users":[31],
        "forumBots":[32],
        "replies":{(DISCUSSION):[
            answer(vec![user_record(31, 5)], None, None, None, 0),
            answer(vec![user_record(32, 6)], None, None, None, 2)
        ]},
        "actions":[open(31, 5), open(32, 6), open(NO_HASH, 7)]
    })]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            [
                true,
                [
                    31,
                    5,
                    null,
                    false,
                    false,
                    false,
                    null,
                    null,
                    null,
                    0,
                    [[1, FILLED]],
                    "automatic",
                    false,
                    null
                ]
            ],
            [
                true,
                [
                    32,
                    6,
                    null,
                    false,
                    true,
                    false,
                    null,
                    null,
                    null,
                    2,
                    [[1, FILLED]],
                    "automatic",
                    false,
                    6
                ]
            ],
            [false, null]
        ])
    );
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[discussion(user_peer(31), 5), discussion(user_peer(32), 6)]})
    );
}

#[test]
fn a_linked_comment_of_an_uncached_post_fetches_the_post_and_the_comments_together() {
    let run = |writes: &str, fill: Value| {
        json!({
            "writes":writes,
            "replies":{
                (POSTS):[page(vec![record(41, 10, None)])],
                (DISCUSSION):[answer(vec![forwarded()], Some(94), None, None, 0)],
                (REPLIES):fill
            },
            "actions":[
                linked(POST, 10, 62, false),
                thread_holes(20, &[1, 61, 62, 95])
            ]
        })
    };
    let comments = page(vec![record(42, 63, Some(20)), record(42, 62, Some(20))]);
    let observed = observe(vec![
        run("swift", json!([comments])),
        run("lean", json!([comments])),
        run("swift", json!(["CHANNEL_PRIVATE", comments])),
        json!({
            "replies":{
                (POSTS):["CHANNEL_PRIVATE"],
                (DISCUSSION):["MSG_ID_INVALID"],
                (REPLIES):["MSG_ID_INVALID"]
            },
            "actions":[linked(POST, 10, 62, false)]
        }),
    ]);
    let opened = json!([
        comments_of_post(94, json!([[1, FILLED + 1]]), json!("automatic"), false),
        [false, false, false, false]
    ]);
    let post = channel_messages(41, 10);
    let asked = discussion(channel(41), 10);
    let by_post = around(41, 10, 62);
    for row in &observed[0..2] {
        assert_eq!(row["trace"], opened);
        assert_eq!(
            row["requests"],
            json!({(POSTS):[post], (DISCUSSION):[asked], (REPLIES):[by_post]})
        );
    }
    assert_eq!(observed[2]["trace"], opened);
    assert_eq!(
        observed[2]["requests"],
        json!({(POSTS):[post], (DISCUSSION):[asked], (REPLIES):[by_post, around(42, 20, 62)]})
    );
    assert_eq!(observed[3]["trace"], json!([[false, null]]));
    assert_eq!(
        observed[3]["requests"],
        json!({(POSTS):[post], (DISCUSSION):[asked], (REPLIES):[by_post]})
    );
}

#[test]
fn stored_reply_counters_choose_the_thread_to_request_before_the_server_answers() {
    let comments = page(vec![record(42, 30, Some(20))]);
    let observed = observe(vec![
        json!({
            "replies":{
                (DISCUSSION):[answer(vec![forwarded()], Some(39), None, None, 0)],
                (REPLIES):[comments]
            },
            "actions":[
                {"op":"store","rows":[post_with_replies(39, None), stored(GROUP, 50, None)]},
                open(POST, 10)
            ]
        }),
        json!({
            "replies":{
                (DISCUSSION):[answer(vec![forwarded()], Some(39), None, None, 0)],
                (REPLIES):[page(vec![record(42, 62, Some(20))])]
            },
            "actions":[
                {"op":"store","rows":[post_with_replies(39, None), stored(GROUP, 62, Some(20))]},
                linked(POST, 10, 62, false)
            ]
        }),
        json!({
            "writes":"lean",
            "replies":{
                (DISCUSSION):[answer(vec![record(42, 20, None)], Some(52), None, None, 1)],
                (REPLIES):[page(vec![])]
            },
            "actions":[open(GROUP, 20), thread_holes(20, &[1, 52])]
        }),
    ]);
    assert_eq!(
        observed[0]["trace"],
        json!([comments_of_post(
            39,
            json!([[1, 31]]),
            json!([30, 130]),
            false
        )])
    );
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[discussion(channel(41), 10)], (REPLIES):[oldest(41, 10)]})
    );
    assert_eq!(
        observed[1]["trace"],
        json!([comments_of_post(39, json!([]), json!("automatic"), false)])
    );
    assert_eq!(
        observed[1]["requests"],
        json!({(DISCUSSION):[discussion(channel(41), 10)], (REPLIES):[]})
    );
    assert_eq!(
        observed[2]["trace"],
        json!([
            group_thread(52, 1, json!([[1, FILLED + 1]]), json!("automatic")),
            [false, false]
        ])
    );
    assert_eq!(
        observed[2]["requests"],
        json!({(DISCUSSION):[discussion(channel(42), 20)], (REPLIES):[oldest(42, 20)]})
    );
}

#[test]
fn the_core_path_asks_again_after_transient_errors_and_stops_at_definite_ones() {
    let observed = observe(vec![
        json!({
            "replies":{
                (DISCUSSION):[
                    {"code":500,"text":"INTERNAL"},
                    answer(vec![record(42, 20, None)], Some(52), None, None, 1)
                ],
                (REPLIES):[page(vec![record(42, 36, Some(20)), record(42, 30, Some(20))])]
            },
            "actions":[core_open(GROUP, 20), thread_holes(20, &[1, 36, 53])]
        }),
        json!({
            "replies":{(DISCUSSION):["CHANNEL_PRIVATE"]},
            "actions":[core_open(GROUP, 20), core_open(NO_HASH, 7)]
        }),
    ]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            group_thread(52, 1, json!([[1, 37]]), json!([30, 130])),
            [false, false, true]
        ])
    );
    let asked = discussion(channel(42), 20);
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[asked, asked], (REPLIES):[core_oldest(20)]})
    );
    assert_eq!(observed[1]["trace"], json!([[false, null], [false, null]]));
    assert_eq!(observed[1]["requests"], json!({(DISCUSSION):[asked]}));
}

#[test]
fn the_core_path_fills_a_known_thread_beside_the_request_and_fetches_uncached_posts() {
    let observed = observe(vec![
        json!({
            "replies":{
                (DISCUSSION):[answer(vec![forwarded()], Some(39), None, None, 0)],
                (REPLIES):["CHANNEL_PRIVATE"]
            },
            "actions":[
                {"op":"store","rows":[post_with_replies(39, None), stored(GROUP, 39, Some(20))]},
                core_open(POST, 10)
            ]
        }),
        json!({
            "replies":{
                (POSTS):[page(vec![record(41, 10, None)])],
                (DISCUSSION):[answer(vec![forwarded()], Some(39), None, None, 0)],
                (REPLIES):[page(vec![record(42, 30, Some(20))])]
            },
            "actions":[core_open(POST, 10)]
        }),
    ]);
    assert_eq!(
        observed[0]["trace"],
        json!([comments_of_post(39, json!([]), json!("automatic"), true)])
    );
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[discussion(channel(41), 10)], (REPLIES):[core_oldest(20)]})
    );
    assert_eq!(
        observed[1]["trace"],
        json!([comments_of_post(
            39,
            json!([[1, 31]]),
            json!([30, 130]),
            false
        )])
    );
    assert_eq!(
        observed[1]["requests"],
        json!({
            (POSTS):[channel_messages(41, 10)],
            (DISCUSSION):[discussion(channel(41), 10)],
            (REPLIES):[core_oldest(20)]
        })
    );
}
