use serde_json::{json, Value};

const DISCUSSION: &str = "messages.getDiscussionMessage";
const REPLIES: &str = "messages.getReplies";
const GROUP: i64 = (2_i64 << 32) | 42;

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize(out.len().next_multiple_of(4), 0);
    out
}

fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}

fn channel() -> Bytes {
    [words(&[0x27bcbbfc]), long(42), long(2042)].concat()
}

fn record(id: u32, body: &str, thread: Option<u32>) -> Bytes {
    let flags = if thread.is_some() { 8 } else { 0 };
    let mut out = [words(&[0xf901a47e, flags, 0, id, 0xa2a5371e]), long(42)].concat();
    if let Some(thread) = thread {
        out.extend(words(&[0xddb5ab75, 18, thread, thread]));
    }
    out.extend(words(&[100 + id]));
    out.extend(text(body));
    out
}

fn discussion_answer(head: u32, max: u32) -> Bytes {
    [
        words(&[0xa6341782, 1]),
        vector(&[record(head, "head", None)]),
        words(&[max, 0]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn page(records: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(records),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn run(actions: Value, replies: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "replies": replies});
    crate::common::batch("linked-z4_msg_edges", &[input]).remove(0)
}

#[test]
fn only_promo_additional_items_reach_the_engine_chat_list() {
    let out = run(
        json!([
            {"op": "additionalItems", "peer": 41, "promo": true},
            {"op": "additionalItems", "peer": 42, "promo": false},
        ]),
        json!({}),
    );
    assert_eq!(
        out,
        json!({"trace": [[1, [[41, true]]], [1, []]], "rpc": {}})
    );
}

#[test]
fn oldest_thread_open_whose_only_comment_was_just_deleted_keeps_the_automatic_anchor() {
    let out = run(
        json!([{"op": "openDeletedThread", "peer": GROUP, "hash": 2042, "thread": 20, "deleted": 30}]),
        json!({
            (DISCUSSION): [discussion_answer(20, 30)],
            (REPLIES): [page(&[record(30, "first", Some(20))])]
        }),
    );
    let discussion = [words(&[0x446972fd]), channel(), words(&[20])].concat();
    let replies = [
        words(&[0x22ddd30c]),
        channel(),
        words(&[20, 1, 0, (-40_i32) as u32, 40, 0x7ffffffe, 0, 0, 0]),
    ]
    .concat();
    assert_eq!(
        out,
        json!({
            "trace": [[true, 30, [[1, 31]], "automatic", false]],
            "rpc": {(DISCUSSION): [discussion], (REPLIES): [replies]}
        })
    );
}
