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
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        for callback in reads.iter_mut().filter_map(Value::as_array_mut) {
            let [actual, partial] = callback[1].as_array().unwrap().as_slice() else {
                panic!("expected callback and fixture paths");
            };
            assert_eq!(partial, "partial");
            assert_eq!(actual, partial, "initial fetch callback storage path");
            callback[1] = json!(true);
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}
