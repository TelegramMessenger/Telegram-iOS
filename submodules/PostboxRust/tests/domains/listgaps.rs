use super::*;

fn one(id: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, id, op, reads, json!([]));
    check(rows);
}

fn step(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

fn collection_bytes(ids: &[(i32, i64)]) -> String {
    (ids.len() as u32)
        .to_le_bytes()
        .into_iter()
        .chain(ids.iter().flat_map(|(namespace, id)| {
            namespace.to_le_bytes().into_iter().chain(id.to_le_bytes())
        }))
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[test]
fn item_collection_ids_preserve_signed_values_duplicates_and_boundary_indices() {
    let mut rows = vec![];
    let id = "LG01";
    let ids = [(3, i64::MAX), (0, 7), (-1, i64::MIN), (0, -9), (0, 7)];
    let wire = "0200000001000000feffffffffffffffffffffff0800000000000000";
    step(
        &mut rows,
        id,
        json!(["listgaps", "collection-id", ids, wire, 9]),
        json!([
            collection_bytes(&ids),
            [[1, -2], [-1, 8]],
            [
                [9, -1, i64::MIN, 0, 0],
                [9, 0, -9, 0, 0],
                [9, 0, 7, 0, 0],
                [9, 0, 7, 0, 0],
                [9, 3, i64::MAX, 0, 0]
            ]
        ]),
    );
    step(
        &mut rows,
        id,
        json!(["listgaps", "collection-id", [], "00000000", 0]),
        json!(["00000000", [], []]),
    );
    check(rows);
}

#[test]
fn legacy_cache_metadata_keeps_access_index_bytes_and_defaults_absence() {
    one(
        "LG02",
        json!([
            "listgaps",
            "cache-meta",
            ["", "01690000000080", "016900ffffff7f", "017a0b"]
        ]),
        json!([
            [0, "01690000000000"],
            [i32::MIN, "01690000000080"],
            [i32::MAX, "016900ffffff7f"],
            [0, "01690000000000"]
        ]),
    );
}

#[test]
fn generational_cache_counts_both_ages_and_removes_promoted_entries_on_overwrite() {
    one(
        "LG03",
        json!([
            "listgaps",
            "generation",
            [
                ["stats"],
                ["set", "a", 1],
                ["set", "b", 2],
                ["age"],
                ["stats"],
                ["get", "a"],
                ["stats"],
                ["set", "b", 3],
                ["stats"],
                ["age"],
                ["get", "b"],
                ["get", "expired"],
                ["age"],
                ["get", "a"],
                ["stats"],
                ["set", "b", null],
                ["stats"],
                ["set", "c", 0],
                ["age"],
                ["clear"],
                ["get", "c"],
                ["stats"]
            ]
        ]),
        json!([
            [0, true],
            [2, false],
            1,
            [2, false],
            [2, false],
            3,
            null,
            null,
            [1, false],
            [0, true],
            null,
            [0, true]
        ]),
    );
}

#[test]
fn item_collection_table_groups_namespace_rows_in_composite_index_order() {
    one(
        "LG04",
        json!([
            "listgaps",
            "namespace",
            [
                [
                    7,
                    11,
                    [
                        [2, 2, "last"],
                        [0, 3, "tie"],
                        [0, 1, "old"],
                        [0, 1, "first"]
                    ]
                ],
                [7, 13, []],
                [7, 10, [[0, 1, "other collection"]]],
                [8, 11, [[0, 1, "other namespace"]]]
            ],
            [7, 8, 9]
        ]),
        json!([
            [
                [10, [[0, 1, "other collection"]]],
                [11, [[0, 1, "first"], [0, 3, "tie"], [2, 2, "last"]]]
            ],
            [[11, [[0, 1, "other namespace"]]]],
            []
        ]),
    );
}

#[test]
fn ordered_item_list_integrity_distinguishes_missing_rows_and_wrong_offsets() {
    one(
        "LG05",
        json!([
            "listgaps",
            "ordered-integrity",
            66,
            "0001",
            "f0ff",
            "02000000"
        ]),
        json!([true, false, false, false, true]),
    );
}

#[test]
fn external_list_commit_leaves_combined_watches_quiet_until_resubscription() {
    let mut rows = vec![];
    step(
        &mut rows,
        "LG06",
        json!([
            "listgaps",
            "external",
            [7, 11],
            "aa",
            ["00", "bb", "Before", 10],
            ["", "cc", "After", 20]
        ]),
        json!([
            [["00", ["bb"], "Before", [[11, 1, [0, 10, "Before"]]], [11]]],
            true,
            [],
            ["", ["cc"], "After", [[11, 1, [0, 20, "After"]]], [11]]
        ]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let sequence = &mut replies[0]["reads"][1];
        let [before, after] = sequence.as_array().unwrap().as_slice() else {
            panic!("expected two external commit sequence numbers: {sequence}");
        };
        let (before, after) = (before.as_i64().unwrap(), after.as_i64().unwrap());
        assert!(
            after > before,
            "external commit sequence {before} -> {after}"
        );
        *sequence = json!(true);
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn collection_window_backfills_before_its_tail_and_replays_metadata_for_selected_namespaces() {
    let mut rows = vec![];
    let id = "LG07";
    let items: Vec<_> = (0..7)
        .map(|i| json!([i, i + 1, format!("{i}"), []]))
        .collect();
    let item = |i: usize| json!([0, 7, 11, items[i]]);
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            ["collectionsReplace", 7, [[11, "Before", items]]]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        id,
        json!(["lists", "watchWindow", [], [7], [7, 11, 7, 8], 5]),
        json!([[
            [],
            [[7, 11, "Before", items[0]]],
            [item(2), item(3), item(4), item(5), item(6)],
            item(1),
            null
        ]]),
    );
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            ["collectionInfosReplace", 7, [[11, "After"]]]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        id,
        json!(["lists", "drain"]),
        json!([[
            [],
            [[7, 11, "After", items[0]]],
            [item(2), item(3), item(4), item(5), item(6)],
            item(1),
            null
        ]]),
    );
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            ["collectionInfosReplace", 8, [[12, "Other"]]]
        ]),
        json!([]),
    );
    step(&mut rows, id, json!(["lists", "drain"]), json!([]));
    step(
        &mut rows,
        id,
        json!(["lists", "window", [], [7, 8], [8, 12, 0, 1], 3]),
        json!([[
            [],
            [[7, 11, "After", items[0]], [8, 12, "Other", null]],
            [item(4), item(5), item(6)],
            item(3),
            null
        ]]),
    );
    check(rows);
}

