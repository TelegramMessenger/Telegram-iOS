use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(Value, &str, u32, &str)]) {
    let mut wrong = Vec::new();
    for (input, file, line, message) in cases {
        let actual = invoke("linked-x5_pure_traps", input.clone());
        if actual
            != super::expected_trap(
                "x5_pure_traps",
                &super::trap_item(input),
                json!({"trap": [file, line, message]}),
            )
        {
            wrong.push(format!("{input} -> {actual}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

#[test]
fn queue_and_values() {
    check(&[
        (
            json!({"item": "barrier_not_last"}),
            "TelegramCore/StateOperationQueue.swift",
            223,
            "",
        ),
        (
            json!({"item": "pop_batch"}),
            "TelegramCore/StateOperationQueue.swift",
            297,
            "",
        ),
        (
            json!({"item": "pop_gap"}),
            "TelegramCore/StateOperationQueue.swift",
            307,
            "",
        ),
        (
            json!({"item": "pop_process"}),
            "TelegramCore/StateOperationQueue.swift",
            316,
            "",
        ),
        (
            json!({"item": "pop_custom"}),
            "TelegramCore/StateOperationQueue.swift",
            325,
            "",
        ),
        (
            json!({"item": "pop_events"}),
            "TelegramCore/StateOperationQueue.swift",
            334,
            "",
        ),
        (
            json!({"item": "pop_barrier"}),
            "TelegramCore/StateOperationQueue.swift",
            346,
            "",
        ),
        (
            json!({"item": "pop_replay"}),
            "TelegramCore/StateOperationQueue.swift",
            355,
            "",
        ),
        (
            json!({"item": "fetch_no_part"}),
            "TelegramCore/FetchV2.swift",
            43,
            "",
        ),
        (
            json!({"item": "keychain_dictionary"}),
            "TelegramCore/Network.swift",
            1536,
            "Unexpected keychain entry type",
        ),
        (
            json!({"item": "keychain_number"}),
            "TelegramCore/Network.swift",
            1551,
            "Unexpected keychain entry type",
        ),
        (
            json!({"item": "ephemeral_filter"}),
            "TelegramCore/EnqueueMessage.swift",
            373,
            "EphemeralOutgoingMessageAttribute must be routed before normal outgoing enqueue",
        ),
    ]);
}

#[test]
fn hosts() {
    check(&[
        (
            json!({"item": "page_committed"}),
            "TelegramCore/SyncCoreHosting.swift",
            109,
            "a host that does not observe pages was handed one",
        ),
        (
            json!({"item": "prebuilt"}),
            "TelegramCore/SyncCoreHost.swift",
            2341,
            "replayPrebuilt without a prebuilt state",
        ),
        (
            json!({"item": "custom"}),
            "TelegramCore/SyncCoreHost.swift",
            2411,
            "runCustom for an unknown custom operation 41",
        ),
        (
            json!({"item": "prebuilt", "single": true}),
            "TelegramCore/SyncCoreHost2.swift",
            2168,
            "replayPrebuilt without a prebuilt state",
        ),
        (
            json!({"item": "custom", "single": true}),
            "TelegramCore/SyncCoreHost2.swift",
            2207,
            "runCustom for an unknown custom operation 41",
        ),
    ]);
}
