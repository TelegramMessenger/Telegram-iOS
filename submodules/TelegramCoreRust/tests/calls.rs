mod common;

use common::invoke;
use serde_json::json;

#[test]
fn call_display_peer_cache_writes_order_duplicates_and_full_width_ids() {
    let input = json!({
        "operation": "encode",
        "peerIds": ["9007199254740993", "4294967307", "8589934603", "9007199254740993"],
        "timestamp": 2147483647
    });

    let actual = invoke("calls", input);

    assert_eq!(
        actual,
        json!({"peerIds": ["9007199254740993", "4294967307", "8589934603", "9007199254740993"], "timestamp": 2147483647})
    );
}

#[test]
fn call_display_peer_cache_decodes_adjacent_full_width_ids_in_wire_order() {
    let input = json!({
        "operation": "decode",
        "payload": {"peerIds": ["9007199254740993", "9007199254740992", "17"], "timestamp": -15, "extra": "ignored"}
    });

    let actual = invoke("calls", input);

    assert_eq!(
        actual,
        json!({"peerIds": ["9007199254740993", "9007199254740992", "17"], "timestamp": -15})
    );
}

#[test]
fn call_display_peer_cache_requires_a_timestamp_even_for_an_empty_list() {
    let input = json!({"operation": "decode", "payload": {"peerIds": []}});

    let actual = invoke("calls", input);

    assert_eq!(actual, json!({"rejected": true}));
}

#[test]
fn call_display_peer_cache_rejects_a_non_numeric_element_instead_of_dropping_it() {
    let input = json!({
        "operation": "decode",
        "payload": {"peerIds": ["7", null, "9"], "timestamp": 123}
    });

    let actual = invoke("calls", input);

    assert_eq!(actual, json!({"rejected": true}));
}
