use super::*;

fn media_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn media_fetch_local_hit_reopen_keep_and_force_remove() {
    media_case(
        "media-fetch",
        vec![
            (json!(["media", "read", "a"]), json!([false, 0, 0, null])),
            (
                json!(["media", "fetch", "a", "00ff00334455"]),
                json!(["remote", ["61"]]),
            ),
            (
                json!(["media", "read", "a"]),
                json!([true, 0, 6, "00ff00334455"]),
            ),
            (
                json!(["media", "fetch", "a", "aaaaaaaaaaaa"]),
                json!(["local", []]),
            ),
            (json!(["media", "ranges", "a"]), json!([[0, 6]])),
            (json!(["restart"]), json!([])),
            (
                json!(["media", "fetch", "a", "ffffffffffff"]),
                json!(["local", []]),
            ),
            (json!(["media", "remove", "a", true, false]), json!([])),
            (
                json!(["media", "read", "a"]),
                json!([true, 0, 6, "00ff00334455"]),
            ),
            (json!(["media", "remove", "a", true, true]), json!(["61"])),
            (json!(["media", "read", "a"]), json!([false, 0, 0, null])),
            (
                json!(["media", "fetch", "a", "1234"]),
                json!(["remote", ["61"]]),
            ),
            (json!(["media", "read", "a"]), json!([true, 0, 2, "1234"])),
        ],
    );
}

#[test]
fn media_copy_move_overwrite_clipping_and_removal() {
    media_case(
        "media-store",
        vec![
            (json!(["media", "put", "a", "00ff010203"]), json!([])),
            (json!(["media", "copy", "a", "b"]), json!([])),
            (json!(["media", "move", "b", "c"]), json!([])),
            (json!(["media", "move", "c", "c"]), json!([])),
            (json!(["media", "put", "a", "fedc"]), json!([])),
            (json!(["media", "read", "a"]), json!([true, 0, 2, "fedc"])),
            (json!(["media", "read", "b"]), json!([false, 0, 0, null])),
            (
                json!(["media", "read", "c"]),
                json!([true, 0, 5, "00ff010203"]),
            ),
            (
                json!(["media", "slice", "c", 5, -5, 2]),
                json!([true, true, "00ff"]),
            ),
            (
                json!(["media", "slice", "c", 5, 2, 9]),
                json!([true, true, "010203"]),
            ),
            (
                json!(["media", "slice", "c", 5, 7, 9]),
                json!([true, true, ""]),
            ),
            (
                json!(["media", "slice", "c", 5, 3, 3]),
                json!([true, true, ""]),
            ),
            (json!(["media", "remove", "a", false, false]), json!(["61"])),
            (json!(["restart"]), json!([])),
            (json!(["media", "read", "a"]), json!([false, 0, 0, null])),
            (
                json!(["media", "read", "c"]),
                json!([true, 0, 5, "00ff010203"]),
            ),
        ],
    );
}

#[test]
fn media_sparse_ranges_overlap_restart_and_hole_fill() {
    media_case(
        "media-sparse",
        vec![
            (json!(["media", "part", "b", 6, "06070809"]), json!([])),
            (json!(["media", "part", "b", 0, "000102"]), json!([])),
            (json!(["media", "ranges", "b"]), json!([[0, 3], [6, 10]])),
            (
                json!(["media", "slice", "b", 12, 1, 7]),
                json!([false, false, ""]),
            ),
            (
                json!(["media", "slice", "b", 12, 7, 9]),
                json!([true, true, "0708"]),
            ),
            (json!(["restart"]), json!([])),
            (json!(["media", "ranges", "b"]), json!([[0, 3], [6, 10]])),
            (json!(["media", "part", "b", 2, "aabbccdd06"]), json!([])),
            (json!(["media", "ranges", "b"]), json!([[0, 10]])),
            (
                json!(["media", "slice", "b", 12, 0, 10]),
                json!([true, true, "0001aabbccdd06070809"]),
            ),
            (
                json!(["media", "slice", "b", 12, 9, 11]),
                json!([false, false, ""]),
            ),
            (json!(["media", "remove", "b", false, true]), json!(["62"])),
            (json!(["media", "ranges", "b"]), json!([])),
            (
                json!(["media", "slice", "b", 12, 0, 2]),
                json!([false, false, ""]),
            ),
        ],
    );
}

