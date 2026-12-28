use super::*;

fn query_step(rows: &mut Vec<Value>, case: &str, store: &str, actions: Vec<Value>, reads: Value) {
    let mut op = vec![json!("queries"), json!(store)];
    op.extend(actions);
    push(rows, case, Value::Array(op), reads, json!([]));
}

fn query_restart(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn value_box_full_text_phrase_filters_removal_and_early_stop() {
    let mut rows = Vec::new();
    let case = "D02-full-text";
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["search", "open door", null, null, 0]),
            json!(["begin"]),
            json!([
                "index",
                "alpha",
                "one",
                "Open door quickly",
                "urgent release"
            ]),
            json!(["index", "alpha", "shared", "Please open door", "urgent"]),
            json!([
                "index",
                "alpha",
                "three",
                "Open the side door",
                "urgent release"
            ]),
            json!(["index", "beta", "shared", "OPEN DOOR now", "release"]),
            json!(["index", "beta", "five", "Close door", "urgent"]),
            json!(["commit"]),
            json!(["searchStop", "open door", null, null, 1]),
            json!(["search", "open door", null, null, 0]),
            json!(["search", "open door", "alpha", null, 0]),
            json!(["search", "open door", "alpha", "urgent release", 0]),
            json!(["search", "open door", "beta", "urgent", 0]),
            json!(["search", "open door", "beta", "release", 0]),
            json!(["search", "door open", null, null, 0]),
            json!(["search", "side door", "alpha", "urgent", 0]),
        ],
        json!([
            [],
            1,
            [["alpha", "one"], ["alpha", "shared"], ["beta", "shared"]],
            [["alpha", "one"], ["alpha", "shared"]],
            [["alpha", "one"]],
            [],
            [["beta", "shared"]],
            [],
            [["alpha", "three"]]
        ]),
    );
    query_restart(&mut rows, case);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["search", "open door", null, null, 0]),
            json!(["begin"]),
            json!(["removeIndex", "missing", false]),
            json!(["removeIndex", "shared", true]),
            json!(["search", "open door", null, null, 0]),
            json!(["index", "beta", "shared", "Open window wide", "urgent"]),
            json!(["removeIndex", "one", false]),
            json!(["commit"]),
            json!(["search", "open door", null, null, 0]),
            json!(["search", "open window", "beta", "urgent", 0]),
        ],
        json!([
            [["alpha", "one"], ["alpha", "shared"], ["beta", "shared"]],
            [["alpha", "one"]],
            [],
            [["beta", "shared"]]
        ]),
    );
    query_restart(&mut rows, case);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["search", "door", "alpha", null, 0]),
            json!(["search", "open window", null, null, 0]),
        ],
        json!([[["alpha", "three"]], [["beta", "shared"]]]),
    );
    check(rows);
}

#[test]
fn value_box_legacy_indexed_tables_incremental_blobs_and_cross_key_copies() {
    let mut rows = Vec::new();
    let case = "D02-query-layouts";
    query_step(
        &mut rows,
        case,
        "seedLegacy",
        vec![],
        json!([true, true, true]),
    );
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["blobRead", "binary", "01"]),
            json!(["get", "legacy", "01"]),
            json!(["begin"]),
            json!(["set", "legacy", "01", "223344"]),
            json!(["set", "legacy", "01", "aabbccdd"]),
            json!(["set", "legacy", "02", "ff"]),
            json!(["set", "legacy", "03", "c3a9"]),
            json!(["ignore", "legacy", "04", "00"]),
            json!(["ignore", "legacy", "05", ""]),
            json!(["set", "int64", "-3", "0001020304"]),
            json!(["set", "int64", "0", "aa"]),
            json!(["set", "int64", "2", ""]),
            json!(["copy", "int64", "-3", "binary", "01"]),
            json!(["copy", "int64", "0", "binary", "02"]),
            json!(["copy", "int64", "999", "binary", "03"]),
            json!(["copy", "int64", "2", "legacy", "06"]),
            json!(["copy", "legacy", "01", "int64", "9"]),
            json!(["copy", "late", "01", "legacy", "07"]),
            json!(["count", "legacy"]),
            json!(["count", "binary"]),
            json!(["blobRead", "binary", "01"]),
            json!(["blobRead", "binary", "02"]),
            json!(["blobReadWrite", "binary", "03"]),
            json!(["blobReadWrite", "binary", "02"]),
            json!(["blobRead", "int64", "-3"]),
            json!(["blobReadWrite", "int64", "9"]),
            json!(["blobRead", "int64", "2"]),
            json!(["blobReadWrite", "int64", "2"]),
            json!(["scanInt64", 1]),
            json!(["scanInt64", 10]),
            json!(["release"]),
            json!(["commit"]),
        ],
        json!([
            null,
            "0011",
            6,
            2,
            5,
            1,
            null,
            1,
            5,
            4,
            null,
            null,
            [["-3", "0001020304"]],
            [
                ["-3", "0001020304"],
                ["0", "aa"],
                ["2", ""],
                ["9", "aabbccdd"]
            ]
        ]),
    );
    query_restart(&mut rows, case);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["get", "legacy", "01"]),
            json!(["get", "legacy", "06"]),
            json!(["get", "legacy", "07"]),
            json!(["get", "binary", "01"]),
            json!(["get", "binary", "02"]),
            json!(["get", "int64", "9"]),
            json!(["blobRead", "int64", "-3"]),
        ],
        json!(["aabbccdd", "", null, "0001020304", "aa", "aabbccdd", 5]),
    );
    check(rows);
}

