use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

#[test]
fn synchronize_peer_read_state_retries_non_secret_peer_and_skips_local_namespace() {
    super::require_linked_backend();
    let inputs = vec![
        json!({ "kind": "secretNonSecretPeerRetry" }),
        json!({ "kind": "pushOtherNamespaceOnly" }),
    ];
    let expected = vec![
        json!({ "succeeded": false }),
        json!({ "succeeded": true, "readRequests": 0 }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_read_state", &inputs),
        expected
    );
}

#[test]
fn consume_and_tag_summary_managers_clear_mismatched_actions_and_dispose_in_flight() {
    super::require_linked_backend();
    let empty_messages = words(&[
        0x1d73e7ea, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0,
    ]);
    let inputs = vec![
        json!({ "kind": "consumeMismatchedActions" }),
        json!({ "kind": "disposeInFlightTagSummary", "searchReply": empty_messages }),
    ];
    let expected = vec![
        json!({ "cleared": [true, true] }),
        json!({ "sentCount": 1 }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_read_state", &inputs),
        expected
    );
}
