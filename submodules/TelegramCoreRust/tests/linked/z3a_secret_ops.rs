use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

#[test]
fn managed_secret_chat_outgoing_handles_non_secret_entry_no_entities_and_missing_entry() {
    super::require_linked_backend();
    let sent_reply = words(&[0x560f8935, 500]);
    let inputs = vec![
        json!({ "kind": "nonSecretOpEntry" }),
        json!({ "kind": "sendNoEntitiesAcrossLayers", "sentReply": sent_reply }),
        json!({ "kind": "missingEntryOnMarkCompleted", "sentReply": sent_reply }),
    ];
    let expected = vec![
        json!({ "sentCount": 0 }),
        json!({ "sentCount": 3 }),
        json!({ "sentCount": 1 }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_secret_ops", &inputs),
        expected
    );
}

#[test]
fn a_declined_standalone_secret_message_drops_its_operation_and_stores_nothing() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(
            "linked-z3a_secret_ops",
            &[json!({ "kind": "declinedStandaloneMessage" })]
        ),
        vec![json!({ "sentCount": 1, "operations": 0, "stored": false })]
    );
}
