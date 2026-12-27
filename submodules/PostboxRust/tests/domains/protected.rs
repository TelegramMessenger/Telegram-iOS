use super::*;

fn protected_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn legacy_partial_file_fetch_completes_through_copy_move_and_stream() {
    protected_case(
        "PT01",
        vec![
            (
                json!(["protected", "legacy", "copy"]),
                json!([
                    1,
                    1,
                    0,
                    [4],
                    [true, 1, 3],
                    ["remote", 0.5],
                    ["local"],
                    true,
                    "00ffaa55",
                    false,
                    false,
                    false
                ]),
            ),
            (
                json!(["protected", "legacy", "move"]),
                json!([
                    1,
                    1,
                    0,
                    [2],
                    [true, 1, 3],
                    ["remote", 0.5],
                    ["local"],
                    null,
                    "00ffaa55",
                    false,
                    false,
                    false
                ]),
            ),
            (
                json!(["protected", "legacy", "fetch"]),
                json!([
                    1,
                    1,
                    0,
                    [4],
                    [true, 1, 3],
                    ["remote", 0.5],
                    ["local"],
                    null,
                    "00ffaa55",
                    false,
                    true,
                    true
                ]),
            ),
        ],
    );
}

#[test]
fn legacy_partial_file_fetch_cancellation_and_failure_leave_partial_storage() {
    protected_case(
        "PT02",
        [("cancel", 0), ("error", 1)]
            .into_iter()
            .map(|(action, errors)| {
                (
                    json!(["protected", "legacy", action]),
                    json!([
                        1,
                        0,
                        errors,
                        [],
                        null,
                        ["remote", 0.5],
                        ["remote", 0.5],
                        null,
                        null,
                        false,
                        true,
                        true
                    ]),
                )
            })
            .collect(),
    );
}

#[test]
fn legacy_partial_file_cached_ranges_remain_readable_through_protected_reader() {
    protected_case(
        "PT03",
        vec![(
            json!(["protected", "partial"]),
            json!([
                [false, null, null],
                [false, null, null],
                [
                    [true, "ff", "ff"],
                    [false, null, null],
                    [true, "445566", "445566"]
                ],
                true,
                [
                    [true, null, "ff"],
                    [false, null, null],
                    [true, null, "445566"]
                ]
            ]),
        )],
    );
}

#[test]
fn protected_content_waits_for_key_and_removes_only_unreadable_files() {
    protected_case(
        "PT04",
        vec![(
            json!(["protected", "content-recovery"]),
            json!([
                true,
                true,
                [true, true, true],
                null,
                0,
                true,
                1,
                0,
                false,
                "ffff0011",
                "000102030405060708",
                true,
                "ffff0011",
                false,
                "ddee",
                260
            ]),
        )],
    );
}

#[test]
fn plaintext_lease_recovery_keeps_the_active_directory_and_recreates_after_purge() {
    let long_name = format!("{}.mp4", "x".repeat(120));
    protected_case(
        "PT05",
        vec![(
            json!(["protected", "leases"]),
            json!([
                1,
                [long_name, false, "001122", false, 1],
                [false, false, 0],
                "001122"
            ]),
        )],
    );
}

#[test]
fn media_migration_clears_old_key_and_stale_partial_files_without_losing_current_cache() {
    protected_case(
        "PT06",
        vec![(
            json!(["protected", "migration-recovery"]),
            json!([
                [1, 1, 0, 0, 1, 2],
                [false, false, false, false, false],
                [[true, "01ff02"], [true, "88aa"]],
                false
            ]),
        )],
    );
}

#[test]
fn media_migration_scanner_preserves_link_groups_across_batch_boundaries() {
    protected_case(
        "PT07",
        vec![(
            json!(["protected", "migration-groups"]),
            json!([
                [
                    ["external", ["external"], 1, ["external"]],
                    [
                        "joined",
                        ["joined", "joined.jpg"],
                        2,
                        ["joined", "joined.jpg"]
                    ],
                    ["solo", ["solo"], 3, ["solo"]]
                ],
                true,
                3,
                true,
                1,
                0
            ]),
        )],
    );
}