#[test]
fn media_representations_isolated_by_variant_resource_and_lifetime() {
    media_case(
        "media-cache",
        vec![
            (
                json!(["media", "representation", "a", "small", false]),
                json!([false, 0, 0, null]),
            ),
            (
                json!(["media", "cache", "a", "small", false, "deadbeef"]),
                json!(["cache/61:small"]),
            ),
            (
                json!(["media", "cache", "a", "small", true, "ccdd"]),
                json!(["short-cache/61:small"]),
            ),
            (
                json!(["media", "cache", "a", "big", false, "010203"]),
                json!(["cache/61:big"]),
            ),
            (
                json!(["media", "cache", "b", "small", false, "80"]),
                json!(["cache/62:small"]),
            ),
            (
                json!(["media", "representation", "a", "small", false]),
                json!([true, 0, 4, "deadbeef"]),
            ),
            (
                json!(["media", "cache", "a", "small", false, "11"]),
                json!(["cache/61:small"]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["media", "representation", "a", "small", false]),
                json!([true, 0, 1, "11"]),
            ),
            (
                json!(["media", "representation", "a", "small", true]),
                json!([true, 0, 2, "ccdd"]),
            ),
            (
                json!(["media", "representation", "a", "big", false]),
                json!([true, 0, 3, "010203"]),
            ),
            (
                json!(["media", "representation", "b", "small", false]),
                json!([true, 0, 1, "80"]),
            ),
            (json!(["media", "read", "a"]), json!([false, 0, 0, null])),
        ],
    );
}

#[test]
fn media_map_round_trip_truncation_reset_and_invalid_checksum() {
    let start = 1_i64 << 34;
    media_case(
        "media-map",
        vec![
            (
                json!([
                    "media",
                    "map",
                    ["fill", start, start + 10],
                    ["fill", 1, 6],
                    ["progress", 0.25],
                    ["limit", start + 10],
                    ["state"],
                    ["save"]
                ]),
                json!([[15, start + 10, 0.25, [[1, 6], [start, start + 10]]]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "media",
                    "map",
                    ["load"],
                    ["state"],
                    ["contains", start + 8, start + 30],
                    ["contains", 4, 8],
                    ["contains", start + 15, start + 20],
                    ["damage"],
                    ["load"],
                    ["reset"],
                    ["state"]
                ]),
                json!([
                    true,
                    [15, start + 10, null, [[1, 6], [start, start + 10]]],
                    [start + 8, start + 10],
                    null,
                    [start + 10, start + 10],
                    false,
                    [0, null, null, []]
                ]),
            ),
        ],
    );
}

#[test]
fn media_map_union_matches_byte_coverage() {
    let mut coverage = [false; 257];
    let mut actions = vec![json!("media"), json!("map")];
    let mut reads = Vec::new();
    for i in 0..80_usize {
        let lower = i * 73 % 241;
        let upper = lower + 1 + (i * 11 % 16);
        coverage[lower..upper].fill(true);
        actions.push(json!(["fill", lower, upper]));
        actions.push(json!(["state"]));
        let mut ranges = Vec::new();
        let mut p = 0;
        while p < coverage.len() {
            if !coverage[p] {
                p += 1;
                continue;
            }
            let begin = p;
            while p < coverage.len() && coverage[p] {
                p += 1;
            }
            ranges.push([begin, p]);
        }
        let sum = coverage.iter().filter(|&&present| present).count();
        reads.push(json!([sum, null, null, ranges]));
        for (lo, hi) in [(lower, upper), (lower, upper + 1)] {
            actions.push(json!(["contains", lo, hi]));
            reads.push(if coverage[lo..hi].iter().all(|&b| b) {
                json!([lo, hi])
            } else {
                Value::Null
            });
        }
    }
    media_case(
        "media-map-union",
        vec![(Value::Array(actions), Value::Array(reads))],
    );
}
