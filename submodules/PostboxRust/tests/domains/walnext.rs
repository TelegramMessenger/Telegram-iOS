use super::*;

#[test]
fn plaintext_wal_recovers_the_schema_when_the_main_page_is_damaged() {
    let mut rows = vec![];
    push(
        &mut rows,
        "WAL-RECOVER",
        json!(["walnext", "recover"]),
        json!([11, true, false, 0]),
        json!([]),
    );
    check(rows)
}

#[test]
fn exclusive_lock_keeps_wal_recovery_unavailable_after_retry() {
    let mut rows = vec![];
    push(
        &mut rows,
        "WAL-LOCK",
        json!(["walnext", "locked"]),
        json!([11, false, true, 11]),
        json!([]),
    );
    check(rows)
}

#[test]
fn directory_in_place_of_database_stops_at_the_first_open_failure() {
    let mut rows = vec![];
    push(
        &mut rows,
        "WAL-PATH",
        json!(["walnext", "directory"]),
        json!(["unavailable", [10, 14], [10, 14], null, null]),
        json!([]),
    );
    check(rows)
}
