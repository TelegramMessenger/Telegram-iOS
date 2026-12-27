use super::*;

fn purge_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn purge_unreadable_preserves_plain_current_hidden_and_nested_files() {
    purge_case(
        "purge-unreadable",
        vec![(
            json!([
                "purge",
                "scan",
                ["scan", 1000, true, false],
                ["key", 1],
                ["write", "old", "aabbcc"],
                ["write", ".hidden", "ff"],
                ["plain", "sub", null, 0],
                ["write", "sub/old", "01"],
                ["key", 2],
                ["write", "new", "1234"],
                ["plain", "plain", "00112233445566778899", 0],
                ["read", "old"],
                ["scan", 1000, true, false],
                ["marker"],
                ["exists", "old"],
                ["exists", ".hidden"],
                ["exists", "sub/old"],
                ["read", "new"],
                ["read", "plain"],
                ["scan", 1001, true, false],
                ["marker"],
                ["scan", 1002, false, false],
                ["marker"]
            ]),
            json!([
                0,
                true,
                true,
                true,
                true,
                null,
                1,
                998,
                false,
                true,
                true,
                "1234",
                "00112233445566778899",
                0,
                999,
                0,
                null
            ]),
        )],
    );
}

#[test]
fn purge_scan_watermark_skips_unchanged_files_and_recovers_after_clock_rollback() {
    let future = 4_000_000_000_i64;
    purge_case(
        "purge-watermark",
        vec![
            (
                json!([
                    "purge",
                    "scan",
                    ["key", 1],
                    ["write", "old", "ff"],
                    ["key", 2],
                    ["scan", future, true, false],
                    ["marker"],
                    ["key", 1],
                    ["write", "later", "01"],
                    ["key", 2],
                    ["scan", future, true, false],
                    ["exists", "later"],
                    ["scan", 1000, true, false],
                    ["exists", "later"],
                    ["marker"]
                ]),
                json!([true, 1, future - 2, true, 0, true, 1, false, 998]),
            ),
            (
                json!([
                    "purge",
                    "scan",
                    ["key", 2],
                    ["scan", future, true, false],
                    ["key", 1],
                    ["write", "another", "aa"],
                    ["key", 2],
                    ["scan", future, true, true],
                    ["exists", "another"]
                ]),
                json!([0, true, 1, false]),
            ),
        ],
    );
}

#[test]
fn purge_scratch_cleanup_requires_configuration_and_respects_cutoff() {
    let files = [
        "a.mbtmp",
        "cache/b.mbcopy",
        "short-cache/c.mbrotate",
        "d.mbtmp",
        "e.mbtmp",
        "dir.mbcopy",
        "keep.mbtmp.more",
        "other",
    ];
    purge_case(
        "purge-scratch",
        vec![(
            json!([
                "purge",
                "scratch",
                [
                    "seed",
                    [
                        ["a.mbtmp", "00", -4],
                        ["cache/b.mbcopy", "", -3],
                        ["short-cache/c.mbrotate", "aa", -2],
                        ["d.mbtmp", "", 0],
                        ["e.mbtmp", "", 1],
                        ["dir.mbcopy", null, -3],
                        ["keep.mbtmp.more", "", -4],
                        ["other", "", -4]
                    ]
                ],
                ["scratch"],
                ["exist", files],
                ["seed", [[".encryption-configured", "", 0]]],
                ["scratch"],
                ["exist", files],
                ["scratch"],
                ["exist", files]
            ]),
            json!([false, files, true, &files[3..], true, &files[3..]]),
        )],
    );
}

#[test]
fn purge_stale_partial_predicates_and_resource_holds() {
    let candidates = [
        "empty_partial",
        "empty_partial.meta",
        "orphan_partial.meta",
        "alone_partial",
        "keep_partial",
        "linked_partial",
        "linked",
        "nonempty_partial",
        "new_partial",
        "touch_partial",
        "touch_partial.meta",
        "dir_partial",
        "cache/c_partial",
        "_partial",
        "recent_partial.meta",
        "empty",
    ];
    purge_case(
        "purge-partials",
        vec![(
            json!([
                "purge",
                "files",
                [
                    "seed",
                    [
                        ["empty_partial", "", -5],
                        ["empty_partial.meta", "ffaabb", -6],
                        ["empty", "fe", -5],
                        ["orphan_partial.meta", "00", -6],
                        ["alone_partial", "", -1],
                        ["keep_partial", "", -1],
                        ["linked_partial", "", -4],
                        ["nonempty_partial", "ff", -2],
                        ["new_partial", "", 0],
                        ["touch_partial", "", -4],
                        ["touch_partial.meta", "00", 0],
                        ["dir_partial", null, -3],
                        ["cache/c_partial", "", -2],
                        ["_partial", "", -3],
                        ["recent_partial.meta", "", 1]
                    ]
                ],
                ["link", "linked_partial", "linked"],
                ["keep", "keep"],
                ["clean"],
                ["exist", candidates],
                ["release", "keep"],
                ["clean"],
                ["exist", candidates],
                ["clean"]
            ]),
            json!([3, &candidates[4..], 1, &candidates[5..], 0]),
        )],
    );
}

