use super::*;

fn snapshot(id: &str, mode: &str, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["snapshotnext", mode]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn incomplete_schema_checkpoint_reports_corruption() {
    snapshot("SNAP-1", "partial", json!([11, 11, null]));
}
#[test]
fn wal_restores_incomplete_schema_checkpoint() {
    snapshot("SNAP-2", "wal", json!([11, 0, [[1, "committed"]]]));
}
#[test]
fn wal_with_empty_main_file_has_distinct_recovery_status() {
    snapshot("SNAP-3", "empty", json!([0, 0, null]));
}

#[test]
fn truncated_main_file_recovers_table_from_wal() {
    snapshot("SNAP-4", "short", json!([11, 0, [[1, "committed"]]]));
}
#[test]
fn inaccessible_wal_keeps_incomplete_schema_unavailable() {
    snapshot("SNAP-5", "partial-denied", json!([11, 14, null]));
}
#[test]
fn inaccessible_wal_on_short_main_file_preserves_open_error() {
    snapshot("SNAP-6", "short-denied", json!([11, 14, null]));
}
