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
        json!([true, true, false, true]),
    );
}

#[test]
fn v2_encrypted_partial_handles_encrypt_seek_header_write_and_rename_errors() {
    p1media_case(
        "P1M05",
        json!(["p1media", "v2_encrypted_errors"]),
        json!([0, 4, false, false]),
    );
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
    p1media_case(
        "P1M07",
        json!(["p1media", "migration_edge_cases"]),
        json!([false, false, 1, 0, 1]),
    );
}

#[test]
fn mediabox_handles_vanished_stale_partial_and_resource_index_cancellation() {
    p1media_case(
        "P1M08",
        json!(["p1media", "mediabox_lifecycle"]),
        json!([true, true]),
    );
}

#[test]
fn time_based_cleanup_handles_queued_and_in_progress_eviction_cancellation() {
    p1media_case("P1M09", json!(["p1media", "cleanup_cancel"]), json!([true]));
}
