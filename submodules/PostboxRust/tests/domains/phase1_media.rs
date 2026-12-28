use super::*;

fn p1media_case(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

#[test]
fn filemap_rejects_short_read_on_overwide_sparse_payload() {
    p1media_case(
        "P1M01",
        json!(["p1media", "filemap_einval"]),
        json!(["generic"]),
    );
}

#[test]
fn cipher_keystream_handles_invalid_key_and_zero_count() {
    p1media_case(
        "P1M02",
        json!(["p1media", "cipher_keystream"]),
        json!([false, true]),
    );
}

#[test]
fn cipher_io_handles_pwrite_error_write_eintr_and_fsync_failure() {
    p1media_case(
        "P1M03",
        json!(["p1media", "cipher_io"]),
        json!([false, true, false]),
    );
}

#[test]
fn copy_plain_file_handles_cross_volume_fallback_error_and_eexist_race() {
    p1media_case(
        "P1M04",
        json!(["p1media", "copy_plain_fallback"]),
        json!(["source bytes", true, false, 516, "01"]),
    );
}

#[test]
fn v2_encrypted_partial_handles_encrypt_seek_header_write_and_rename_errors() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1M05",
        json!(["p1media", "v2_encrypted_errors"]),
        json!([0, 4, false, false]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let reads = replies[0]["reads"]
            .as_array_mut()
            .expect("file observations");
        assert_eq!(reads.len(), 4);
        for (snapshot, failure) in reads[2..].iter_mut().zip(["size limit", "immutable file"]) {
            let pair = snapshot.as_array().expect("before and after file contents");
            assert_eq!(pair.len(), 2);
            let before = pair[0].as_str().expect("initial payload hex");
            let after = pair[1].as_str().expect("final payload hex");
            assert!(!before.is_empty(), "missing payload before {failure}");
            *snapshot = json!(before != after);
        }
        compare(&want, &replies).unwrap_or_else(|error| panic!("{exe}: {error}"));
    }
}

#[test]
fn partial_file_ignores_fetch_error_delivered_after_deinit() {
    p1media_case(
        "P1M06",
        json!(["p1media", "partial_deinit_error"]),
        json!([true]),
    );
}

#[test]
fn encryption_migration_handles_cross_device_rename_suspension_and_secondary_link_failure() {
    let payload = "33".repeat(64);
    p1media_case(
        "P1M07",
        json!(["p1media", "migration_edge_cases", payload, 1000, 120, 63]),
        json!([
            false,
            false,
            1,
            0,
            1,
            ["res:0", "res"],
            payload,
            [63],
            120,
            0,
            [],
            payload
        ]),
    );
}

fn cancellation(id: &str, operation: &str, upper: u64, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p1media", operation]),
        expected,
        json!([]),
    );
    export_rows(&rows);
    let want = super::expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let count = replies[0]["reads"][0].as_u64().expect("raw file count");
        let lower = if operation == "cleanup_cancel" { 1 } else { 0 };
        assert!((lower..=upper).contains(&count), "{id}: {count}");
        replies[0]["reads"][0] = json!([lower, upper]);
        compare(&want, &replies).unwrap();
    }
}

#[test]
fn mediabox_handles_vanished_stale_partial_and_resource_index_cancellation() {
    cancellation(
        "P1M08",
        "mediabox_lifecycle",
        199,
        json!([[0, 199], "01020304"]),
    );
}

#[test]
fn time_based_cleanup_handles_queued_and_in_progress_eviction_cancellation() {
    cancellation("P1M09", "cleanup_cancel", 500, json!([[1, 500]]));
}
