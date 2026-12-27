use super::*;

#[test]
fn value_box_accepts_only_fixed_key_and_salt_lengths() {
    let mut rows = vec![];
    let lengths = [0, 1, 15, 16, 17, 31, 32, 33, 64];
    let mut op = vec![json!("storeedge"), json!("parameters")];
    op.extend(lengths.map(|n| json!(n)));
    push(
        &mut rows,
        "STORE-SIZE",
        json!(op),
        json!(lengths.map(|n| [n == 32, n == 16])),
        json!([]),
    );
    check(rows)
}
#[test]
fn invalid_utf8_uses_fallback_and_database_error_clears_after_success() {
    let mut rows = vec![];
    push(
        &mut rows,
        "STORE-ERROR",
        json!(["storeedge", "strings", "c3a9", "ff", "c3", "f09f928c"]),
        json!(["é", "<unavailable>", "<unavailable>", "💌"]),
        json!([]),
    );
    push(
        &mut rows,
        "STORE-ERROR",
        json!(["storeedge", "errors"]),
        json!([
            true,
            false,
            "SQL error no such table: missing_fixture",
            true,
            "SQL error not an error"
        ]),
        json!([]),
    );
    check(rows)
}
#[test]
fn ipc_file_notification_carries_the_refresh_sentinel() {
    let mut rows = vec![];
    push(
        &mut rows,
        "STORE-IPC",
        json!(["storeedge", "ipc"]),
        json!([i64::MAX.to_string()]),
        json!([]),
    );
    check(rows)
}

#[test]
fn edge_review_ipc_writer_emits_exact_eight_byte_payload() {
    let mut rows = vec![];
    push(
        &mut rows,
        "IPC-WRITE",
        json!(["storeedge", "notify", "72623859790382856"]),
        json!(["0807060504030201"]),
        json!([]),
    );
    check(rows);
}
