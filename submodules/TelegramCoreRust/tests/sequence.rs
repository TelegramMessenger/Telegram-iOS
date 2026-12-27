mod common;
#[path = "common/spans.rs"]
mod spans;

use serde_json::json;

#[test]
fn classification_matches_the_shared_table_for_all_300_small_spans() {
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for (local, hole, end, count, outcome) in spans::cases() {
        inputs.push(json!({"local":local, "afterHole":hole, "end":end, "count":count}));
        expected.push(json!({"end":end, "count":count, "classification":outcome}));
    }
    let actual = common::batch("sequence", &inputs);
    assert_eq!(actual.len(), 300);
    for ((input, result), wanted) in inputs.iter().zip(actual).zip(expected) {
        assert_eq!(result, wanted, "input {input}");
    }
}

#[test]
fn signed_combined_span_can_cross_zero_from_a_negative_cursor() {
    let input = json!({"local":-2, "afterHole":false, "seqStart":-1, "seq":1});
    let actual = common::invoke("sequence", input);
    assert_eq!(actual, json!({"end":1,"count":3,"classification":"apply"}));
}
