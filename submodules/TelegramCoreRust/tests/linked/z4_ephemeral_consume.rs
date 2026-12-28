use serde_json::{json, Value};

const GROUP: i64 = (1 << 32) | 63;
const SECRET: i64 = (3 << 32) | 80;
const VECTOR: u32 = 0x1cb5c415;

const SEND_EPHEMERAL: &str = "ephemeral.sendMessage";
const GET_ALL_DRAFTS: &str = "messages.getAllDrafts";
const SAVE_DRAFT: &str = "messages.saveDraft";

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

fn ephemeral_record(id: u32) -> Bytes {
    [
        words(&[0xfb9b5858, 0x220, id, 0x59511722]),
        long(1000),
        words(&[0x36c6019a]),
        long(63),
        long(42),
        words(&[200]),
        text("Welcome"),
    ]
    .concat()
}

fn update_new_ephemeral(row: Bytes) -> Bytes {
    [words(&[0x20bcbba1]), row].concat()
}

fn update_rename() -> Bytes {
    [
        words(&[0xa7848924]),
        long(41),
        text("A"),
        text("B"),
        vector(&[]),
    ]
    .concat()
}

fn updates(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(rows),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn updates_combined(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x725b04c3]),
        vector(rows),
        vector(&[]),
        vector(&[]),
        words(&[100, 1, 2]),
    ]
    .concat()
}

fn update_short(row: Bytes) -> Bytes {
    [words(&[0x78d4dec1]), row, words(&[100])].concat()
}

fn update_draft(peer: Bytes, top_msg_id: Option<u32>, saved_peer: Option<Bytes>) -> Bytes {
    let mut flags = 0u32;
    if top_msg_id.is_some() {
        flags |= 1 << 0;
    }
    if saved_peer.is_some() {
        flags |= 1 << 1;
    }
    let mut out = [words(&[0xedfc111e, flags]), peer].concat();
    if let Some(top) = top_msg_id {
        out.extend(words(&[top]));
    }
    if let Some(saved) = saved_peer {
        out.extend(saved);
    }
    out.extend(words(&[0x22c44bc8, 0]));
    out
}

fn save_draft_request(flags: u32, peer: Bytes) -> Bytes {
    [words(&[0xad0fa15c, flags]), peer, text("")].concat()
}

fn run(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "replies": replies, "methods": methods});
    crate::common::batch("linked-z4_ephemeral_consume", &[input]).remove(0)
}

#[test]
fn welcome_send_strips_welcome_from_updates_combined_and_update_short() {
    let combined = updates_combined(&[update_rename(), update_new_ephemeral(ephemeral_record(61))]);
    let short = update_short(update_new_ephemeral(ephemeral_record(62)));
    let out = run(
        vec![
            json!({"op": "insert", "rows": [
                {"id": [GROUP, 10, -1], "ephemeralMarker": {"bot": 42, "random": 901, "state": 1, "welcome": true}},
                {"id": [GROUP, 10, -2], "ephemeralMarker": {"bot": 42, "random": 902, "state": 1, "welcome": true}}
            ]}),
            json!({"op": "retryEphemeral", "id": [GROUP, 10, -1]}),
            json!({"op": "retryEphemeral", "id": [GROUP, 10, -2]}),
            json!({"op": "readMsg", "id": [GROUP, 9, 61]}),
            json!({"op": "readMsg", "id": [GROUP, 9, 62]}),
        ],
        json!({(SEND_EPHEMERAL): [combined, short]}),
        &[SEND_EPHEMERAL],
    );
    assert_eq!(
        out["trace"],
        json!([[GROUP, 9, 61], [GROUP, 9, 62], true, true])
    );
    assert_eq!(out["rpc"][SEND_EPHEMERAL].as_array().unwrap().len(), 2);
}

