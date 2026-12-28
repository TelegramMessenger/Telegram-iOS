use super::*;

fn media_check(id: &str, mode: &str, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["mediachecks", mode, "01234567"]),
        expected,
        json!([]),
    );
    check(rows);
}

fn media_check_observed(id: &str, mode: &str, reads: Value, verify: impl Fn(&mut [Value], &str)) {
    let payload = "01234567";
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["mediachecks", mode, payload]),
        reads,
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        verify(replies[0]["reads"].as_array_mut().unwrap(), payload);
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn expired_extension_lease_completes_without_creating_an_alias() {
    media_check_observed(
        "D11-CHECK-EXTENSION",
        "expired-extension",
        json!([[[false, 0]], true, false, true, true]),
        |reads, payload| {
            assert_eq!(reads[4], payload, "fresh resource bytes");
            reads[4] = json!(true);
        },
    );
}

#[test]
fn blocked_representation_partial_recovers_when_the_path_is_available() {
    media_check_observed(
        "D11-CHECK-REPRESENTATION",
        "blocked-partial",
        json!([true, [0, 0, 4, 4], true, true]),
        |reads, payload| {
            let [target, unavailable, complete_exists] = reads[0].as_array().unwrap().as_slice()
            else {
                panic!("expected symlink target, reference and completed path presence");
            };
            assert_eq!(target.as_str().unwrap(), unavailable.as_str().unwrap());
            assert_eq!(*complete_exists, false);
            assert_eq!(reads[3], payload, "recovered resource bytes");
            reads[0] = json!(true);
            reads[3] = json!(true);
        },
    );
}

#[test]
fn cancelled_subscriptions_can_be_disposed_after_the_media_box_is_released() {
    media_check(
        "D11-CHECK-RELEASED-OWNER",
        "released-owner",
        json!([[true, true], false, true, 3]),
    );
}

#[test]
fn cache_removal_drains_main_queue_progress_and_keeps_retained_files() {
    media_check(
        "D11-CHECK-REMOVAL-PROGRESS",
        "removal-progress",
        json!([true, true, true, false]),
    );
}

#[test]
fn empty_storage_enumeration_and_owner_teardown_are_safe() {
    media_check(
        "D11-CHECK-STORAGE-CLEANUP",
        "storage-cleanup",
        json!([true, true, [0], true]),
    );
}

#[test]
fn queued_fetch_callbacks_are_dropped_when_the_file_context_is_released() {
    media_check(
        "D11-CHECK-QUEUED-FETCH",
        "queued-fetch",
        json!([true, [], false]),
    );
}

#[test]
fn nonseekable_partial_does_not_record_downloaded_bytes() {
    media_check(
        "D11-CHECK-NONSEEKABLE-PARTIAL",
        "nonseekable-partial",
        json!([true, "error", 0, false]),
    );
}

#[test]
fn partial_short_writes_fail_without_recording_downloaded_bytes() {
    media_check(
        "D11-CHECK-SHORT-WRITE",
        "short-write",
        json!([["error", 0, false], ["error", 0, false]]),
    );
}

#[test]
fn migration_tolerates_a_resource_removed_after_enumeration() {
    media_check(
        "D11-CHECK-VANISHED-MIGRATION-FILE",
        "vanished-migration-file",
        json!([true, 0, 0, 0]),
    );
}

#[test]
fn cleanup_parity_migration_skips_disappeared_file_and_records_complete_scan() {
    media_check(
        "MIGRATION-VANISH",
        "lookup-vanish",
        json!([true, [0, 0, 0, true], null, [0, 0, 0, true], null]),
    );
}
#[test]
fn cleanup_parity_migration_retries_after_directory_lookup_denial() {
    media_check(
        "MIGRATION-LOOKUP",
        "lookup-block",
        json!([
            true,
            [0, 0, 0, false],
            "01234567",
            [1, 0, 0, true],
            "01234567"
        ]),
    );
}
#[test]
fn cleanup_parity_migration_short_write_preserves_source_and_previous_destination() {
    media_check_observed(
        "MIGRATION-CAPACITY",
        "capacity",
        json!([
            false,
            false,
            "01234567",
            true,
            ["full", "partial", "source", "source.meta"],
            true,
            true,
            true,
            8192
        ]),
        |reads, _| {
            let source = "53".repeat(8192);
            assert_eq!(reads[3], source.as_str(), "source after failed writes");
            assert_eq!(
                reads[7],
                source.as_str(),
                "readback after successful writes"
            );
            reads[3] = json!(true);
            reads[7] = json!(true);
        },
    );
}
