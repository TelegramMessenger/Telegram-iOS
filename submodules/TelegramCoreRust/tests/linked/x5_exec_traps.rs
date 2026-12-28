use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(Value, &str, u32, &str)]) {
    let mut wrong = Vec::new();
    for (input, file, line, message) in cases {
        let actual = invoke("linked-x5_exec_traps", input.clone());
        if actual
            != super::expected_trap(
                "x5_exec_traps",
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
fn executors() {
    check(&[
        (json!({"item": "events"}), "TelegramCore/SyncCoreHost.swift", 2596, "an event handle that is not a SyncCoreEventsBox"),
        (json!({"item": "events", "single": true}), "TelegramCore/SyncCoreHost2.swift", 2337, "an event handle that is not a SyncCoreEventsBox"),
        (json!({"item": "batch_no_state"}), "TelegramCore/SyncCoreExecutors.swift", 257, "a batch plan guarded by no state"),
        (json!({"item": "first_launch"}), "TelegramCore/SyncCoreExecutors.swift", 537, "a first launch's commit without its batch's page"),
        (json!({"item": "audit_account"}), "TelegramCore/SyncCoreExecutors.swift", 808, "SyncCoreHost: the commit stored Optional((pts: 10, qts: 1, seq: 1, date: 101)), the core planned (pts: 999, qts: 1, seq: 1, date: 100)"),
        (json!({"item": "channel_no_answer"}), "TelegramCore/SyncCoreChannelExecutors.swift", 456, "a channel plan without its answer"),
        (json!({"item": "audit_channel"}), "TelegramCore/SyncCoreChannelExecutors.swift", 619, "SyncCoreHost: channel 2:Id(rawValue: 710) stored Optional((pts: 5, invalidatedPts: nil, synchronizedUntilMessageId: nil), the core planned SyncCoreChannelState(pts: 999, invalidated: nil)"),
        (json!({"item": "counters"}), "TelegramCore/SyncCoreCounterExecutors.swift", 171, "a counters answer that is not a SyncCoreCountersAnswerBox"),
        (json!({"item": "read_state"}), "TelegramCore/SyncCoreReadStateExecutors.swift", 386, "a read-state answer that is not a SyncCoreReadStateAnswerBox"),
        (json!({"item": "refs"}), "TelegramCore/SyncCoreRefs.swift", 481, "a follow-up answer that is not a SyncCoreRefsAnswerBox"),
    ]);
}
