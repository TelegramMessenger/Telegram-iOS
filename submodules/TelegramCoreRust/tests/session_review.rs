mod common;

use common::invoke;
use serde_json::json;

#[test]
fn review_codec_preserves_unicode_and_ids_beyond_double_precision() {
    let input = json!({
        "operation": "codec",
        "stored": r#"{"id":-9007199254740995,"device":"端末 ✨","location":"Montréal","timestamp":37}"#
    });
    let actual = invoke("session-review", input);
    let review = json!({"id": "-9007199254740995", "device": "端末 ✨", "location": "Montréal", "timestamp": 37});
    assert_eq!(
        actual,
        json!({"accepted": true, "value": review.clone(), "encoded": review})
    );
}

#[test]
fn deletion_encodes_signed_hash_and_retains_duplicate_operations() {
    let input = json!({"operation": "remove", "ids": ["-2", "256", "-2"]});
    let actual = invoke("session-review", input);
    assert_eq!(
        actual,
        json!({
            "reads": [], "emissions": 0,
            "removed": [
                {"collection": 25, "key": [254, 255, 255, 255, 255, 255, 255, 255]},
                {"collection": 25, "key": [0, 1, 0, 0, 0, 0, 0, 0]},
                {"collection": 25, "key": [254, 255, 255, 255, 255, 255, 255, 255]}
            ]
        })
    );
}

#[test]
fn cleanup_rounds_config_and_uses_stored_key_for_expired_reviews() {
    let input = json!({
        "operation": "cleanup", "now": 200.5,
        "configuration": {"authorization_autoconfirm_period": 3.5},
        "items": [
            {"key": [8, 2], "stored": r#"{"id":700,"device":"A","location":"X","timestamp":197}"#},
            {"key": [6, 1], "stored": "unreadable"},
            {"key": [1, 4], "stored": r#"{"id":701,"device":"B","location":"Y","timestamp":196}"#}
        ]
    });
    let actual = invoke("session-review", input);
    assert_eq!(
        actual,
        json!({
            "reads": [25], "emissions": 0,
            "removed": [{"collection": 25, "key": [6, 1]}, {"collection": 25, "key": [1, 4]}]
        })
    );
}

#[test]
fn session_view_preserves_storage_order_after_skipping_bad_items() {
    let input = json!({
        "operation": "view",
        "items": [
            {"key": [1], "stored": r#"{"id":32,"device":"Notebook","location":"Dubai","timestamp":8}"#},
            {"key": [2], "stored": r#"{"id":33,"device":"Mobile","timestamp":9}"#},
            {"key": [3], "stored": r#"{"id":34,"device":"Tablet","location":"Oslo","timestamp":11}"#}
        ]
    });
    let actual = invoke("session-review", input);
    assert_eq!(
        actual,
        json!({
            "subscriptions": [25],
            "reviews": [
                {"id": "32", "device": "Notebook", "location": "Dubai", "timestamp": 8},
                {"id": "34", "device": "Tablet", "location": "Oslo", "timestamp": 11}
            ]
        })
    );
}

#[test]
fn rejected_confirmation_keeps_permission_fields_absent_and_completes_without_values() {
    let input = json!({"operation": "confirm", "id": "-9007199254740997", "reply": "error"});
    let actual = invoke("session-review", input);
    assert_eq!(
        actual,
        json!({
            "requests": [{"flags": 8, "hash": "-9007199254740997", "encryptedRequestsDisabled": null, "callRequestsDisabled": null}],
            "emissions": 0
        })
    );
}
