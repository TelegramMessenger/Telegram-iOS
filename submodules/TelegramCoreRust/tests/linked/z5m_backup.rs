use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-z5m_backup", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn asked(record: &str) -> Value {
    json!([["database", 1], ["fetch", record]])
}

#[test]
fn icloud_backup_addresses_are_looked_up_by_the_first_phone_digit() {
    let trace = run(vec![
        json!(["discover", false, "79991234567"]),
        json!(["settle"]),
        json!(["events"]),
        json!(["discover", true, "79991234567"]),
        json!(["awaitCloud", 2]),
        json!(["settle"]),
        json!(["events"]),
        json!(["discover", true, null]),
        json!(["awaitCloud", 4]),
        json!(["settle"]),
        json!(["events"]),
    ]);
    let expected = if trace[0] == json!(true) {
        vec![
            json!(true),
            json!([]),
            asked("emergency-datacenter-7"),
            asked("emergency-datacenter-"),
        ]
    } else {
        vec![json!(false), json!([]), json!([]), json!([])]
    };
    assert_eq!(trace, expected);
}
