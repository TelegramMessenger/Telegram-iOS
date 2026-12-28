use serde_json::{json, Value};

fn check(cases: Vec<(Value, &str, u32)>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases.iter().map(|case| case.0.clone()).collect();
    let results = super::common::batch("linked-x2_stores_traps", &inputs);
    let expected: Vec<Value> = cases
        .iter()
        .map(|(input, file, line)| {
            super::expected_trap(
                "x2_stores_traps",
                &super::trap_item(input),
                json!({"trap": [format!("TelegramCore/{file}.swift"), line, ""]}),
            )
        })
        .collect();
    assert_eq!(results, expected);
}

#[test]
fn unopenable_account_manager_stores_trap() {
    check(vec![
        (json!({"item": "guardDatabase"}), "AccountManagerImpl", 212),
        (json!({"item": "database"}), "AccountManagerImpl", 234),
        (json!({"item": "stateCorrupt"}), "AccountManagerImpl", 269),
        (json!({"item": "stateMissing"}), "AccountManagerImpl", 286),
        (
            json!({"item": "stateUnencodable"}),
            "AccountManagerImpl",
            528,
        ),
    ]);
}

#[test]
fn impossible_secret_chat_replies_trap() {
    check(vec![
        (
            json!({"item": "dhConfig"}),
            "SecretChatEncryptionConfig",
            31,
        ),
        (
            json!({"item": "rekey", "session": "requesting", "action": "accept", "id": 7}),
            "SecretChatRekeySession",
            114,
        ),
        (
            json!({"item": "rekey", "session": "accepted", "action": "commit", "id": 7}),
            "SecretChatRekeySession",
            132,
        ),
        (
            json!({"item": "rekey", "session": "accepted", "action": "commit", "id": 8}),
            "SecretChatRekeySession",
            135,
        ),
    ]);
}
