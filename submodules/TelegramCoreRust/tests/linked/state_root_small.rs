use serde_json::{json, Value};

fn run(steps: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-state_root_small", &[json!({"steps": steps})])
        .pop()
        .unwrap()
}

#[test]
fn a_split_test_event_is_logged_with_its_bucket_only_where_legacy_events_are_allowed() {
    let got = run(json!([
        ["split", "bucketed_event", "b1"],
        ["split", "unbucketed_event", null],
    ]));
    let logged = if super::reference_platform() == "macos" {
        json!([])
    } else {
        json!([["bucketed_event", "b1", 1]])
    };
    assert_eq!(got, json!({"trace": [logged, []], "dismissals": 0}));
}

#[test]
fn dismissing_a_suggestion_of_a_channel_without_an_access_hash_never_completes() {
    let got = run(json!([["dismiss", 77]]));
    assert_eq!(got, json!({"trace": [false], "dismissals": 0}));
}
