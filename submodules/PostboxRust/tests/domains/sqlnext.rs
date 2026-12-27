use super::*;

#[test]
fn sqlite_statement_reads_nullable_utf8_and_full_width_numbers_then_clears_bindings() {
    let mut rows = vec![];
    for (int32, int64) in [(i32::MIN, i64::MAX), (i32::MAX, i64::MIN)] {
        let int64 = int64.to_string();
        push(
            &mut rows,
            "D02-sql-columns",
            json!(["sqlnext", "columns", int32, int64]),
            json!([
                [int32, int64, int64, int64],
                [null, "é\u{0}x", null, null],
                ["c3a90078", "c3a90078"],
                true,
                [true, true, true]
            ]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn sqlite_statement_constraint_failure_preserves_rows_and_allows_reuse() {
    let mut rows = vec![];
    push(
        &mut rows,
        "D02-sql-constraint",
        json!(["sqlnext", "constraint", "4294967296", "-4294967296"]),
        json!([0, 19, false, 0, ["-4294967296", "4294967296"]]),
        json!([]),
    );
    check(rows);
}
