use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-z5m_upload", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

#[test]
fn a_flood_wait_for_an_upload_whose_network_is_gone_reports_no_speed_limit() {
    let trace = run(vec![
        json!(["start", 4096]),
        json!(["await", 1]),
        json!(["flood", 0, "FLOOD_PREMIUM_WAIT_5"]),
        json!(["awaitEvents", 1]),
        json!(["events"]),
        json!(["release"]),
        json!(["flood", 0, "FLOOD_PREMIUM_WAIT_5"]),
        json!(["settle"]),
        json!(["events"]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(true),
            json!(["upload"]),
            json!(true),
            json!(true),
            json!([])
        ]
    );
}