#[test]
fn cache_clear_keeps_other_signed_collection_ids_after_reopen() {
    let mut rows = vec![];
    let id = "LG08";
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            ["cachePut", -128, "01", "0080"],
            ["cachePut", -1, "01", "00ff"],
            ["cachePut", -1, "0100", ""],
            ["cachePut", 0, "01", "0000"],
            ["cachePut", 127, "01", "007f"],
            ["cacheGet", -1, "0100"],
            ["cacheClear", -1],
            ["cacheGet", -1, "01"],
            ["cacheGet", -1, "0100"]
        ]),
        json!(["", null, null]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            ["cacheGet", -128, "01"],
            ["cacheGet", -1, "01"],
            ["cacheGet", 0, "01"],
            ["cacheGet", 127, "01"]
        ]),
        json!(["0080", null, "0000", "007f"]),
    );
    check(rows);
}

#[test]
fn generational_cache_promotes_a_read_key_for_ten_generations() {
    let mut actions = vec![json!(["set", "hot", 1])];
    for _ in 0..10 {
        actions.extend([json!(["age"]), json!(["get", "hot"])]);
    }
    actions.push(json!(["stats"]));
    let mut reads = vec![json!(1); 10];
    reads.push(json!([1, false]));
    one(
        "LG09",
        json!(["listgaps", "generation", actions]),
        json!(reads),
    );
}

#[test]
fn generational_cache_replacement_expires_after_two_unused_generations() {
    one(
        "LG10",
        json!([
            "listgaps",
            "generation",
            [
                ["set", "key", 1],
                ["age"],
                ["set", "key", 2],
                ["stats"],
                ["get", "key"],
                ["age"],
                ["age"],
                ["get", "key"],
                ["stats"]
            ]
        ]),
        json!([[1, false], 2, null, [0, true]]),
    );
}

#[test]
fn generational_cache_nil_removes_old_and_young_keys_independently() {
    one(
        "LG11",
        json!([
            "listgaps",
            "generation",
            [
                ["set", "old", 1],
                ["age"],
                ["set", "old", null],
                ["stats"],
                ["get", "old"],
                ["set", "young", 2],
                ["set", "young", null],
                ["stats"],
                ["get", "young"]
            ]
        ]),
        json!([[0, true], null, [0, true], null]),
    );
}

#[test]
fn generational_cache_clear_removes_both_populated_generations() {
    one(
        "LG12",
        json!([
            "listgaps",
            "generation",
            [
                ["set", "old", 1],
                ["age"],
                ["set", "young", 2],
                ["stats"],
                ["clear"],
                ["stats"],
                ["get", "old"],
                ["get", "young"]
            ]
        ]),
        json!([[2, false], [0, true], null, null]),
    );
}
