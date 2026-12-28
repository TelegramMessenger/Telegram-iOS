use serde_json::{json, Value};

const SUITE: &str = "linked-r8_account";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(crate::common::batch(SUITE, &inputs), expected);
}

#[test]
fn passcode_metadata_keys_have_no_number_form_and_an_unknown_one_is_refused() {
    check(vec![
        (
            json!({"kind": "passcode", "keys": []}),
            json!({"value": "none", "probe": {"numbered": null, "numbers": []}}),
        ),
        (
            json!({"kind": "passcode", "keys": ["future"]}),
            json!({
                "value": "Unknown passcode metadata version",
                "probe": {"numbered": null, "numbers": [null]}
            }),
        ),
    ]);
}

#[test]
fn a_forum_page_fails_without_a_request_when_its_channel_stops_being_readable_mid_load() {
    check(vec![
        (
            json!({"kind": "forumLoad", "lost": false}),
            json!({"outcome": "generic", "asked": 1}),
        ),
        (
            json!({"kind": "forumLoad", "lost": true}),
            json!({"outcome": "generic", "asked": 0}),
        ),
    ]);
}

#[test]
fn a_topic_search_returns_nothing_when_its_own_peer_stops_being_readable_mid_search() {
    let reply = words(&[
        0xf83ae221, 0x1cb5c415, 1, 0xbd87cb6c, 0, 0x59511722, 3000, 0, 5, 0x1cb5c415, 0,
        0x1cb5c415, 0, 0x1cb5c415, 0,
    ]);
    check(vec![
        (
            json!({"kind": "savedSearch", "lost": false, "reply": reply}),
            json!({"threads": [3000]}),
        ),
        (
            json!({"kind": "savedSearch", "lost": true, "reply": reply}),
            json!({"threads": []}),
        ),
    ]);
}
