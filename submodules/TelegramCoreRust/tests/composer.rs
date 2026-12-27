mod common;

use common::{batch, invoke};
use serde_json::json;

const SUITE: &str = "composer";

#[test]
fn utf16_boundaries_keep_the_original_entity_on_both_sides() {
    let inputs = [(0, 1), (1, 2), (3, 1), (1, 0), (3, 0)].map(
        |(at, length)| json!({"blocks":[["body","a🚀b"]],"at":at,"length":length,"insert":["🪐"]}),
    );
    let edited = batch(SUITE, &inputs);
    assert_eq!(
        edited,
        [
            json!(["🪐🚀b", 2, [["body", "+🪐", "=🚀b"]], "++====", true]),
            json!(["a🪐b", 3, [["body", "=a", "+🪐", "=b"]], "=++==", true]),
            json!(["a🚀🪐", 5, [["body", "=a🚀", "+🪐"]], "===+++", true]),
            json!([
                "a🪐🚀b",
                3,
                [["body", "=a", "+🪐", "=🚀b"]],
                "=++====",
                true
            ]),
            json!([
                "a🚀🪐b",
                5,
                [["body", "=a🚀", "+🪐", "=b"]],
                "===++==",
                true
            ]),
        ]
    );
}

#[test]
fn removing_a_separator_keeps_code_language_and_off_axis_order() {
    let setup = json!({"blocks":[["code","ab"],["details","X"],["table","Y"],["body","cd"]],
        "at":2,"length":1,"insert":[]});
    let merged = invoke(SUITE, setup);
    assert_eq!(
        merged,
        json!([
            "abcd",
            2,
            [
                ["rust", "=ab", "=cd"],
                ["details", true, [["body", "=X"]]],
                ["table", "=Y"]
            ],
            "=====",
            true
        ])
    );
}

#[test]
fn split_separators_across_runs_inherit_checklist_and_heading() {
    let setup = json!({"blocks":[["heading","xy"]],"at":1,"length":0,"insert":["a\n","\nb"]});
    let split = invoke(SUITE, setup);
    assert_eq!(
        split,
        json!([
            "xa\n\nby",
            5,
            [
                ["heading", "=x", "+a"],
                ["heading"],
                ["heading", "+b", "=y"]
            ],
            "=++-+==",
            true
        ])
    );
}

#[test]
fn negative_start_preserves_the_original_range_endpoint() {
    let setup = json!({"blocks":[["body","abc"]],"at":-2,"length":3,"insert":["z"]});
    let result = invoke(SUITE, setup);
    assert_eq!(
        result,
        json!(["zbc", 1, [["body", "+z", "=bc"]], "+===", true])
    );
}
