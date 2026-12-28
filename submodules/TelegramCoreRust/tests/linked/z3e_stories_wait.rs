use serde_json::{json, Value};

const FEED: &str = "stories.getAllStories";
const PEER: &str = "stories.getPeerStories";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn unchanged(state: &str) -> Vec<u8> {
    assert!(state.len() < 254);
    let mut text = vec![state.len() as u8];
    text.extend_from_slice(state.as_bytes());
    text.resize((text.len() + 3) & !3, 0);
    [
        words(&[0x1158_fe3e, 0]),
        text,
        words(&[0x712e_27fd, 3, 500, 560]),
    ]
    .concat()
}

fn skipped_story(id: u32) -> Vec<u8> {
    [
        words(&[0xcae6_8768, 0x9a35_e999, 1, 0x5951_1722]),
        41i64.to_le_bytes().to_vec(),
        words(&[id, 0x1cb5_c415, 1]),
        words(&[0xffad_c913, 0, id, 100, 2_100_000_000]),
        words(&[0x1cb5_c415, 0, 0x1cb5_c415, 0]),
    ]
    .concat()
}

#[test]
fn the_story_feed_and_an_expiring_peer_list_ask_again_a_minute_after_their_last_answer() {
    super::require_linked_backend();
    let input = json!({
        "replies": {
            (FEED): [unchanged("first"), unchanged("second")],
            (PEER): [skipped_story(7), skipped_story(8)]
        }
    });
    let observed: Value = crate::common::batch("linked-z3e_stories_wait", &[input]).remove(0);
    let feed = words(&[0xeeb0_d625, 0]);
    let peer = [
        words(&[0x2c4a_da50, 0xdde8_a54c]),
        41i64.to_le_bytes().to_vec(),
        1041i64.to_le_bytes().to_vec(),
    ]
    .concat();
    assert_eq!(
        observed,
        json!({
            "before": {
                "feedRequests": [feed],
                "peerRequests": [peer],
                "cursor": "first",
                "storyIds": [7],
                "maxReadId": 7
            },
            "after": {
                "feedRequests": [feed, feed],
                "peerRequests": [peer, peer],
                "cursor": "second",
                "storyIds": [8],
                "maxReadId": 8
            },
            "feedWaitedFullDelay": true,
            "peerWaitedFullDelay": true
        })
    );
}
