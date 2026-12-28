use super::*;

fn file_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn late_references_credit_each_peer_once_across_resize_retype_and_reopen() {
    file_case(
        "files-stats",
        vec![
            (
                json!([
                    "files",
                    "storage",
                    ["add", 1, 0, 10, "shared", 3],
                    ["size", "shared", 5000],
                    ["add", 1, 0, 10, "shared", 3],
                    ["add", 1, 0, 11, "shared", 3],
                    ["add", 2, 1, 20, "shared", 3],
                    ["refs", "missing", "shared"],
                    ["stats", [3, 4], [1, 2, 3]]
                ]),
                json!([
                    [["shared", [[1, 0, 10], [1, 0, 11], [2, 1, 20]]]],
                    [5000, [5000, 0], [[5000, 0], [5000, 0], [0, 0]]]
                ]),
            ),
            (
                json!([
                    "files",
                    "storage",
                    [
                        "batch",
                        [[1, 0, 12, "a", 3, 10000], [2, 0, 21, "b", 4, 7000]]
                    ],
                    ["size", "shared", 4000],
                    ["stats", [3, 4], [1, 2]],
                    ["filter", 2, 3]
                ]),
                json!([
                    [21000, [14000, 7000], [[14000, 0], [4000, 7000]]],
                    [["shared"], ["b"]]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "files",
                    "storage",
                    ["stats", [3, 4], [1, 2]],
                    ["add", 3, 2, 30, "shared", 4],
                    ["stats", [3, 4], [1, 2, 3]],
                    ["filter", 1, 3],
                    ["filter", 2, 3]
                ]),
                json!([
                    [21000, [14000, 7000], [[14000, 0], [4000, 7000]]],
                    [
                        21000,
                        [10000, 11000],
                        [[10000, 4000], [0, 11000], [0, 4000]]
                    ],
                    [["a"], ["shared"]],
                    [[], ["b", "shared"]]
                ]),
            ),
            (
                json!([
                    "files",
                    "storage",
                    ["remove", "shared", "missing", "shared"],
                    ["stats", [3, 4], [1, 2, 3]],
                    ["refs", "shared", "a", "b"]
                ]),
                json!([
                    [17000, [10000, 7000], [[10000, 0], [0, 7000], [0, 0]]],
                    [["a", [[1, 0, 12]]], ["b", [[2, 0, 21]]]]
                ]),
            ),
        ],
    );
}

#[test]
fn storage_pruning_honors_type_peer_and_manual_exceptions() {
    file_case(
        "files-prune",
        vec![
            (
                json!([
                    "files",
                    "storage",
                    [
                        "batch",
                        [
                            [1, 0, 1, "a", 3, 10],
                            [1, 0, 2, "b", 3, 20],
                            [1, 0, 3, "c", 4, 30],
                            [2, 0, 4, "d", 3, 40],
                            [2, 0, 5, "e", 4, 50],
                            [2, 0, 6, "a", 3, 10]
                        ]
                    ],
                    ["stats", [3, 4], [1, 2]],
                    ["prune", 1, [3], ["c", "d"], ["b"]],
                    ["stats", [3, 4], [1, 2]],
                    ["filter", 2, 3]
                ]),
                json!([
                    [150, [70, 80], [[30, 30], [50, 50]]],
                    ["a", "c"],
                    [110, [60, 50], [[20, 0], [40, 50]]],
                    [["d"], ["e"]]
                ]),
            ),
            (
                json!([
                    "files",
                    "storage",
                    ["prune", null, [3], ["e"], ["e"]],
                    ["stats", [3, 4], [1, 2]],
                    ["prune", null, [3, 4], [], []],
                    ["stats", [3, 4], [1, 2]]
                ]),
                json!([
                    ["b", "d"],
                    [50, [0, 50], [[0, 0], [0, 50]]],
                    ["e"],
                    [0, [0, 0], [[0, 0], [0, 0]]]
                ]),
            ),
        ],
    );
}

#[test]
fn media_retention_handles_are_independent_and_force_removal_overrides_them() {
    file_case(
        "files-retain",
        vec![(
            json!([
                "files",
                "media",
                ["write", 1, "ff00"],
                ["write", 2, "aa"],
                ["keep", 1, "a"],
                ["keep", 1, "b"],
                ["remove", false, 1, 2],
                ["read", 1],
                ["read", 2],
                ["release", "a"],
                ["remove", false, 1],
                ["release", "b"],
                ["remove", false, 1],
                ["read", 1],
                ["write", 1, "aabb"],
                ["keep", 1, "c"],
                ["remove", true, 1],
                ["read", 1],
                ["release", "c"]
            ]),
            json!([
                ["test-2"],
                [false, "ff00"],
                [false, null],
                [],
                ["test-1"],
                [false, null],
                ["test-1"],
                [false, null]
            ]),
        )],
    );
}

