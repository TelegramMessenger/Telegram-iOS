use super::*;

fn audit_files(name: &str, action: &str, reads: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        name,
        json!(["fileaudit", action]),
        reads,
        json!([]),
    );
    check(rows);
}

#[test]
fn media_resource_defaults_and_invalid_read_windows() {
    audit_files("FA01", "reader", json!([false, "000000", false, 0]));
}

#[test]
fn migration_completes_when_the_media_box_releases_before_scanning() {
    audit_files(
        "FA02",
        "lifetime",
        json!([[true, 0, 0, null, "abc0"], [true, 0, 0, null, null]]),
    );
}

#[test]
fn cache_scan_can_cancel_at_the_recursion_boundary() {
    audit_files("FA03", "recursion", json!([0, 0, 3, 0, true]));
}

#[test]
fn untyped_cache_counts_storage_with_no_per_message_breakdown() {
    audit_files("FA04", "stats", json!([13, 0, 13, 0, 7, [7], 7, [7]]));
}

#[test]
fn resource_access_waits_for_writes_and_purges_and_invalidates_leases() {
    let mut rows = vec![];
    push(
        &mut rows,
        "FA05",
        json!(["fileaudit", "access"]),
        json!([
            [true, false],
            true,
            [true, true],
            false,
            [true, true],
            ["complete", "partial"],
            true,
            false
        ]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        for index in [2, 4] {
            let waits = &mut replies[0]["reads"][index];
            let [first, second] = waits.as_array().unwrap().as_slice() else {
                panic!("invalid wait observations: {waits}");
            };
            *waits = match (first, second) {
                (Value::Bool(false), Value::Bool(finished)) => json!([true, finished]),
                (Value::Bool(true), Value::Null) => json!([false, true]),
                (Value::Null, Value::Null) => json!([false, false]),
                _ => panic!("invalid wait sequence: {waits}"),
            };
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn managed_file_reader_reopens_evicted_paths_and_detects_released_owner() {
    let initial: Vec<String> = (0..19).map(|value| format!("{value:02x}")).collect();
    audit_files("FA06", "manager", json!([initial, "ff", false]));
}

#[test]
fn media_table_embeds_same_message_and_handles_absent_references() {
    audit_files(
        "FA07",
        "media",
        json!(["embed", "embed", "embed", "embed", "reference"]),
    );
}

#[test]
fn temp_box_removes_prior_launch_and_journal_preserves_a_live_process_entry() {
    audit_files("FA08", "journal", json!([false, [], true, false, false]));
}

#[test]
fn legacy_partial_file_handles_lost_parent_existing_destination_and_explicit_progress() {
    audit_files(
        "FA09",
        "legacy-io",
        json!([null, false, 0.25, [1], "fe", "ba"]),
    );
}

#[test]
fn file_context_preserves_known_ranges_when_partial_or_complete_paths_disappear() {
    audit_files(
        "FA10",
        "partial-io",
        json!([
            false,
            "1122",
            [[0, 2]],
            false,
            [],
            true,
            [[0, 2]],
            [[0, 2]],
            false
        ]),
    );
}

#[test]
fn stale_media_ownership_drops_the_retimed_attachment_even_after_index_restore() {
    audit_files(
        "FA11",
        "stale",
        json!([[1, 1, 1, 1], [0, 0, 0, 0], 133, 0, [1, 0, 1, 1]]),
    );
}