#[test]
fn purge_stale_sweep_crosses_batch_boundaries() {
    let files: Vec<_> = (0..137).map(|n| format!("batch{n}_partial")).collect();
    let seed: Vec<_> = files.iter().map(|name| json!([name, "", -1])).collect();
    purge_case(
        "purge-batch",
        vec![(
            json!([
                "purge",
                "files",
                ["seed", seed],
                ["clean"],
                ["exist", files],
                ["clean"]
            ]),
            json!([137, [], 0]),
        )],
    );
}

#[test]
fn purge_remove_cache_reports_progress_skips_live_resources_and_force_overrides() {
    let names = [
        "free",
        "free_partial",
        "free_partial.meta",
        "held",
        "active_partial",
        "cache/free:x",
    ];
    purge_case(
        "purge-progress",
        vec![(
            json!([
                "purge",
                "files",
                [
                    "seed",
                    [
                        ["free", "a1", 1],
                        ["free_partial", "a2", 1],
                        ["free_partial.meta", "a3", 1],
                        ["held", "01", 1],
                        ["active_partial", "", 1],
                        ["cache/free:x", "00", 1]
                    ]
                ],
                ["keep", "held"],
                ["open", "active"],
                ["remove", [], false],
                ["remove", ["free", "held", "active", "missing"], false],
                ["exist", names],
                ["remove", ["held", "active"], true],
                ["exist", names]
            ]),
            json!([
                [1],
                [0.25, 0.5, 0.75, 1, 1],
                &names[3..],
                [0.5, 1, 1],
                ["cache/free:x"]
            ]),
        )],
    );
}

#[test]
fn purge_resume_invalidates_queued_writers_and_preserves_unrelated_writes() {
    purge_case(
        "purge-generation",
        vec![
            (
                json!([
                    "purge",
                    "queue",
                    ["write", 1, "aa", false],
                    ["cache", 1, "bb"],
                    ["suspend", 1],
                    ["resume", 1],
                    ["write", 2, "cc", false],
                    ["cache", 2, "dd"]
                ]),
                json!([[false, true]]),
            ),
            (
                json!([
                    "purge",
                    "files",
                    ["read", "queued-1"],
                    ["read", "cache/queued-1:p"],
                    ["read", "queued-2"],
                    ["read", "cache/queued-2:p"]
                ]),
                json!([null, null, "cc", "dd"]),
            ),
            (
                json!([
                    "purge",
                    "queue",
                    ["purge", 2],
                    ["resume", 2],
                    ["write", 2, "1234", true],
                    ["cache", 2, "5678"]
                ]),
                json!([[true]]),
            ),
            (
                json!([
                    "purge",
                    "files",
                    ["read", "queued-2"],
                    ["read", "cache/queued-2:p"]
                ]),
                json!(["1234", "5678"]),
            ),
        ],
    );
}

#[test]
fn purge_journal_preserves_live_instances_and_recovers_readable_legacy_rows() {
    let rows = "[\"old\"]\ninvalid\n[\"older\",0,\"instance\"]\n[]\n[\"unknown\",false]\n";
    let fixture: String = rows.bytes().map(|b| format!("{b:02x}")).collect();
    purge_case(
        "purge-journal",
        vec![(
            json!([
                "purge",
                "journal",
                ["fixture", fixture],
                ["abandoned"],
                ["add", ["live", "live"]],
                ["abandoned"],
                ["remove", ["old", "older", "live"], false],
                ["abandoned"],
                ["remove", ["old", "older", "live"], true],
                ["exists"],
                ["abandoned"],
                ["close"],
                ["abandoned"],
                ["remove", ["live"], true],
                ["exists"],
                ["fixture", "fffe"],
                ["abandoned"],
                ["exists"]
            ]),
            json!([
                ["old", "older"],
                ["old", "older"],
                ["old", "older"],
                true,
                [],
                ["live"],
                false,
                [],
                false
            ]),
        )],
    );
}

