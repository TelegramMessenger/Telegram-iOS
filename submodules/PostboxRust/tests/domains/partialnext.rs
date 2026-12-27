use super::*;

#[test]
fn partial_context_detects_full_path_created_during_initialization() {
    let mut rows = vec![];
    push(
        &mut rows,
        "PN01",
        json!(["partialnext", "full-path", false]),
        json!([false, ["started"], false, true, ["remote"]]),
        json!([]),
    );
    push(
        &mut rows,
        "PN01",
        json!(["partialnext", "full-path", true]),
        json!([false, ["completed"], true, true, ["local"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn legacy_initial_fetch_reports_cached_and_missing_data_during_reentrant_write() {
    let mut rows = vec![];
    push(
        &mut rows,
        "PN02",
        json!(["partialnext", "initial-fetch"]),
        json!([
            "before write",
            ["first", true, 2, 2, true],
            "before first fetch event",
            ["second", true, 3, 1, true],
            ["missing", true, 5, 0, false],
            "after first fetch event",
            ["second", true, 3, 1, true],
            "after write",
            "after second fetch event"
        ]),
        json!([]),
    );
    check(rows);
}
