use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn messages_slice_empty() -> Vec<u8> {
    join(&[
        w(&[0x5f206716, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn messages_not_modified() -> Vec<u8> {
    w(&[0x74535f21, 0])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_exec_refs", &[input])
        .pop()
        .unwrap()
}

#[test]
fn refs_registration_covers_general_messages_stored_and_expired_stories_visibility_upgrade_and_reset_topics(
) {
    let observed = run(json!({
        "kind": "register",
        "peer": [0, 811]
    }));
    assert_eq!(
        observed,
        json!({
            "storedFromMutableCount": 1,
            "firstItems": [
                [0, 41, false],
                [1, 40, false],
                [2, 12, false]
            ],
            "secondItems": [
                [0, 41, true],
                [1, 40, true],
                [2, 12, true]
            ]
        })
    );
}

#[test]
fn refs_send_and_commit_handle_slice_not_modified_missing_peers_empty_emoji_topics_and_partial_settle(
) {
    let observed = run(json!({
        "kind": "sendCommit",
        "userPeer": [0, 812],
        "forumPeer": [2, 813],
        "noHashChannelPeer": [2, 814],
        "missingPeer": [2, 815],
        "replies": {
            "messages.getMessages": [
                { "ok": messages_slice_empty() },
                { "ok": messages_not_modified() }
            ]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "post": {
                "topicTitle": "NewTopic",
                "remainingCount": 1,
                "skeletonStillLoading": true,
                "getMessagesCount": 2
            }
        })
    );
}
