use serde_json::{json, Value};

const ROUND_TRIP: u32 = 3000;

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch(
        "linked-z5m_shaped",
        &[json!({"profile": format!("1000000000000,{ROUND_TRIP}"), "actions": actions})],
    );
    out[0].as_array().unwrap().clone()
}

fn request(name: &str) -> Value {
    json!(["request", name, ROUND_TRIP - 100])
}

#[test]
fn a_debug_network_profile_holds_answers_until_the_slow_link_would_have_delivered_them() {
    let trace = run(vec![
        request("held"),
        request("dropped"),
        json!(["await", 2]),
        json!(["reply", 0]),
        json!(["reply", 1]),
        json!(["dispose", "dropped"]),
        json!(["serverDelay", 300]),
        json!(["events"]),
        json!(["awaitEvents", 2]),
        json!(["events"]),
        request("late"),
        json!(["await", 3]),
        json!(["serverDelay", ROUND_TRIP + 300]),
        json!(["events"]),
        json!(["reply", 2]),
        json!(["awaitEvents", 4]),
        json!(["events"]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(true),
            json!([["log", "profile=1000000000000,3000 on"]]),
            json!([["value", "held", true, true]]),
            json!([]),
            json!([
                ["log", "profile=1000000000000,3000 responses=3 bytes=12"],
                ["value", "late", true, true]
            ])
        ]
    );
}
