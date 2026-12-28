use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(Value, &str, u32, &str)]) {
    let mut wrong = Vec::new();
    for (input, file, line, message) in cases {
        let actual = invoke("linked-x5_sync_traps", input.clone());
        if actual
            != super::expected_trap(
                "x5_sync_traps",
                input["item"].as_str().unwrap(),
                json!({"trap": [file, line, message]}),
            )
        {
            wrong.push(format!("{input} -> {actual}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

#[test]
fn sync() {
    check(&[
        (
            json!({"item": "dialog_folder"}),
            "TelegramCore/ChannelPolling.swift",
            219,
            "",
        ),
        (
            json!({"item": "too_long_community"}),
            "TelegramCore/ChannelPolling.swift",
            674,
            "",
        ),
        (
            json!({"item": "too_long_folder"}),
            "TelegramCore/ChannelPolling.swift",
            674,
            "",
        ),
        (
            json!({"item": "difference_too_long"}),
            "TelegramCore/SyncDifference.swift",
            54,
            "",
        ),
        (
            json!({"item": "snapshot_too_long"}),
            "TelegramCore/SyncSnapshot.swift",
            268,
            "",
        ),
        (
            json!({"item": "resolve_folder"}),
            "TelegramCore/SyncResolve.swift",
            1051,
            "",
        ),
        (
            json!({"item": "reset_incoming_index"}),
            "TelegramCore/StateReplay+ReadStates.swift",
            95,
            "",
        ),
        (
            json!({"item": "enqueue_ephemeral"}),
            "TelegramCore/EnqueueMessage.swift",
            1066,
            "Ephemeral outgoing messages must be routed before normal enqueue",
        ),
        (
            json!({"item": "enqueue_reply_ephemeral"}),
            "TelegramCore/EnqueueMessage.swift",
            1070,
            "Normal outgoing messages must not reply to EphemeralLocal",
        ),
        (
            json!({"item": "enqueue_forward_ephemeral"}),
            "TelegramCore/EnqueueMessage.swift",
            1074,
            "Ephemeral outgoing forwards are not supported",
        ),
    ]);
}

#[test]
fn thread_reply_crashes_in_api_serialization() {
    for item in ["standalone_text", "standalone_media"] {
        let out = invoke("linked-x5_sync_traps", json!({"item": item}));
        assert_eq!(
            out,
            super::expected_trap(
                "x5_sync_traps",
                item,
                json!({"trap": [null, null, "TelegramApi: inputReplyToMessage.pollOption has its flag bit set but no value"]})
            )
        );
    }
}
