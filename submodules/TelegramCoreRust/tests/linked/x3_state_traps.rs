use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(&str, &str, u32)]) {
    let mut wrong = Vec::new();
    for (item, file, line) in cases {
        let actual = invoke("linked-x3_state_traps", json!({"item": item}));
        let expected: Value =
            super::expected_trap("x3_state_traps", item, json!({"trap": [file, line, ""]}));
        if actual != expected {
            wrong.push(format!("{item} -> {actual}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

#[test]
fn parsing() {
    check(&[
        (
            "promo_kind",
            "TelegramCore/ManagedProxyInfoUpdates.swift",
            40,
        ),
        (
            "album_without_outgoing_info",
            "TelegramCore/ApplyUpdateMessage.swift",
            575,
        ),
        (
            "first_launch_not_modified",
            "TelegramCore/FetchChatList.swift",
            51,
        ),
    ]);
}

#[test]
fn operation_logs() {
    check(&[
        (
            "clear_secret_history",
            "TelegramCore/ManagedCloudChatRemoveMessagesOperations.swift",
            619,
        ),
        (
            "custom_summary_of_other_peer",
            "TelegramCore/ManagedConsumePersonalMessagesActions.swift",
            413,
        ),
        (
            "contacts_wrong_record",
            "TelegramCore/ContactSyncManager.swift",
            225,
        ),
        (
            "contacts_unreadable_key",
            "TelegramCore/ContactSyncManager.swift",
            232,
        ),
        ("custom_contents_view", "Postbox/Postbox.swift", 5039),
    ]);
}

#[test]
fn discarded_call() {
    check(&[
        (
            "call_accepted",
            "TelegramCore/CallSessionManager.swift",
            1137,
        ),
        ("call_active", "TelegramCore/CallSessionManager.swift", 1269),
        (
            "call_waiting",
            "TelegramCore/CallSessionManager.swift",
            1313,
        ),
    ]);
}
