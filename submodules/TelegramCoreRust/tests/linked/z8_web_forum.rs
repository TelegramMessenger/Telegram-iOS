use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn tl_bytes(b: &[u8]) -> Vec<u8> {
    assert!(b.len() < 254);
    let mut out = vec![b.len() as u8];
    out.extend_from_slice(b);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl_vec(items: &[Vec<u8>]) -> Vec<u8> {
    let mut out = words(&[0x1cb5c415, items.len() as u32]);
    for item in items {
        out.extend_from_slice(item);
    }
    out
}

#[test]
fn webpage_progress_and_forum_channel_edge_paths() {
    super::require_linked_backend();
    let web_preview_empty = [words(&[0x8c9a88ac, 0x3ded6320]), tl_vec(&[]), tl_vec(&[])].concat();
    let updates_too_long = words(&[0xe317af7e]);
    let peer_channel = words(&[0xa2a5371e, 701, 0]);
    let notify_settings = words(&[0x99622c0c, 0]);
    let topic_no_msg = [
        words(&[0xfcdad815, 0, 10, 7200]),
        peer_channel.clone(),
        tl_bytes(b"NoMsg"),
        words(&[0, 999, 0, 0, 0, 0, 0, 0]),
        peer_channel,
        notify_settings,
    ]
    .concat();
    let topic_deleted = words(&[0x023f109b, 11]);
    let topics_reply = [
        words(&[0xa9ce6e95, 0, 2]),
        tl_vec(&[topic_no_msg, topic_deleted]),
        tl_vec(&[]),
        tl_vec(&[]),
        tl_vec(&[]),
        words(&[1]),
    ]
    .concat();

    let inputs = vec![
        json!({"kind": "webpageProgress", "reply": web_preview_empty}),
        json!({"kind": "forumOps", "updatesReply": updates_too_long, "topicsReply": topics_reply}),
    ];
    let out = crate::common::batch("linked-z8_web_forum", &inputs);
    assert_eq!(
        out,
        vec![
            json!([["progress", 0.5], ["result", true], true]),
            json!({
                "hiddenDone": true,
                "nowHidden": true,
                "autoResults": [true, false],
                "missingPeerDone": false,
                "searchedCount": 1,
                "searchedCount2": 1
            }),
        ]
    );
}
