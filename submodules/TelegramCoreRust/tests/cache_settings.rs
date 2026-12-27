mod common;

use common::invoke;
use serde_json::json;

#[test]
fn valid_legacy_cache_limit_precedes_current_limit_even_at_zero() {
    let input = json!({"operation": "global", "stored": {"dt": false, "dl": 0, "sizeLimit": 64}});
    let actual = invoke("cache-settings", input);
    assert_eq!(
        actual,
        json!({
            "dt": 2147483647,
            "dl": 0,
            "categoryStorageTimeoutJson": [
                {"key": "channels", "value": 604800},
                {"key": "groups", "value": 2678400},
                {"key": "privateChats", "value": 2147483647},
                {"key": "stories", "value": 172800}
            ]
        })
    );
}

#[test]
fn cache_category_update_retains_decoded_and_default_sibling_values() {
    let input = json!({
        "operation": "global",
        "stored": {"dt": 120, "sizeLimit": 7},
        "payload": [{"key": "groups", "value": 30}, {"key": "groups", "value": 45}],
        "update": {"categories": {"stories": 0}}
    });
    let actual = invoke("cache-settings", input);
    assert_eq!(
        actual,
        json!({
            "dt": 120,
            "dl": 7,
            "categoryStorageTimeoutJson": [
                {"key": "channels", "value": 604800},
                {"key": "groups", "value": 45},
                {"key": "privateChats", "value": 2147483647},
                {"key": "stories", "value": 0}
            ]
        })
    );
}

#[test]
fn account_cache_append_preserves_wide_peer_ids_and_duplicate_order() {
    let input = json!({
        "operation": "account",
        "payload": [{"peer": "9007199254740993", "value": 8}],
        "append": [{"peer": "3", "value": 17}, {"peer": "9007199254740993", "value": 0}]
    });
    let actual = invoke("cache-settings", input);
    assert_eq!(
        actual,
        json!({
            "peerStorageTimeoutExceptionsJson": [
                {"peer": "9007199254740993", "value": 8},
                {"peer": "3", "value": 17},
                {"peer": "9007199254740993", "value": 0}
            ]
        })
    );
}

#[test]
fn account_cache_recovers_from_corrupt_inner_list_before_appending() {
    let input = json!({
        "operation": "account",
        "payload": [{"peer": "3", "value": 10}, {"peer": "8", "value": 2147483648_i64}],
        "append": [{"peer": "16", "value": 22}]
    });
    let actual = invoke("cache-settings", input);
    assert_eq!(
        actual,
        json!({"peerStorageTimeoutExceptionsJson": [{"peer": "16", "value": 22}]})
    );
}
