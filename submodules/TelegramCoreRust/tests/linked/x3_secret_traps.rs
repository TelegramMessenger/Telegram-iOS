use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(&str, &str, u32)]) {
    let mut wrong = Vec::new();
    for (item, file, line) in cases {
        let actual = invoke("linked-x3_secret_traps", json!({"item": item}));
        let expected: Value =
            super::expected_trap("x3_secret_traps", item, json!({"trap": [file, line, ""]}));
        if actual != expected {
            wrong.push(format!("{item} -> {actual}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

#[test]
fn handshake() {
    check(&[
        (
            "unsafe_ga",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            215,
        ),
        (
            "accept_without_state",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            289,
        ),
    ]);
}

#[test]
fn missing_sequence_info() {
    check(&[
        (
            "layer46",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            408,
        ),
        (
            "layer73",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            428,
        ),
        (
            "layer101",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            448,
        ),
        (
            "layer144",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            468,
        ),
    ]);
}

#[test]
fn empty_replacement() {
    check(&[
        (
            "missing_message_terminated",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            1720,
        ),
        (
            "replaced_entry",
            "TelegramCore/ManagedSecretChatOutgoingOperations.swift",
            1715,
        ),
    ]);
}