#[test]
fn suspended_resources_discard_writes_without_blocking_other_ids() {
    file_case(
        "files-suspend",
        vec![(
            json!([
                "files",
                "media",
                ["suspend", 1],
                ["write", 1, "ff"],
                ["write", 2, "1234"],
                ["read", 1],
                ["read", 2],
                ["resume", 1],
                ["read", 1],
                ["write", 1, "ab00"],
                ["read", 1]
            ]),
            json!([
                [true, null],
                [false, "1234"],
                [false, null],
                [false, "ab00"]
            ]),
        )],
    );
}

#[test]
fn temp_names_isolate_allocations_and_reuse_live_file_links() {
    let cases = [
        ("report.pdf", "report.pdf"),
        ("..report.pdf", "__report.pdf"),
        ("..", "__"),
        ("../secret.txt", "___secret.txt"),
        ("a/b/c.txt", "a_b_c.txt"),
        ("../../n", "___.._n"),
        ("/a/b", "_a_b"),
        (".hidden", ".hidden"),
        ("春/日🌿.txt", "春_日🌿.txt"),
    ];
    let mut op = vec![json!("files"), json!("temp")];
    let mut expected = vec![];
    for (name, safe) in cases {
        op.push(json!(name));
        expected.push(json!([safe, true, true, safe, true, "0001ff"]));
    }
    let mut rows = vec![];
    push(
        &mut rows,
        "files-temp",
        Value::Array(op),
        Value::Array(expected),
        json!([]),
    );
    export_rows(&rows);
    let want = super::expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        for observation in replies[0]["reads"].as_array_mut().unwrap() {
            let [normalized, base, paths, bytes] = observation.as_array().unwrap().as_slice()
            else {
                panic!("invalid temporary file observations: {observation}");
            };
            let [file, extra, link, other] = paths.as_array().unwrap().as_slice() else {
                panic!("invalid temporary paths: {paths}");
            };
            let [file, extra, link, other] =
                [file, extra, link, other].map(|path| path.as_str().unwrap());
            let normalized = Path::new(normalized.as_str().unwrap());
            let base = Path::new(base.as_str().unwrap());
            *observation = json!([
                normalized.file_name().unwrap().to_str().unwrap(),
                normalized.parent().and_then(Path::parent) == Some(base),
                file != extra,
                Path::new(other).file_name().unwrap().to_str().unwrap(),
                link == other,
                bytes
            ]);
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn cleanup_observes_cutoff_recursion_link_identity_cancellation_and_early_stop() {
    let safe = json!([true, true, true]);
    file_case(
        "files-scan",
        vec![
            (
                json!([
                    "files",
                    "timestamps",
                    -1,
                    0,
                    1234,
                    2147483646,
                    2147483647,
                    4294967296_i64
                ]),
                json!([0, 0, 1234, 2147483646, 2147483646, 2147483646]),
            ),
            (
                json!(["files", "scan", 0, false, 10, false]),
                json!([
                    45,
                    0,
                    [],
                    [[5, ["old"]], [17, ["item", "item_partial"]], [23, ["new"]]],
                    safe
                ]),
            ),
            (
                json!(["files", "scan", 0, true, 2, false]),
                json!([56, 0, [], [[5, ["old"]], [11, ["sub/child"]]], safe]),
            ),
            (
                json!(["files", "scan", 200, true, 10, false]),
                json!([
                    40,
                    2,
                    ["old", "sub/child"],
                    [[17, ["item", "item_partial"]], [23, ["new"]]],
                    safe
                ]),
            ),
            (
                json!(["files", "scan", 201, true, 10, false]),
                json!([
                    23,
                    4,
                    ["item", "item_partial", "old", "sub/child"],
                    [[23, ["new"]]],
                    safe
                ]),
            ),
            (
                json!(["files", "scan", 301, true, 10, false]),
                json!([
                    0,
                    5,
                    ["item", "item_partial", "new", "old", "sub/child"],
                    [],
                    safe
                ]),
            ),
            (
                json!(["files", "scan", 301, true, 10, true]),
                json!([0, 0, [], [], safe]),
            ),
        ],
    );
}
