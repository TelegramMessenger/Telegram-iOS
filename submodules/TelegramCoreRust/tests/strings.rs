mod common;

use common::invoke;
use serde_json::json;

#[test]
fn plain_and_sparse_plural_entries_emit_literal_wire_bytes() {
    let input = json!({
        "version": 12, "entries": [
            {"key": "a", "value": ""},
            {"key": "p", "few": "2", "other": "x"}
        ]
    });

    let actual = invoke("strings", input);

    assert_eq!(
        actual,
        json!({
            "version": 12, "keys": ["a", "p"], "entries": [
                {"key": "a", "value": ""},
                {"key": "p", "few": "2", "other": "x"}
            ], "wire": {"v": 12, "c": 2, "d": "AAEAAABhAAAAABEBAAAAcAEAAAAyAQAAAHg="}, "equal": true
        })
    );
}

#[test]
fn decoding_legacy_wire_retains_utf8_keys_and_nul_values() {
    let input = json!({"op": "decode", "wire": {"c": 1, "d": "AAQAAADwn5KsAQAAAAA="}});

    let actual = invoke("strings", input);

    assert_eq!(
        actual,
        json!({
            "version": 0, "keys": ["💬"], "entries": [{"key": "💬", "value": "\0"}],
            "wire": {"v": 0, "c": 1, "d": "AAQAAADwn5KsAQAAAAA="}, "equal": true
        })
    );
}

#[test]
fn localization_equality_ignores_signed_version_boundaries() {
    let input = json!({
        "op": "compare", "version": i32::MIN, "otherVersion": i32::MAX,
        "entries": [{"key": "weekday", "value": "Monday"}]
    });

    let actual = invoke("strings", input);

    assert_eq!(actual, json!({"equal": true}));
}

#[test]
fn localization_equality_preserves_empty_optional_plural_forms() {
    let input = json!({
        "op": "compare", "version": 4, "otherVersion": 4,
        "entries": [{"key": "files", "many": "", "other": "%d files"}],
        "otherEntries": [{"key": "files", "other": "%d files"}]
    });

    let actual = invoke("strings", input);

    assert_eq!(actual, json!({"equal": false}));
}
