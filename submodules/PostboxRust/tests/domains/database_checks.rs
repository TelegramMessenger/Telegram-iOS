use super::*;

#[test]
fn busy_connection_survives_close_until_its_statement_is_finalized() {
    let mut rows = vec![];
    push(
        &mut rows,
        "D02-database-busy-close",
        json!(["databasechecks", "busy-close"]),
        json!([false, true, 73, true, true, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn failed_database_rotation_preserves_source_and_discards_export() {
    let mut rows = vec![];
    push(
        &mut rows,
        "D02-database-rotation",
        json!(["databasechecks", "open"]),
        json!(["", "open", false, true]),
        json!([]),
    );
    for (scenario, step, reason) in [
        (
            "schema",
            "sourceOpened",
            "the database does not open with the source key",
        ),
        ("reader", "exclusive", "the database could not be locked"),
        ("collision", "exported", "the export failed"),
        (
            "sidecar",
            "sourceSidecarsRemoved",
            "-shm could not be removed",
        ),
    ] {
        push(
            &mut rows,
            "D02-database-rotation",
            json!(["databasechecks", scenario]),
            json!([step, reason, false, [73]]),
            json!([]),
        );
    }
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        let directory = &mut replies[0]["reads"][3];
        *directory = json!(directory.as_array().is_some_and(Vec::is_empty));
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}
