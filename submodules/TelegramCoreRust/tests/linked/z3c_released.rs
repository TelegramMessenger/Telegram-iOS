use serde_json::{json, Value};

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn full_user(id: i64) -> Vec<u8> {
    [
        words(&[0x3b6d152e, 0x12c774ad, 0, 0]),
        id.to_le_bytes().to_vec(),
        words(&[0x2441c84b, 0, 0x99622c0c, 0, 0]),
        words(&[0x1cb5c415, 0, 0x1cb5c415, 0]),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z3c_released", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_premium_change_refreshes_top_reactions_only_while_the_task_manager_lives() {
    let request = words(&[0xbb8125ba, 32, 0, 0]);
    assert_eq!(
        run(json!({"mode": "premium", "release": false})),
        json!({"requests": [request]})
    );
    assert_eq!(
        run(json!({"mode": "premium", "release": true})),
        json!({"requests": []})
    );
}

#[test]
fn a_peer_view_delivered_before_the_account_goes_fetches_nothing_afterwards() {
    let replies = [full_user(5)];
    assert_eq!(
        run(json!({"mode": "viewAfterAccount", "release": false, "replies": replies})),
        json!({"requests": 1, "stored": [true, false]})
    );
    assert_eq!(
        run(json!({"mode": "viewAfterAccount", "release": true, "replies": replies})),
        json!({"accountReleased": true, "trackerReleased": true, "requests": 0, "stored": [false, false]})
    );
}

#[test]
fn cached_data_answers_handled_after_the_tracker_is_gone_change_nothing_more() {
    let settings = words(&[0x6880b94d, 0x2441c84b, 0, 0x1cb5c415, 0, 0x1cb5c415, 0]);
    assert_eq!(
        run(json!({
            "mode": "fetchedAfterTracker",
            "replies": [full_user(5), full_user(6)],
            "settings": settings
        })),
        json!({"fetched": true, "accountReleased": true, "trackerReleased": true, "requests": 2})
    );
}

#[test]
fn a_channel_poll_reported_after_the_tracker_is_gone_is_dropped() {
    let replies = [words(&[0x3e11affb, 3, 101, 30])];
    assert_eq!(
        run(json!({"mode": "pollAfterTracker", "replies": replies, "pts": 101})),
        json!({"accountReleased": true, "trackerReleased": true, "pts": 101, "requests": 1})
    );
}
