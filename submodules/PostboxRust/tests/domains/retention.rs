use super::*;

fn step(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

fn store(rows: &mut Vec<Value>, id: &str, actions: Value, reads: Value) {
    let mut op = vec![json!("retention"), json!("store")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    step(rows, id, Value::Array(op), reads);
}

#[test]
fn storage_retention_defers_gated_writes_removes_peer_sets_and_resets() {
    let mut rows = vec![];
    let id = "RT01";
    let a = json!(["a", [[1, 0, 10], [2, 1, 20]]]);
    let b = json!(["b", [[2, 0, 21]]]);
    let c = json!(["c", [[3, 0, 30]]]);
    let z = json!(["z", [[0, 0, 0]]]);
    store(
        &mut rows,
        id,
        json!([
            ["gate", false],
            [
                "batch",
                [
                    [1, 0, 10, "a", 3, 12],
                    [2, 1, 20, "a", 3, 12],
                    [2, 0, 21, "b", 4, 14],
                    [3, 0, 30, "c", 3, 8],
                    [0, 0, 0, "z", 0, 5]
                ]
            ],
            ["total"],
            ["drain"],
            ["gate", true],
            ["total"],
            ["drain"],
            ["all"],
            ["get", ["b", "c", "z", "a"]],
            ["peers"]
        ]),
        json!([0, [0], 39, [39], [a, b, c], [a, b, c, z], [1, 2, 3]]),
    );
    store(
        &mut rows,
        id,
        json!([
            ["removePeers", [1, 2], ["b", "c", "missing"], ["b", "c"]],
            ["get", ["a", "b", "c", "z"]],
            ["peers"],
            ["total"],
            ["reset"],
            ["total"],
            ["peers"],
            ["get", ["b", "c", "z"]],
            ["all"],
            ["stats", [0, 3, 4], [0, 1, 2, 3]],
            ["drain"]
        ]),
        json!([
            ["a", "missing"],
            [b, c, z],
            [2, 3],
            27,
            0,
            [],
            [],
            [],
            [[0, 0, 0], [[0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0]]],
            [39, 27, 0]
        ]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    store(
        &mut rows,
        id,
        json!([["total"], ["all"], ["peers"], ["get", ["a", "b", "c", "z"]]]),
        json!([0, [], [], []]),
    );
    check(rows);
}

#[test]
fn reopening_legacy_storage_rebuilds_peer_stats_after_resize_and_retype() {
    let mut rows = vec![];
    let id = "RT02";
    let summary = json!([[11, 7], [[0, 7], [11, 7], [0, 7]]]);
    store(
        &mut rows,
        id,
        json!([
            [
                "batch",
                [
                    [1, 0, 10, "a", 3, 12],
                    [2, 0, 20, "a", 3, 12],
                    [2, 0, 21, "a", 3, 20],
                    [3, 0, 30, "a", 4, 7],
                    [2, 0, 22, "b", 3, 11]
                ]
            ],
            ["stats", [3, 4], [1, 2, 3]],
            ["total"]
        ]),
        json!([summary, 18]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    step(&mut rows, id, json!(["retention", "legacy"]), json!([]));
    store(
        &mut rows,
        id,
        json!([
            ["stats", [3, 4], [1, 2, 3]],
            ["total"],
            ["get", ["a", "b"]],
            ["peers"]
        ]),
        json!([
            summary,
            18,
            [
                ["a", [[1, 0, 10], [2, 0, 20], [2, 0, 21], [3, 0, 30]]],
                ["b", [[2, 0, 22]]]
            ],
            [1, 2, 3]
        ]),
    );
    check(rows);
}

#[test]
fn cleanup_removes_expired_cache_entries_and_retains_root_and_markers() {
    let mut rows = vec![];
    let cache = json!([
        "cache/deep/expired",
        "cache/current",
        "animation-cache/expired",
        "short-cache/expired",
        "short-cache/current"
    ]);
    step(
        &mut rows,
        "RT03",
        json!([
            "retention",
            "cleanup",
            3600,
            120,
            1,
            [
                ["root-old", 11, 100],
                ["cache/deep/expired", 5, 100],
                ["cache/current", 6, null],
                ["cache/.encryption-configured", 7, 100],
                ["cache/.purge-journal", 8, 100],
                ["animation-cache/expired", 9, 100],
                ["short-cache/expired", 10, 100],
                ["short-cache/current", 12, null]
            ],
            [],
            ["root-old"],
            cache
        ]),
        json!([
            [
                "cache/.encryption-configured",
                "cache/.purge-journal",
                "cache/current",
                "root-old",
                "short-cache/current"
            ],
            ["root-old"],
            ["cache/current", "short-cache/current"],
            "1 short-lived files, 2 general files, 0 limit files"
        ]),
    );
    check(rows);
}

#[test]
fn cleanup_evicts_by_size_and_removes_links_without_dropping_metadata_only_resources() {
    const MIB: u64 = 1024 * 1024;
    let mut rows = vec![];
    step(
        &mut rows,
        "RT04",
        json!([
            "retention",
            "cleanup",
            i32::MAX,
            i32::MAX,
            1,
            [
                ["retained", 500 * MIB, 300],
                ["retained_partial.meta", 8, 50],
                ["old", 650 * MIB, 150],
                ["cache/ancient", 25 * MIB, 100],
                ["short-cache/fresh", 45 * MIB, null]
            ],
            [
                ["retained_partial", "retained", "hard"],
                ["old_partial", "old", "hard"]
            ],
            ["retained", "old"],
            ["cache/ancient", "short-cache/fresh"]
        ]),
        json!([
            ["retained", "retained_partial", "short-cache/fresh"],
            ["retained"],
            ["short-cache/fresh"],
            "0 short-lived files, 0 general files, 4 limit files"
        ]),
    );
    check(rows);
}

#[test]
fn cleanup_without_size_limit_only_applies_general_cache_age() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RT05",
        json!([
            "retention",
            "cleanup",
            3600,
            120,
            i32::MAX,
            [
                ["root-old", 4, 100],
                ["cache/old", 5, 100],
                ["short-cache/old", 6, 100]
            ],
            [],
            ["root-old"],
            ["cache/old", "short-cache/old"]
        ]),
        json!([
            ["root-old", "short-cache/old"],
            ["root-old"],
            ["short-cache/old"],
            "0 short-lived files, 1 general files, 0 limit files"
        ]),
    );
    check(rows);
}

#[test]
fn cleanup_touches_refresh_existing_files_only_after_batching() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RT06",
        json!([
            "retention",
            "touch",
            null,
            null,
            null,
            [["touch", 1, 100], ["untouched", 2, 100]],
            [],
            [],
            []
        ]),
        json!([true, 100, false]),
    );
    check(rows);
}

#[test]
fn cleanup_scan_maps_symlink_aliases_without_counting_target_bytes() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RT07",
        json!([
            "retention",
            "scan",
            [
                ["primary/item", 13, 100],
                ["outside/single", 17, 200],
                ["unmapped/fresh", 19, 300],
                ["unmapped/expired", 23, 100]
            ],
            [
                ["aliases/hard", "primary/item", "hard"],
                ["aliases/linked", "primary/item", "symbolic"],
                ["aliases/single", "outside/single", "symbolic"],
                ["aliases/missing", "outside/missing", "symbolic"]
            ],
            [
                ["primary", 0, true],
                ["aliases", 0, true],
                ["unmapped", 200, false],
                ["missing-directory", 0, true]
            ]
        ]),
        json!([
            [13, 0],
            [0, 0],
            [19, 1],
            [0, 0],
            [
                [13, ["aliases/hard", "aliases/linked", "primary/item"]],
                [0, ["aliases/single"]]
            ]
        ]),
    );
    check(rows);
}

#[test]
fn storage_clamps_negative_resize_in_type_and_peer_stats_across_reopen() {
    let mut rows = vec![];
    let id = "RT08";
    let stats = json!(["stats", [3, 4], [1, 2]]);
    let clamped = json!([[0, 9], [[0, 9], [0, 0]]]);
    store(
        &mut rows,
        id,
        json!([
            [
                "batch",
                [
                    [1, 0, 10, "shared", 3, 5],
                    [2, 0, 20, "shared", 3, 5],
                    [1, 0, 11, "other", 4, 9]
                ]
            ],
            stats,
            ["batch", [[1, 0, 10, "shared", 3, -1]]],
            stats
        ]),
        json!([[[5, 9], [[5, 9], [5, 0]]], clamped]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    store(
        &mut rows,
        id,
        json!([stats, ["total"], ["get", ["shared"]]]),
        json!([clamped, 9, [["shared", [[1, 0, 10], [2, 0, 20]]]]]),
    );
    check(rows);
}
