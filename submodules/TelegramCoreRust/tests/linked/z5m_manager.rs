use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-z5m_manager", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn released_while_busy(answer: Value) -> Vec<Value> {
    run(vec![
        json!(["request", "a", false]),
        json!(["await", 1]),
        json!(["request", "b", true]),
        json!(["awaitWorkerLookup"]),
        json!(["release"]),
        answer,
        json!(["resume"]),
        json!(["settle"]),
        json!(["settle"]),
        json!(["count"]),
        json!(["events"]),
    ])
}

#[test]
fn an_answer_that_is_still_queued_when_the_manager_is_released_reaches_nobody() {
    for answer in [json!(["reply", 0]), json!(["fail", 0])] {
        assert_eq!(released_while_busy(answer), vec![json!(1), json!([])]);
    }
}

#[test]
fn a_result_of_another_type_is_a_verification_error() {
    let trace = run(vec![
        json!(["request", "plain", false]),
        json!(["requestWithInfo", "detailed"]),
        json!(["await", 2]),
        json!(["replyForeign", 0]),
        json!(["awaitEvents", 1]),
        json!(["replyForeign", 1]),
        json!(["awaitEvents", 2]),
        json!(["events"]),
    ]);
    assert_eq!(
        trace,
        vec![json!([
            ["error", "plain", 500, "TL_VERIFICATION_ERROR"],
            ["error", "detailed", 500, "TL_VERIFICATION_ERROR", 7200]
        ])]
    );
}
