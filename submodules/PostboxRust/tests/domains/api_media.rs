use super::*;

#[test]
fn media_paths_preserve_dotted_ids_and_strip_only_the_outer_partial_suffix() {
    let id = "preview.v2_partial";
    let variant = "thumb.v1:small";
    let mut rows = vec![];
    for (short_lived, folder) in [(false, "cache"), (true, "short-cache")] {
        let complete = format!("{folder}/{id}:{variant}");
        let short_prefix = format!("short-cache/{id}");
        push(
            &mut rows,
            "REV-media-dotted-paths",
            json!(["cache", "paths", id, variant, short_lived]),
            json!([
                [
                    id,
                    "preview.v2_partial_partial",
                    id,
                    id,
                    complete,
                    complete,
                    complete,
                    complete,
                    complete,
                    complete,
                    short_prefix,
                    short_prefix
                ],
                ["preview.v2", id, id, "preview.v2_partial.jpg"]
            ]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn cache_variant_overwrite_replaces_bytes_and_updates_canonical_index_size() {
    let mut rows = vec![];
    for (operation, expected) in [
        (
            json!(["cache", "store", "asset", "wave", false, "00112233"]),
            json!([]),
        ),
        (
            json!(["cache", "store", "asset", "wave", true, "abcd"]),
            json!([]),
        ),
        (
            json!(["cache", "read", "asset", "wave", false, null]),
            json!(["cache/asset:wave", true, 0, 4, "00112233"]),
        ),
        (
            json!(["cache", "store", "asset", "wave", false, "ee"]),
            json!([]),
        ),
        (
            json!(["cache", "read", "asset", "wave", false, null]),
            json!(["cache/asset:wave", true, 0, 1, "ee"]),
        ),
        (
            json!(["cache", "read", "asset", "wave", true, null]),
            json!(["short-cache/asset:wave", true, 0, 2, "abcd"]),
        ),
        (
            json!(["cache", "cache-index"]),
            json!([["cache/asset:wave", "short-cache/asset:wave"], 3]),
        ),
    ] {
        push(
            &mut rows,
            "REV-media-cache-overwrite",
            operation,
            expected,
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn range_fetch_parameters_select_requested_window_or_contiguous_prefix() {
    for (case_id, random_access, start) in [
        ("REV-media-fetch-random-access", true, 4),
        ("REV-media-fetch-sequential", false, 0),
    ] {
        let mut rows = vec![];
        push(
            &mut rows,
            case_id,
            json!([
                "fetch",
                ["range", "window", 4, 8, 2, random_access],
                ["events", "requests"],
                ["counts"]
            ]),
            json!([[[[start, 8, 2]]], [1, 0]]),
            json!([]),
        );
        check(rows);
    }
}

#[test]
fn media_context_ids_coalesce_duplicate_listeners_until_last_disposal() {
    let mut rows = vec![];
    for (ids, remaining) in [
        (json!(["oak", "ash", "oak"]), json!(["ash", "oak"])),
        (json!(["ash", "oak"]), json!(["oak"])),
    ] {
        push(
            &mut rows,
            "REV-media-contexts",
            json!(["media", "contextIds", "watch", ids]),
            json!([[], ["ash", "oak"], remaining, [], ["ash", "oak"]]),
            json!([]),
        );
    }
    check(rows);
}