#[test]
fn value_box_reload_discovers_new_tables_and_export_preserves_queries() {
    let mut rows = Vec::new();
    let case = "D02-query-export";
    query_step(&mut rows, case, "openMissing", vec![], json!([false]));
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["reloadNewTables"]),
            json!(["begin"]),
            json!(["set", "compact", "80", "0000ff"]),
            json!(["set", "int64", "-8", "f0"]),
            json!(["index", "export", "doc", "fresh apple", "fruit"]),
            json!(["commit"]),
            json!(["export"]),
            json!(["get", "late", "01"]),
            json!(["search", "apple", "export", "fruit", 0]),
        ],
        json!([
            [[null, []], ["1042", [["new", "fresh"]]]],
            "1042",
            [["export", "doc"]]
        ]),
    );
    query_restart(&mut rows, case);
    query_step(
        &mut rows,
        case,
        "openWithoutCredentials",
        vec![],
        json!([false]),
    );
    for database in ["source", "export"] {
        query_step(
            &mut rows,
            case,
            database,
            vec![
                json!(["get", "late", "01"]),
                json!(["get", "compact", "80"]),
                json!(["get", "int64", "-8"]),
                json!(["search", "apple", "export", "fruit", 0]),
            ],
            json!(["1042", "0000ff", "f0", [["export", "doc"]]]),
        );
    }
    query_step(
        &mut rows,
        case,
        "export",
        vec![
            json!(["begin"]),
            json!(["set", "compact", "80", "9988"]),
            json!(["removeIndex", "doc", false]),
            json!(["commit"]),
            json!(["get", "compact", "80"]),
            json!(["search", "apple", "export", "fruit", 0]),
        ],
        json!(["9988", []]),
    );
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["get", "compact", "80"]),
            json!(["search", "apple", "export", "fruit", 0]),
        ],
        json!(["0000ff", [["export", "doc"]]]),
    );
    check(rows);
}

#[test]
fn value_box_database_size_tracks_growth_and_vacuum() {
    let mut rows = Vec::new();
    let case = "D02-query-size";
    let payload = "004280ff".repeat(8_192);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["size"]),
            json!(["statsBegin"]),
            json!(["begin"]),
            json!(["set", "binary", "01", payload]),
            json!(["set", "binary", "02", payload]),
            json!(["set", "binary", "03", payload]),
            json!(["commit"]),
            json!(["size"]),
            json!(["size"]),
            json!(["vacuum"]),
            json!(["size"]),
            json!(["count", "binary"]),
            json!(["get", "binary", "02"]),
            json!(["begin"]),
            json!(["clear", "binary"]),
            json!(["commit"]),
            json!(["statsEnd"]),
        ],
        json!([3, payload]),
    );
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["vacuum"]),
            json!(["checkpoint"]),
            json!(["size"]),
            json!(["count", "binary"]),
        ],
        json!([0]),
    );

    export_rows(&rows);
    let expected = expected(&rows);
    for executable in backend_paths() {
        let fixture = tempfile::tempdir().unwrap();
        fs::create_dir(fixture.path().join("db")).unwrap();
        let mut replies = run_batch(&executable, fixture.path(), &rows);
        let mut observations = replies[0]["reads"]
            .as_array_mut()
            .unwrap()
            .drain(..4)
            .collect::<Vec<_>>();
        observations.push(replies[1]["reads"].as_array_mut().unwrap().remove(0));
        let sizes: Vec<_> = observations
            .into_iter()
            .map(|value| value.as_u64().unwrap())
            .collect();
        compare(&expected, &replies).unwrap();
        assert!(sizes[0] > 0, "{executable}: {sizes:?}");
        assert!(sizes[1] > sizes[0], "{executable}: {sizes:?}");
        assert_eq!(sizes[2], sizes[1], "{executable}: {sizes:?}");
        assert!(
            sizes[3] > sizes[0]
                && sizes[4] < sizes[3]
                && sizes[4] >= sizes[0]
                && sizes[4] < sizes[2],
            "{executable}: {sizes:?}"
        );
    }
}

#[test]
fn full_text_duplicate_rows_and_global_tag_scope_survive_reopen() {
    let mut rows = Vec::new();
    let case = "D02-fts-duplicates";
    let matches = json!([["a", "shared"], ["a", "shared"], ["b", "other"]]);
    let searches = vec![
        json!(["search", "night", null, "missing", 0]),
        json!(["search", "night", "a", "red", 0]),
        json!(["search", "night", "a", "blue", 0]),
        json!(["search", "night", "a", "missing", 0]),
        json!(["searchStop", "night", "a", null, 1]),
        json!(["search", "night", "a", null, 0]),
    ];
    let expected = json!([
        matches,
        [["a", "shared"]],
        [["a", "shared"]],
        [],
        1,
        [["a", "shared"], ["a", "shared"]]
    ]);
    let mut actions = vec![
        json!(["begin"]),
        json!(["index", "a", "shared", "night train", "red"]),
        json!(["index", "a", "shared", "night bus", "blue"]),
        json!(["index", "b", "other", "night ferry", "red"]),
        json!(["commit"]),
    ];
    actions.extend(searches.clone());
    query_step(&mut rows, case, "source", actions, expected.clone());
    query_restart(&mut rows, case);
    query_step(&mut rows, case, "source", searches, expected);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["begin"]),
            json!(["removeIndex", "shared", true]),
            json!(["removeIndex", "shared", false]),
            json!(["commit"]),
        ],
        json!([]),
    );
    query_restart(&mut rows, case);
    query_step(
        &mut rows,
        case,
        "source",
        vec![
            json!(["search", "night", null, null, 0]),
            json!(["search", "night", "a", null, 0]),
            json!(["search", "night", "b", "red", 0]),
        ],
        json!([[["b", "other"]], [], [["b", "other"]]]),
    );
    check(rows);
}
