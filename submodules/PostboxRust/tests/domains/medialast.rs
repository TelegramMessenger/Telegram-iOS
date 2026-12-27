use super::*;

const LAST_DATA: &str = "13579bdf2468ace0";

fn last_media_case(name: &str, mode: &str, reads: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        name,
        json!(["medialast", mode, LAST_DATA]),
        reads,
        json!([]),
    );
    check(rows);
}

#[test]
fn medialast_descriptor_lifetime_and_unmapped_link() {
    last_media_case(
        "scan hard links across roots",
        "scan",
        json!([true, false, 8, 0, []]),
    );
}

#[test]
fn medialast_partial_reopen_rejects_stale_ranges() {
    last_media_case(
        "missing or short partial",
        "reopen",
        json!([true, 0, 8, LAST_DATA, true, 0, 0, true]),
    );
}

#[test]
fn medialast_partial_reset_and_completion() {
    last_media_case(
        "partial reset range notifications",
        "reset",
        json!([
            [],
            [[0, 2]],
            0.25,
            [],
            [[0, 8]],
            "fetched",
            [[0, 8]],
            "closed",
            "done",
            LAST_DATA
        ]),
    );
}

#[test]
fn medialast_move_consumes_temp_file() {
    last_media_case(
        "temporary download",
        "move",
        json!(["fetched", "done", false, LAST_DATA]),
    );
}

#[test]
fn medialast_lease_failure_cleanup_and_single_release() {
    last_media_case(
        "private lease directory",
        "lease",
        json!([true, 0, true, true, true, true, 1, true, true, false]),
    );
}

#[test]
fn medialast_short_export_preserves_destination() {
    last_media_case(
        "truncated encrypted file",
        "truncate",
        json!([true, true, true, false, "2a", 0]),
    );
}

#[test]
fn medialast_expired_registration_denies_plaintext() {
    last_media_case(
        "expired key",
        "expired",
        json!([true, 0, 0, true, true, true]),
    );
}

#[test]
fn medialast_failed_scan_never_skips_retry() {
    last_media_case(
        "scan io failures",
        "interrupted",
        json!([0, false, 0, true, LAST_DATA]),
    );
}

#[test]
fn append_rollback_restores_plain_tail_and_empty_header_before_retry() {
    last_media_case(
        "APPEND-ROLLBACK",
        "append-rollback",
        json!([true, true, "1357", 0, 2, LAST_DATA, 0, LAST_DATA, true]),
    );
}

#[test]
fn scan_retry_preserves_watermark_until_permission_failures_clear() {
    last_media_case(
        "SCAN-RETRY",
        "scan-retry",
        json!([0, true, true, 1, false, LAST_DATA, 0]),
    );
}