#[test]
fn consume_autoclear_secret_terminated_and_mark_reactions_or_polls_seen() {
    let out = run(
        vec![
            json!({"op": "insert", "rows": [
                {"id": [SECRET, 1, 10], "incoming": true, "autoclear": 15, "globallyUniqueId": 5001},
                {"id": [41, 0, 20], "incoming": true, "unseenReaction": true, "forwarded": true},
                {"id": [SECRET, 1, 21], "incoming": true, "unseenReaction": true},
                {"id": [41, 0, 22], "incoming": true, "pollId": 701, "unseenVotes": true},
                {"id": [SECRET, 1, 23], "incoming": true, "pollId": 702, "unseenVotes": true},
                {"id": [41, 0, 24], "incoming": true, "unseenReaction": false, "pollId": 703, "unseenVotes": false}
            ]}),
            json!({"op": "consumeContent", "id": [SECRET, 1, 10]}),
            json!({"op": "markReactionsSeen", "id": [41, 0, 20]}),
            json!({"op": "markReactionsSeen", "id": [SECRET, 1, 21]}),
            json!({"op": "markReactionsSeen", "id": [41, 0, 22]}),
            json!({"op": "markReactionsSeen", "id": [SECRET, 1, 23]}),
            json!({"op": "markReactionsSeen", "id": [41, 0, 24]}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        out["trace"],
        json!([
            [15, true],
            [false, null, "Sig", true],
            [false, null, null, false],
            [null, false, null, true],
            [null, false, null, false],
            [false, false, null, false]
        ])
    );
}

#[test]
fn clear_cloud_drafts_handles_topic_monoforum_empty_and_non_updates_replies() {
    let topic_draft = update_draft([words(&[0xa2a5371e]), long(70)].concat(), Some(5), None);
    let mono_draft = update_draft(
        [words(&[0xa2a5371e]), long(71)].concat(),
        None,
        Some([words(&[0x59511722]), long(41)].concat()),
    );
    let out = run(
        vec![
            json!({"op": "clearCloudDrafts"}),
            json!({"op": "clearCloudDrafts"}),
            json!({"op": "clearCloudDrafts"}),
        ],
        json!({
            (GET_ALL_DRAFTS): [
                updates(&[update_rename(), topic_draft, mono_draft]),
                updates(&[update_rename()]),
                words(&[0xe317af7e])
            ],
            (SAVE_DRAFT): [words(&[0x997275b5]), "DRAFT_ERR"]
        }),
        &[GET_ALL_DRAFTS, SAVE_DRAFT],
    );
    assert_eq!(out["trace"], json!([true, true, true]));
    let mut sent = out["rpc"][SAVE_DRAFT].as_array().unwrap().clone();
    sent.sort_by(|a, b| a.to_string().cmp(&b.to_string()));
    let mut expected = vec![
        json!(save_draft_request(
            1,
            [words(&[0x27bcbbfc]), long(70), long(2070)].concat()
        )),
        json!(save_draft_request(
            1,
            [words(&[0x27bcbbfc]), long(71), long(2071)].concat()
        )),
    ];
    expected.sort_by(|a, b| a.to_string().cmp(&b.to_string()));
    assert_eq!(sent, expected);
}

#[test]
fn delete_group_interactively_and_clear_history_variants() {
    let out = run(
        vec![
            json!({"op": "insert", "rows": [
                {"id": [41, 0, 1], "groupingKey": 888, "timestamp": 10},
                {"id": [41, 0, 2], "groupingKey": 888, "timestamp": 11},
                {"id": [41, 0, 3], "timestamp": 12},
                {"id": [41, 5, 4], "threadId": 99, "timestamp": 13},
                {"id": [41, 0, 30], "timestamp": 30},
                {"id": [41, 1, 31], "timestamp": 31},
                {"id": [42, 0, 40], "timestamp": 40},
                {"id": [42, 1, 41], "timestamp": 41},
                {"id": [SECRET, 1, 50], "timestamp": 50, "imageId": 9001},
                {"id": [SECRET, 1, 51], "timestamp": 100, "imageId": 9002}
            ]}),
            json!({
                "op": "deleteGroup",
                "ids": [[41, 0, 1], [41, 0, 3], [41, 5, 4], [41, 5, 999]],
                "deleteAll": true,
                "check": [[41, 0, 1], [41, 0, 2], [41, 0, 3], [41, 5, 4]]
            }),
            json!({
                "op": "clearHistoryToTop",
                "peer": 41,
                "mode": "all",
                "top": 30,
                "check": [[41, 0, 30], [41, 1, 31]]
            }),
            json!({
                "op": "clearHistoryToTop",
                "peer": 42,
                "mode": "just",
                "top": 40,
                "check": [[42, 0, 40], [42, 1, 41]]
            }),
            json!({
                "op": "clearHistoryInRange",
                "peer": SECRET,
                "minTs": 40,
                "maxTs": 60,
                "check": [[SECRET, 1, 50], [SECRET, 1, 51]]
            }),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        out["trace"],
        json!([[], [false, false], [false, false], [false, true]])
    );
}
