mod common;
#[path = "../../TelegramCoreRust/tests/common/spans.rs"]
mod spans;

use serde_json::Value;

#[test]
fn classification_uses_natural_numbers_beyond_machine_width() {
    let actual = common::run(
        "Sequence",
        &[
            "18446744073709551615,false,18446744073709551616,1",
            "18446744073709551615,true,18446744073709551616,1",
            "18446744073709551616,true,18446744073709551616,1",
        ],
    );
    assert_eq!(actual, ["apply", "gap", "alreadyApplied"]);
}

#[test]
fn telegram_core_span_expectations_hold_on_the_shared_natural_number_domain() {
    let cases = include_str!(
        "../../TelegramCoreRust/SwiftTests/TelegramCoreRustTests/Fixtures/sequence/cases.jsonl"
    );
    let mut inputs = vec![];
    let mut expected = vec![];
    for line in cases.lines() {
        let row: Value = serde_json::from_str(line).unwrap();
        let cursor = row["input"]["local"].as_i64().unwrap();
        let end = row["expected"]["end"].as_i64().unwrap();
        let count = row["expected"]["count"].as_i64().unwrap();
        if cursor < 0 || end < 0 || count < 0 {
            continue;
        }
        let hole = row["input"]["afterHole"].as_bool().unwrap();
        inputs.push(format!("{cursor},{hole},{end},{count}"));
        expected.push(
            row["expected"]["classification"]
                .as_str()
                .unwrap()
                .to_owned(),
        );
    }
    assert!(!inputs.is_empty());
    let actual = common::run(
        "Sequence",
        &inputs.iter().map(String::as_str).collect::<Vec<_>>(),
    );
    assert_eq!(actual, expected);
}

#[test]
fn span_table_covers_all_small_cursors_counts_endpoints_and_hole_flags() {
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for (cursor, hole, end, count, outcome) in spans::cases() {
        inputs.push(format!("{cursor},{hole},{end},{count}"));
        expected.push(outcome);
    }
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("Sequence", &args);
    assert_eq!(actual.len(), 300);
    for ((input, result), wanted) in args.iter().zip(actual).zip(expected) {
        assert_eq!(result, wanted, "input {input}");
    }
}
