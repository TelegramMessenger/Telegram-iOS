use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}

fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn peer_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x59511722, a, b])
}

fn saved_dialog(user_id: i64, top_message: u32) -> Vec<u8> {
    join(&[w(&[0xbd87cb6c, 0]), peer_user(user_id), w(&[top_message])])
}

fn saved_dialogs(dialogs: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xf83ae221]),
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_exec_lists", &[input])
        .pop()
        .unwrap()
}

#[test]
fn chat_list_commit_guards_missing_box_reset_epoch_too_old_age_and_released_host() {
    let observed = run(json!({ "kind": "chatList" }));
    assert_eq!(observed, json!({ "holesLeft": 2 }));
}

#[test]
fn topic_list_executors_decode_keys_skip_present_threads_confirm_saved_dialogs_and_guard_commits() {
    let observed = run(json!({
        "kind": "topicList",
        "missingPeer": [2, 999],
        "savedPeer": [0, 505],
        "forumPeer": [2, 506],
        "replies": {
            "messages.getSavedDialogsByID": [{ "ok": saved_dialogs(&[saved_dialog(505, 12)]) }]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "decodedIndex": [500, 77, 88],
            "decodedNilIndex": true,
            "leftOut": [],
            "savedDialogsByIDCount": 1
        })
    );
}

#[test]
fn counter_executors_handle_nothing_box_rejected_fill_and_confirm_and_released_host() {
    let observed = run(json!({
        "kind": "counters",
        "peer": [0, 507]
    }));
    assert_eq!(observed, json!({ "fillEnded": true }));
}
