use super::*;

fn cache_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn media_cache_path_overloads_preserve_resource_and_variant_identity() {
    let paths = |folder| {
        let mut paths = vec![
            "asset-1".to_owned(),
            "asset-1_partial".into(),
            "asset-1".into(),
            "asset-1".into(),
        ];
        paths.extend(std::iter::repeat_n(format!("{folder}/asset-1:wave"), 6));
        paths.extend(["short-cache/asset-1".into(), "short-cache/asset-1".into()]);
        json!([paths, ["asset-1", "asset-1", "asset-1", "asset-1.jpg"]])
    };
    cache_case(
        "CA01",
        vec![
            (
                json!(["cache", "paths", "asset-1", "wave", false]),
                paths("cache"),
            ),
            (
                json!(["cache", "paths", "asset-1", "wave", true]),
                paths("short-cache"),
            ),
        ],
    );
}

#[test]
fn media_cache_accepts_typed_payloads_and_temporary_files_and_indexes_only_canonical_paths() {
    cache_case(
        "CA02",
        vec![
            (
                json!(["cache", "store", "item", "thumb", false, "01020304"]),
                json!([]),
            ),
            (
                json!(["cache", "store-temp", "item", "wave", true, "aabbcc"]),
                json!(["short-cache/item:wave", false]),
            ),
            (
                json!([
                    "cache",
                    "fetch-temp",
                    "item",
                    "preview",
                    true,
                    "cafe",
                    "jpg"
                ]),
                json!([
                    1,
                    [
                        ["short-cache/item_partial:preview", false, 0, 0, null],
                        ["short-cache/item:preview.jpg", true, 0, 2, "cafe"]
                    ]
                ]),
            ),
            (
                json!(["cache", "read", "item", "thumb", false, "png"]),
                json!(["cache/item:thumb.png", true, 0, 4, "01020304"]),
            ),
            (
                json!(["cache", "cache-index"]),
                json!([
                    [
                        "cache/item:thumb",
                        "short-cache/item:preview",
                        "short-cache/item:wave"
                    ],
                    9
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["cache", "fetch-temp", "item", "preview", true, "ffff", null]),
                json!([0, [["short-cache/item:preview", true, 0, 2, "cafe"]]]),
            ),
            (
                json!(["cache", "read", "item", "wave", true, null]),
                json!(["short-cache/item:wave", true, 0, 3, "aabbcc"]),
            ),
            (
                json!(["cache", "cache-index"]),
                json!([
                    [
                        "cache/item:thumb",
                        "short-cache/item:preview",
                        "short-cache/item:wave"
                    ],
                    9
                ]),
            ),
        ],
    );
}

#[test]
fn custom_cache_streams_reset_append_and_finalize_in_resource_or_variant_storage() {
    let append = json!([
        ["data", "aa55"],
        ["reset"],
        ["data", "00ff"],
        ["data", "1020"],
        ["done"]
    ]);
    cache_case(
        "CA03",
        vec![
            (
                json!(["cache", "custom", "wave", "item", false, "jpg", false, append]),
                json!([
                    1,
                    [
                        ["cache/item_partial:wave", false, 0, 0, null],
                        ["cache/item_partial:wave", false, 0, 2, "aa55"],
                        ["cache/item_partial:wave", false, 0, 0, ""],
                        ["cache/item_partial:wave", false, 0, 2, "00ff"],
                        ["cache/item_partial:wave", false, 0, 4, "00ff1020"],
                        ["cache/item:wave.jpg", true, 0, 4, "00ff1020"]
                    ]
                ]),
            ),
            (
                json!([
                    "cache",
                    "custom",
                    "standalone",
                    null,
                    true,
                    null,
                    true,
                    [["data", "aabbcc"], ["done"]]
                ]),
                json!([
                    1,
                    [
                        ["standalone_partial", false, 0, 0, null],
                        ["standalone", true, 0, 3, "aabbcc"]
                    ]
                ]),
            ),
            (
                json!(["cache", "cache-index"]),
                json!([["cache/item:wave", "standalone"], 7]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "cache",
                    "custom",
                    "wave",
                    "item",
                    false,
                    null,
                    false,
                    [["data", "ff"], ["done"]]
                ]),
                json!([0, [["cache/item:wave", true, 0, 4, "00ff1020"]]]),
            ),
            (
                json!(["cache", "custom", "wave", "item", true, null, true, null]),
                json!([0, [["short-cache/item_partial:wave", false, 0, 0, null]]]),
            ),
            (
                json!([
                    "cache",
                    "custom",
                    "standalone",
                    null,
                    false,
                    null,
                    true,
                    null
                ]),
                json!([0, [["standalone", true, 0, 3, "aabbcc"]]]),
            ),
            (
                json!(["cache", "cache-index"]),
                json!([["cache/item:wave", "standalone"], 7]),
            ),
        ],
    );
}

#[test]
fn media_cache_usage_classifies_paths_and_index_reconciles_stale_entries() {
    cache_case(
        "CA04",
        vec![
            (json!(["cache", "seed-usage"]), json!([])),
            (
                json!(["cache", "resource-usage"]),
                json!([4, 4, 0, true, 1_700_000_100, 1_700_000_100, 0, 4, 2, null]),
            ),
            (
                json!(["cache", "all-usage"]),
                json!([
                    ["draft", "draft_partial", 3],
                    ["draft", "draft_partial.meta", true],
                    ["known", "known", 4],
                    ["left", "left", 2],
                    [null, "scratch.mbtmp", 2]
                ]),
            ),
            (
                json!(["cache", "other-usage"]),
                json!([
                    4,
                    10,
                    10,
                    [
                        "animation-cache/nested/left:frame",
                        "cache/left:thumb",
                        "draft_partial",
                        "draft_partial.meta",
                        "left",
                        "scratch.mbtmp"
                    ]
                ]),
            ),
            (
                json!(["cache", "index"]),
                json!([["draft", "known", "left"], {"0": 3, "5": 2, "9": 4}]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["cache", "index"]),
                json!([["draft", "known", "left"], {"0": 3, "5": 2, "9": 4}]),
            ),
        ],
    );
}
