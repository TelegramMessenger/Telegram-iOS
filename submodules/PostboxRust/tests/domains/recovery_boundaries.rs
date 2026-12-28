use super::*;

const PREFERENCES: u32 = 35;
const UNREAD_METADATA: u32 = 10;
const GROUP_STATS_SYNC: u32 = 59;
const ARCHIVE_CLOUD: &str = "0000000100000000";

fn check_open_chain(case: &str, version: u32, seeds: Value, actions: Value, reads: Value) {
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!(["p3mig", "open-chain", version, seeds, actions]),
        reads,
        json!([]),
    );
    check(rows);
}

#[test]
fn rolled_back_v12_upgrade_restores_both_operation_logs() {
    let inspect = json!([
        "inspect",
        [
            [30, "count"],
            [30, "01"],
            [30, "0100"],
            [31, "count"],
            [31, "02"],
            [PREFERENCES, "ff"]
        ]
    ]);
    let original = json!([12, 7777, 2, "", "00ff", 1, "80", "cafe"]);
    check_open_chain(
        "REC-V12-ROLLBACK",
        12,
        json!([
            [30, "01", ""],
            [30, "0100", "00ff"],
            [31, "02", "80"],
            [PREFERENCES, "ff", "cafe"]
        ]),
        json!([inspect, ["uncommitted-upgrade", 12], inspect]),
        json!([original, [12, []], original]),
    );
}

#[test]
fn rolled_back_v24_upgrade_restores_legacy_inclusion_and_marker_absence() {
    let peer_key = "0000000000000033";
    let chat_key = "00000001000000000065000000002a000000000000003301";
    let chat_value = "000000002a00000065000000";
    let root_cloud = "0000000000000000";
    let inspect = json!([
        "inspect",
        [
            [8, peer_key],
            [9, chat_key],
            [UNREAD_METADATA, "08", "exists"],
            [GROUP_STATS_SYNC, "count"],
            [GROUP_STATS_SYNC, ARCHIVE_CLOUD, "exists"],
            [GROUP_STATS_SYNC, root_cloud],
            [PREFERENCES, "24"]
        ]
    ]);
    let original = json!([24, 7777, "0002", chat_value, false, 1, false, "", "00ff"]);
    check_open_chain(
        "REC-V24-ROLLBACK",
        24,
        json!([
            [8, peer_key, "0002"],
            [9, chat_key, chat_value],
            [GROUP_STATS_SYNC, root_cloud, ""],
            [PREFERENCES, "24", "00ff"]
        ]),
        json!([inspect, ["uncommitted-upgrade", 24], inspect]),
        json!([original, [24, []], original]),
    );
}

#[test]
fn writable_non_owner_upgrades_schema_when_plaintext_is_allowed() {
    let inspect = json!([
        "inspect",
        [
            [PREFERENCES, "23"],
            [PREFERENCES, "2300"],
            [PREFERENCES, "2301"],
            [UNREAD_METADATA, "08"],
            [GROUP_STATS_SYNC, ARCHIVE_CLOUD]
        ]
    ]);
    let original = json!([23, 7777, "00ff", "", null, null, null]);
    check_open_chain(
        "REC-NONOWNER-SCHEMA",
        23,
        json!([[PREFERENCES, "23", "00ff"], [PREFERENCES, "2300", ""]]),
        json!([
            ["open", "non-owner", true],
            inspect,
            ["open", "non-owner", false],
            ["tx-get-pref", "23"],
            ["tx-get-pref", "2300"],
            ["tx-put-pref", "2301", "80"],
            ["close"],
            inspect,
            ["open", "reader", false],
            ["tx-get-pref", "2301"],
            ["close"]
        ]),
        json!([
            ["error", []],
            original,
            ["open", []],
            "00ff",
            "",
            true,
            true,
            [25, 7777, "00ff", "", "80", "", ""],
            ["open", []],
            "80",
            true
        ]),
    );
}

#[test]
fn writable_non_owner_keeps_the_open_failure_counter_and_committed_rows() {
    let case = "REC-NONOWNER-FAILURES";
    let mut rows = Vec::new();
    for (op, reads) in [
        (
            json!([
                "storage",
                "binary",
                ["begin"],
                ["set", "01", "00ff"],
                ["set", "0100", ""],
                ["commit"]
            ]),
            json!([]),
        ),
        (
            json!([
                "storage",
                "recovery",
                ["failure", "io"],
                ["failure", "io"],
                ["failure", "permission"]
            ]),
            json!([[false, 1], [false, 2], [false, 2]]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!(["storage", "recovery", ["open", false, false, false]]),
            json!([[true, false, 2]]),
        ),
        (
            json!(["storage", "binary", ["scan", 0]]),
            json!([[["01", "00ff"], ["0100", ""]]]),
        ),
        (
            json!(["storage", "recovery", ["open", false, false, true]]),
            json!([[true, true, 0]]),
        ),
        (
            json!(["storage", "binary", ["scan", 0]]),
            json!([[["01", "00ff"], ["0100", ""]]]),
        ),
    ] {
        push(&mut rows, case, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn each_in_place_upgrade_preserves_the_prior_schema_when_closed_before_commit() {
    for version in [12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 23, 24] {
        let progress = match version {
            18 => json!([0]),
            20 | 22 => json!([0, 10000]),
            _ => json!([]),
        };
        let inspect = json!([
            "inspect",
            [
                [PREFERENCES, "00"],
                [PREFERENCES, "0000"],
                [PREFERENCES, "ff"]
            ]
        ]);
        let original = json!([version, 7777, "", "80ff", null]);
        check_open_chain(
            &format!("REC-INPLACE-{version}"),
            version,
            json!([[PREFERENCES, "00", ""], [PREFERENCES, "0000", "80ff"]]),
            json!([inspect, ["uncommitted-upgrade", version], inspect]),
            json!([original, [version, progress], original]),
        );
    }
}
