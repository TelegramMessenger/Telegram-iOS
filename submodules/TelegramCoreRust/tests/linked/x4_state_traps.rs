use serde_json::{json, Value};

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut result = [word(0x1cb5c415), word(items.len() as u32)].concat();
    for item in items {
        result.extend_from_slice(item);
    }
    result
}

fn layer8_message() -> Vec<u8> {
    [
        word(0x1f814f1f),
        word(7),
        word(0),
        word(0),
        word(0),
        word(0x089f5c4a),
    ]
    .concat()
}

fn dialogs_with_one_chat() -> Vec<u8> {
    let dialog = [
        word(0xfc89f7f3),
        word(0),
        word(0x59511722),
        word(4000),
        word(0),
        word(0),
        word(0),
        word(0),
        word(0),
        word(0),
        word(0),
        word(0),
        word(0x99622c0c),
        word(0),
    ]
    .concat();
    [
        word(0xa749f3e5),
        word(0),
        vector(&[dialog]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(1),
        word(0),
        word(2),
        word(0),
        word(0),
    ]
    .concat()
}

#[test]
fn state_invariants_trap() {
    super::require_linked_backend();
    let cases: Vec<(Value, &str, u32, &str)> = vec![
        (
            json!({"case":"packs"}),
            "SynchronizeInstalledStickerPacksOperation",
            48,
            "",
        ),
        (
            json!({"case":"featured"}),
            "SynchronizeInstalledStickerPacksOperation",
            181,
            "",
        ),
        (
            json!({"case":"encrypted_foreign"}),
            "ProcessSecretChatIncomingEncryptedOperations",
            135,
            "",
        ),
        (
            json!({"case":"decrypted_foreign"}),
            "ProcessSecretChatIncomingDecryptedOperations",
            367,
            "",
        ),
        (
            json!({"case":"decrypted_missing"}),
            "ProcessSecretChatIncomingDecryptedOperations",
            399,
            "",
        ),
        (
            json!({"case":"hole_after_top","body":layer8_message()}),
            "ProcessSecretChatIncomingDecryptedOperations",
            216,
            "",
        ),
        (
            json!({"case":"hole_from_start","body":layer8_message()}),
            "ProcessSecretChatIncomingDecryptedOperations",
            230,
            "",
        ),
        (
            json!({"case":"unknown_space"}),
            "ProvedHistoryWrites",
            90,
            "a proved history write names SyncCoreSpace(thread: 0, tag: 0, custom: 1), neither its own space SyncCoreSpace(thread: 0, tag: 0, custom: 0) nor a space without a custom tag",
        ),
        (json!({"case":"reset_chat"}), "ResetState", 508, ""),
        (json!({"case":"reset_group"}), "ResetState", 516, ""),
        (
            json!({"case":"group_stats","body":dialogs_with_one_chat()}),
            "ManagedSynchronizeGroupMessageStats",
            149,
            "",
        ),
        (
            json!({"case":"forward_content"}),
            "PendingMessageManager",
            1351,
            "",
        ),
        (
            json!({"case":"forward_sources"}),
            "PendingMessageManager",
            1406,
            "",
        ),
        (
            json!({"case":"forward_source_missing"}),
            "PendingMessageManager",
            1413,
            "",
        ),
        (
            json!({"case":"forward_destination_missing"}),
            "PendingMessageManager",
            1626,
            "",
        ),
    ];
    let inputs: Vec<Value> = cases.iter().map(|case| case.0.clone()).collect();
    let observed = crate::common::batch("linked-x4_state_traps", &inputs);
    for ((input, file, line, message), actual) in cases.iter().zip(&observed) {
        assert_eq!(
            actual,
            &super::expected_trap(
                "x4_state_traps",
                input["case"].as_str().unwrap(),
                json!({"trap":[format!("TelegramCore/{file}.swift"), line, message]})
            ),
            "{}",
            input["case"]
        );
    }
    assert_eq!(observed.len(), cases.len());
}
