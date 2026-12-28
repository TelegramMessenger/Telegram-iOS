use serde_json::{json, Value};

const FORUM: i64 = (2 << 32) | 70;
const MONOFORUM: i64 = (2 << 32) | 71;
const CHAN_MIN: i64 = (2 << 32) | 72;
const GROUP_CREATOR: i64 = (1 << 32) | 60;
const GROUP_MEMBER: i64 = (1 << 32) | 61;
const VECTOR: u32 = 0x1cb5c415;

const GET_INLINE: &str = "messages.getInlineBotResults";
const GET_MSGS: &str = "messages.getMessages";
const GET_CHAN_MSGS: &str = "channels.getMessages";
const UNPIN_ALL: &str = "messages.unpinAllMessages";

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut data = vec![u8::try_from(value.len()).unwrap()];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}

fn api_message(id: u32, peer: Bytes, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer,
        words(&[date]),
        text(body),
    ]
    .concat()
}

fn messages_slice(msgs: &[Bytes]) -> Bytes {
    [
        words(&[0x5f206716, 0, msgs.len() as u32]),
        vector(msgs),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn channel_messages(pts: u32, msgs: &[Bytes]) -> Bytes {
    [
        words(&[0xc776ba4e, 0, pts, msgs.len() as u32]),
        vector(msgs),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn messages_not_modified() -> Bytes {
    words(&[0x74535f21, 0])
}

fn bot_results(query_id: i64, cache_time: u32) -> Bytes {
    [
        words(&[0xe021f2f6, 0]),
        long(query_id),
        vector(&[]),
        words(&[cache_time]),
        vector(&[]),
    ]
    .concat()
}

fn affected_history(pts: u32, pts_count: u32, offset: u32) -> Bytes {
    words(&[0xb45c69d1, pts, pts_count, offset])
}

fn run(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "replies": replies, "methods": methods});
    crate::common::batch("linked-z4_read_pin_load", &[input]).remove(0)
}

#[test]
fn forum_read_without_cloud_state_handles_cloud_and_local_indices_and_missing_thread_info() {
    let out = run(
        vec![
            json!({"op": "seedForumThreads"}),
            json!({"op": "applyMaxRead", "id": [FORUM, 0, 15], "ts": 105}),
            json!({"op": "applyMaxRead", "id": [FORUM, 1, 16], "ts": 106}),
            json!({"op": "toggleUnread", "peer": FORUM}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(out["trace"], json!([true, true, true, true]));
}

#[test]
fn request_chat_context_results_emits_stale_cached_entry_before_live_reply() {
    let out = run(
        vec![
            json!({"op": "seedStaleContext", "bot": 42, "peer": 41, "query": "cats"}),
            json!({"op": "requestContext", "bot": 42, "peer": 41, "query": "cats", "incomplete": true, "stale": true}),
        ],
        json!({(GET_INLINE): [bot_results(888, 60)]}),
        &[GET_INLINE],
    );
    assert_eq!(
        out["trace"],
        json!([24, [[777, true, null, 0], [888, false, null, 60]]])
    );
    assert_eq!(out["rpc"][GET_INLINE].as_array().unwrap().len(), 1);
}

#[test]
fn load_messages_if_necessary_handles_min_id_skip_local_slice_channel_not_modified_and_error() {
    let user_msg = api_message(
        10,
        [words(&[0x59511722]), long(41)].concat(),
        200,
        "FromSlice",
    );
    let chan_msg = api_message(
        20,
        [words(&[0xa2a5371e]), long(72)].concat(),
        201,
        "FromChan",
    );
    let out = run(
        vec![
            json!({"op": "seedLocalMessage", "id": [41, 0, 10]}),
            json!({"op": "loadIfNecessary", "ids": [[41, 0, 10]], "skipLocal": true}),
            json!({"op": "loadIfNecessary", "ids": [[CHAN_MIN, 0, 20], [CHAN_MIN, 0, 60]], "skipLocal": false}),
            json!({"op": "loadIfNecessary", "ids": [[41, 0, 11]], "skipLocal": false}),
            json!({"op": "loadIfNecessary", "ids": [[41, 0, 12]], "skipLocal": false}),
        ],
        json!({
            (GET_MSGS): [
                messages_slice(&[user_msg]),
                messages_not_modified(),
                "SOME_OTHER_ERROR"
            ],
            (GET_CHAN_MSGS): [channel_messages(5, &[chan_msg])]
        }),
        &[GET_MSGS, GET_CHAN_MSGS],
    );
    assert_eq!(
        out["trace"],
        json!([
            true,
            ["progress", [[10, "FromSlice"]]],
            ["progress", [[20, "FromChan"]]],
            ["progress", []],
            ["progress", []]
        ])
    );
    assert_eq!(out["rpc"][GET_MSGS].as_array().unwrap().len(), 3);
    let chan_req = [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(72),
        long(3072),
        vector(&[words(&[0xa676a322, 20])]),
    ]
    .concat();
    assert_eq!(out["rpc"][GET_CHAN_MSGS], json!([chan_req]));
}

#[test]
fn unpin_all_covers_monoforum_subpeer_group_roles_and_forwarded_pinned_message() {
    let out = run(
        vec![
            json!({"op": "insertPinned", "peer": MONOFORUM, "msgId": 5}),
            json!({"op": "unpinAll", "peer": MONOFORUM, "threadId": 41}),
            json!({"op": "unpinAll", "peer": GROUP_CREATOR}),
            json!({"op": "unpinAll", "peer": GROUP_MEMBER}),
        ],
        json!({
            (UNPIN_ALL): [
                affected_history(1, 1, 0),
                affected_history(2, 1, 0),
                affected_history(3, 1, 0)
            ]
        }),
        &[UNPIN_ALL],
    );
    assert_eq!(
        out["trace"],
        json!([true, [true, false], [true, false], [true, false]])
    );
    let r1 = [
        words(&[0x62dd747, 2, 0x27bcbbfc]),
        long(71),
        long(3071),
        words(&[0xdde8a54c]),
        long(41),
        long(1041),
    ]
    .concat();
    let r2 = [words(&[0x62dd747, 0, 0x35a95cb9]), long(60)].concat();
    let r3 = [words(&[0x62dd747, 0, 0x35a95cb9]), long(61)].concat();
    assert_eq!(out["rpc"][UNPIN_ALL], json!([r1, r2, r3]));
}
