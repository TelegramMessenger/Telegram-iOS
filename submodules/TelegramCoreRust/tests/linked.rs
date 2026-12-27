mod common;

fn require_linked_backend() {
    assert!(
        std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some()
            || std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some(),
        "Set TELEGRAM_CORE_LINKED_BUNDLE or TELEGRAM_CORE_CANDIDATE"
    );
}

use serde_json::Value;
use std::collections::HashSet;
use std::path::Path;

#[test]
fn shared_cases_against_the_complete_module() {
    require_linked_backend();
    let root =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("SwiftTests/TelegramCoreRustTests/Fixtures");
    let mut ids = HashSet::new();
    for suite in ["composer", "reply-record", "secret-state", "suggested-post"] {
        let records = std::fs::read_to_string(root.join(suite).join("cases.jsonl")).unwrap();
        let rows: Vec<Value> = records
            .lines()
            .map(|line| serde_json::from_str(line).unwrap())
            .collect();
        assert!(!rows.is_empty());
        let inputs: Vec<_> = rows.iter().map(|row| row["input"].clone()).collect();
        let observations = common::batch(suite, &inputs);
        for (row, observation) in rows.into_iter().zip(observations) {
            let id = row["id"].as_str().unwrap();
            assert!(ids.insert(id.to_owned()), "duplicate {id}");
            assert_eq!(observation, *row.get("expected").unwrap(), "{id}");
        }
    }
}

#[test]
fn replacing_across_a_collapsed_quote_keeps_the_original_utf16_caret() {
    require_linked_backend();
    let input = serde_json::json!({
        "blocks":[["body","A🪐"],["closed","hidden"]],
        "at":3,"length":2,"insert":["new"]
    });
    let result = common::invoke("composer", input);
    assert_eq!(
        result,
        serde_json::json!([
            "A🪐\n ",
            3,
            [["body", "=A🪐"], ["closed", true, [["body", "=hidden"]]]],
            "====--",
            true
        ])
    );
}