#[test]
fn purge_startup_reclaims_abandoned_resources_and_exact_derivatives() {
    let names = [
        "vault.7",
        "vault.7_partial",
        "vault.7_partial.meta",
        "vault.7.mp4",
        "cache/vault.7:small",
        "short-cache/vault.7_partial:large",
        "item:3",
        "cache/item:3:large:2",
        "vault.70",
        "vault.7.suffix-too-long",
        "vault.7.extra.jpg",
        "cache/vault.70:small",
        "cache/item:30:large",
        "ordinary",
    ];
    let seed: Vec<_> = names.iter().map(|name| json!([name, "ff", 1])).collect();
    purge_case(
        "purge-startup",
        vec![
            (
                json!([
                    "purge",
                    "files",
                    ["seed", seed],
                    ["track", "vault.7"],
                    ["track", "item:3"],
                    ["exist", names]
                ]),
                json!([names]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["purge", "files", ["startup"], ["exist", names]]),
                json!([[], &names[8..]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["purge", "files", ["startup"], ["exist", names]]),
                json!([[], &names[8..]]),
            ),
        ],
    );
}

#[test]
fn scheduled_cleanup_removes_stale_empty_partial_but_keeps_bytes() {
    let mut rows = vec![];
    push(
        &mut rows,
        "D11-scheduled",
        json!(["purge", "scheduled"]),
        json!([true, "fe"]),
        json!([]),
    );
    check(rows);
}

const SCAN_TIME: i64 = 4_000_000_000;
const WATERMARK: i64 = SCAN_TIME - 2;

fn scan_case(id: &str, actions: Value, expected: Value) {
    let mut op = vec![json!("purge"), json!("scan")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    purge_case(id, vec![(Value::Array(op), expected)]);
}

fn blocked_cleanup(action: &str) {
    scan_case(
        action,
        json!([
            ["key", 1],
            ["write", "x", "0011"],
            ["write", ".pending", "2345"],
            ["key", 2],
            [action, "x"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "x"],
            ["marker-at-change", "x"],
            ["publish", ".pending", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["exists", "x"],
            ["marker-at-change", "x"],
            ["unblock"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "x"],
            ["marker"]
        ]),
        json!([true, true, 0, true, true, 1, false, true, true, 1, false, WATERMARK]),
    );
}

#[test]
fn cleanup_parity_open_failure_allows_other_removals() {
    blocked_cleanup("block-open");
}

#[test]
fn cleanup_parity_immutable_file_allows_other_removals() {
    blocked_cleanup("block-remove");
}

#[test]
fn cleanup_parity_short_signature_read_retains_exact_retry_time() {
    let body = "05".repeat(900);
    scan_case(
        "SCAN-HEADER",
        json!([
            ["key", 1],
            ["write", ".pending", "2345"],
            ["key", 2],
            ["plain", "p", body, 0],
            ["plain", "s", "05050505050505", 0],
            ["scan-fault", "header"],
            ["marker-at-change", "p"],
            ["publish", ".pending", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["marker"],
            ["read", "p"],
            ["read", "s"]
        ]),
        json!([
            true,
            0,
            false,
            [900],
            true,
            1,
            false,
            WATERMARK,
            body,
            "05050505050505"
        ]),
    );
}

#[test]
fn cleanup_parity_changed_provider_prevents_watermark_even_after_restoration() {
    scan_case(
        "SCAN-REPLACE",
        json!([
            ["key", 2],
            ["write", "g", "aabb"],
            ["key", 1],
            ["scan-fault", "replace"],
            ["exists", "g"],
            ["marker-present"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "g"],
            ["marker"]
        ]),
        json!([true, 0, true, [], true, false, 1, false, WATERMARK]),
    );
}

#[test]
fn cleanup_parity_reinstalling_same_provider_invalidates_pass() {
    scan_case(
        "SCAN-REINSTALL",
        json!([
            ["key", 1],
            ["write", "new", "aabb"],
            ["scan-fault", "reinstall"],
            ["marker-present"],
            ["read", "new"],
            ["scan", SCAN_TIME, true, false],
            ["marker"]
        ]),
        json!([true, 0, true, [], false, "aabb", 0, WATERMARK]),
    );
}

#[test]
fn cleanup_parity_missing_directory_entry_is_a_complete_pass() {
    scan_case(
        "SCAN-VANISH",
        json!([
            ["key", 1],
            ["write", "candidate", "01"],
            ["key", 2],
            ["scan-fault", "vanish"],
            ["exists", "candidate"],
            ["marker"]
        ]),
        json!([true, 0, true, [], false, WATERMARK]),
    );
}

#[test]
fn cleanup_parity_directory_lookup_error_forces_retry() {
    scan_case(
        "SCAN-LOOKUP",
        json!([
            ["key", 1],
            ["write", "candidate", "01"],
            ["key", 2],
            ["scan-fault", "lookup"],
            ["exists", "candidate"],
            ["marker-present"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "candidate"],
            ["marker"]
        ]),
        json!([true, 0, true, [], true, false, 1, false, WATERMARK]),
    );
}

#[test]
fn cleanup_parity_incremental_scan_preserves_current_bytes_across_clock_rollback() {
    let body = "02".repeat(900);
    scan_case(
        "SCAN-CLOCK",
        json!([
            ["key", 1],
            ["write", "a", "aa"],
            ["write", ".b", "bb"],
            ["write", ".c", "cc"],
            ["key", 2],
            ["write", "new", body],
            ["scan", SCAN_TIME, true, false],
            ["exists", "a"],
            ["marker"],
            ["temporary-count"],
            ["publish", ".b", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["read", "new"],
            ["scan", 1000, true, false],
            ["exists", "b"],
            ["marker"],
            ["publish", ".c", "c"],
            ["scan", 1000, true, false],
            ["exists", "c"],
            ["read", "new"]
        ]),
        json!([
            true, true, true, true, 1, false, WATERMARK, 0, 0, true, body, 1, false, 998, 1, false,
            body
        ]),
    );
}

#[test]
fn cleanup_parity_incomplete_passes_never_advance_the_marker() {
    scan_case(
        "SCAN-INCOMPLETE",
        json!([
            ["key", 1],
            ["write", ".a", "aa"],
            ["write", ".b", "bb"],
            ["key", 2],
            ["scan", SCAN_TIME, true, false],
            ["marker"],
            ["rename-updates", false],
            ["publish", ".a", "a"],
            ["scan", SCAN_TIME, true, false],
            ["marker-present"],
            ["rename-updates", true],
            ["scan", SCAN_TIME, false, false],
            ["marker-present"],
            ["scan-fault", "directory"],
            ["marker-present"],
            ["drift-limit", -1],
            ["scan", SCAN_TIME, true, false],
            ["marker-present"],
            ["drift-limit", 1000000000],
            ["scan", SCAN_TIME, true, false],
            ["marker"],
            ["publish", ".b", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["scan", 1000, true, false],
            ["exists", "b"]
        ]),
        json!([
            true,
            true,
            0,
            WATERMARK,
            1,
            false,
            0,
            false,
            0,
            false,
            [],
            false,
            0,
            false,
            0,
            WATERMARK,
            0,
            true,
            1,
            false
        ]),
    );
}

#[test]
fn cleanup_parity_forced_rescan_replaces_valid_marker() {
    scan_case(
        "SCAN-FORCE",
        json!([
            ["key", 1],
            ["write", ".b", "bb"],
            ["key", 2],
            ["scan", SCAN_TIME, true, false],
            ["marker"],
            ["publish", ".b", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["scan", SCAN_TIME + 1, true, true],
            ["exists", "b"],
            ["marker"]
        ]),
        json!([true, 0, WATERMARK, 0, true, 1, false, WATERMARK + 1]),
    );
}

#[test]
fn cleanup_parity_damaged_or_obsolete_marker_cannot_skip_old_files() {
    scan_case(
        "SCAN-INVALID",
        json!([
            ["key", 1],
            ["write", ".a", "aa"],
            ["write", ".b", "bb"],
            ["key", 2],
            ["scan", SCAN_TIME, true, false],
            ["marker"],
            ["write", "new", "0202"],
            ["publish", ".a", "a"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "a"],
            ["damage-marker"],
            ["marker"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "a"],
            ["publish", ".b", "b"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["key", 3],
            ["marker"],
            ["scan", SCAN_TIME, true, false],
            ["exists", "b"],
            ["exists", "new"],
            ["marker"]
        ]),
        json!([
            true, true, 0, WATERMARK, true, 0, true, null, 1, false, 0, true, null, 2, false,
            false, WATERMARK
        ]),
    );
}
