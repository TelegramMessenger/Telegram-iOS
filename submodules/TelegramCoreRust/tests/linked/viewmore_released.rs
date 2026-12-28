use serde_json::{json, Map, Value};

const HISTORY: [&str; 12] = [
    "history",
    "interest",
    "identified",
    "scheduled",
    "quick",
    "pending",
    "welcome",
    "peer",
    "calls",
    "unseen",
    "tail",
    "around",
];

fn run(mode: &str) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-viewmore_released", &[json!({"mode": mode})])
        .pop()
        .unwrap()
}

#[test]
fn a_tracker_that_outlives_its_account_hands_out_silent_views_and_empty_packs() {
    let mut signals: Map<String, Value> = HISTORY
        .iter()
        .map(|name| (name.to_string(), json!([0, 0])))
        .collect();
    for name in ["stickers", "emoji"] {
        signals.insert(name.to_string(), json!([1, 1]));
    }
    assert_eq!(
        run("account"),
        json!({"released": true, "signals": signals, "requests": [0, 0, 0]})
    );
}

#[test]
fn views_built_before_the_tracker_is_released_still_deliver_and_hidden_filters_stay() {
    let signals: Map<String, Value> = HISTORY
        .iter()
        .filter(|name| **name != "interest")
        .map(|name| (name.to_string(), json!(true)))
        .collect();
    assert_eq!(
        run("tracker"),
        json!({"released": true, "signals": signals, "hidden": [3, 5]})
    );
}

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

fn answered_fetches(release: bool) -> Value {
    super::require_linked_backend();
    let inputs =
        [json!({"mode": "inflight", "release": release, "replies": [full_user(5), full_user(6)]})];
    crate::common::batch("linked-viewmore_released", &inputs)
        .pop()
        .unwrap()
}

#[test]
fn releasing_the_tracker_cancels_cached_data_fetches_in_flight() {
    assert_eq!(answered_fetches(false), json!({"stored": [true, true]}));
    assert_eq!(
        answered_fetches(true),
        json!({"released": true, "stored": [false, false]})
    );
}

#[test]
fn a_lean_core_watch_dropped_without_disposal_is_never_unwatched() {
    super::require_linked_backend();
    let replies = [101_u32, 102].map(|pts| words(&[0x3e11affb, 3, pts, 1]));
    let inputs = [json!({"mode": "abandoned", "replies": replies, "pts": 102})];
    let actual = crate::common::batch("linked-viewmore_released", &inputs)
        .pop()
        .unwrap();
    assert_eq!(
        actual,
        json!({"released": true, "polled": true, "pts": 102})
    );
}
