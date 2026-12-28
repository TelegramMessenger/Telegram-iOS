use super::*;

type Index = [i64; 4];
const A: Index = [17, 0, 9, 10];
const B: Index = [17, 0, 3, 20];
const C: Index = [17, 0, 6, 20];
const D: Index = [17, 0, 1, 50];

fn record(
    index: Index,
    thread: Option<i64>,
    tag: u32,
    global: u32,
    local: u32,
    custom: &[&str],
) -> Value {
    json!([index, thread, tag, global, local, custom])
}

fn scope(peer: i64, ns: i32, thread: Option<i64>, tag: u32, custom: Option<&str>) -> Value {
    json!([peer, ns, thread, tag, custom])
}

fn step(rows: &mut Vec<Value>, case: &str, actions: Vec<Value>, reads: Value) {
    let mut op = vec![json!("taggaps")];
    op.extend(actions);
    push(rows, case, json!(op), reads, json!([]));
}

#[test]
fn regular_tag_rank_ranges_and_random_fallback_follow_index_order() {
    let mut rows = vec![];
    let regular = scope(17, 0, None, 2, None);
    let other_tag = scope(17, 0, None, 4, None);
    step(
        &mut rows,
        "TG01",
        vec![
            json!([
                "put",
                [
                    record(C, None, 2, 0, 1, &[]),
                    record(A, None, 2, 0, 1, &[]),
                    record(D, None, 2, 0, 1, &[]),
                    record(B, None, 2, 0, 1, &[])
                ]
            ]),
            json!(["diagnostic-indices"]),
            json!([
                "put",
                [
                    record([18, 0, 3, 20], None, 2, 0, 1, &[]),
                    record([17, 1, 3, 20], None, 2, 0, 1, &[]),
                    record([17, 0, 5, 22], None, 4, 0, 0, &[])
                ]
            ]),
            json!(["location", regular, [9, 10]]),
            json!(["location", regular, [3, 20]]),
            json!(["location", regular, [6, 20]]),
            json!(["location", regular, [1, 50]]),
            json!(["location", regular, [3, 24]]),
            json!(["location", other_tag, [3, 20]]),
            json!(["sides", regular, null, false, null, 2]),
            json!(["sides", regular, [6, 20], true, [9, 10], 8]),
            json!(["sides", regular, [6, 20], false, [9, 10], 8]),
            json!(["range", regular, 1, 4, [9, 10], [1, 50], true, 1]),
            json!(["range", regular, 2, 9, [6, 20], [3, 20], false, 2]),
            json!(["count", regular, [3, 20], [6, 20]]),
            json!(["eligible", regular, [3, 100], [3]]),
            json!(["eligible", regular, [100, 3], [3]]),
            json!(["local", 1]),
            json!(["delete", [C]]),
            json!(["location", regular, [3, 20]]),
        ],
        json!([
            [A, B, C, D],
            [0, 4],
            [1, 4],
            [2, 4],
            [3, 4],
            null,
            null,
            [[D, C], [A, B]],
            [[C, B], [C, D]],
            [[B], [D]],
            [B],
            [A, B],
            2,
            B,
            null,
            [
                [17, 0, 1],
                [17, 0, 3],
                [18, 0, 3],
                [17, 0, 6],
                [17, 0, 9],
                [17, 1, 3]
            ],
            [1, 3]
        ]),
    );
    check(rows);
}

#[test]
fn all_tag_indices_continue_after_the_first_thousand() {
    let mut rows = vec![];
    let records: Vec<Value> = (1..=1003)
        .map(|id| record([43, 0, id, 100], None, 2, 0, 0, &[]))
        .collect();
    let ordered: Vec<Index> = (1..=1003).rev().map(|id| [43, 0, id, 100]).collect();
    step(
        &mut rows,
        "TG02",
        vec![
            json!(["put", records]),
            json!(["all", scope(43, 0, None, 2, None)]),
            json!(["location", scope(43, 0, None, 2, None), [1000, 100]]),
        ],
        json!([ordered, [999, 1003]]),
    );
    check(rows);
}

#[test]
fn custom_tag_and_regular_tag_intersections_obey_thread_and_cursor_bounds() {
    let mut rows = vec![];
    let intersection = scope(17, 0, Some(7), 2, Some("aa"));
    let custom_only = scope(17, 0, Some(7), 0, Some("aa"));
    let other_thread = scope(17, 0, Some(8), 2, Some("aa"));
    let other_namespace = scope(17, 1, Some(7), 2, Some("aa"));
    let other_custom = scope(17, 0, Some(7), 2, Some("bb"));
    let another_thread = [17, 0, 12, 21];
    let another_tag = [17, 0, 13, 23];
    let plain_custom = [17, 0, 14, 24];
    let namespaced = [17, 1, 3, 20];
    step(
        &mut rows,
        "TG03",
        vec![
            json!(["tag-id", "aa"]),
            json!(["put", [record(A, Some(7), 2, 0, 0, &["aa"])]]),
            json!(["tag-id", "aa"]),
            json!([
                "put",
                [
                    record(B, Some(7), 2, 0, 0, &["aa"]),
                    record(C, Some(7), 2, 0, 0, &["aa"]),
                    record(D, Some(7), 2, 0, 0, &["aa"]),
                    record(another_thread, Some(8), 2, 0, 0, &["aa"]),
                    record(another_tag, Some(7), 2, 0, 0, &["bb"]),
                    record(plain_custom, Some(7), 4, 0, 0, &["aa"]),
                    record(namespaced, Some(7), 2, 0, 0, &["aa"])
                ]
            ]),
            json!(["tag-id", "bb"]),
            json!(["location", intersection, [3, 20]]),
            json!(["location", intersection, [13, 23]]),
            json!(["location", other_thread, [12, 21]]),
            json!(["location", other_namespace, [3, 20]]),
            json!(["location", other_custom, [13, 23]]),
            json!(["sides", intersection, null, false, null, 2]),
            json!(["sides", intersection, [6, 20], true, [9, 10], 8]),
            json!(["sides", intersection, [6, 20], false, [9, 10], 8]),
            json!(["sides", custom_only, null, false, null, 2]),
            json!(["sides", custom_only, [6, 20], true, [9, 10], 8]),
            json!(["sides", custom_only, [6, 20], false, [9, 10], 8]),
            json!(["count", intersection, [3, 20], [6, 20]]),
            json!(["delete", [C]]),
            json!(["location", intersection, [3, 20]]),
        ],
        json!([
            null,
            1,
            2,
            [1, 4],
            null,
            [0, 1],
            [0, 1],
            [0, 1],
            [[D, C], [A, B]],
            [[C, B], [C, D]],
            [[B], [D]],
            [[D, plain_custom], [A, B]],
            [[C, B], [C, plain_custom, D]],
            [[B], [plain_custom, D]],
            2,
            [1, 3]
        ]),
    );
    check(rows);
}

fn global_row(kind: &str, index: Index) -> Value {
    json!([kind, index])
}

#[test]
fn global_tags_read_neighbors_and_resolve_both_entry_types() {
    let mut rows = vec![];
    let hole = [22, 0, 2, 15];
    let i1 = [17, 0, 1, 20];
    let i2 = [22, 0, 4, 30];
    let i3 = [17, 0, 7, 40];
    let i4 = [17, 0, 9, 50];
    let i5 = [22, 0, 10, 60];
    let g = |i| global_row("message", i);
    let h = global_row("hole", hole);
    let records: Vec<Value> = [i1, i2, i3, i4, i5]
        .into_iter()
        .map(|idx| record(idx, None, 0, 1, 0, &[]))
        .collect();
    step(
        &mut rows,
        "TG04",
        vec![
            json!(["global-replace-hole", 1, null, hole]),
            json!(["put", records]),
            json!(["global-get", 1, hole]),
            json!(["global-get", 1, i3]),
            json!(["global-get", 1, [17, 0, 7, 41]]),
            json!(["global-earlier", 1, null, 2]),
            json!(["global-earlier", 1, i3, 6]),
            json!(["global-later", 1, null, 2]),
            json!(["global-later", 1, i3, 6]),
            json!(["global-window", 1, i3, 3]),
            json!(["global-resolved", 1, i1, 6]),
            json!(["global-replace-hole", 1, hole, null]),
            json!(["global-get", 1, hole]),
        ],
        json!([
            h,
            g(i3),
            null,
            [g(i5), g(i4)],
            [g(i2), g(i1), h],
            [h, g(i1)],
            [g(i4), g(i5)],
            [[g(i2), g(i3), g(i4)], g(i1), g(i5)],
            [hole, i1, i2, i3, i4, i5],
            null
        ]),
    );
    check(rows);
}

#[test]
fn invalidated_tag_keys_distinguish_custom_tags_and_thread_versions() {
    let mut rows = vec![];
    let plain = scope(17, 0, Some(7), 2, None);
    let aa = scope(17, 0, Some(7), 2, Some("aa"));
    let bb = scope(17, 0, Some(7), 2, Some("bb"));
    let thread8 = scope(17, 0, Some(8), 2, Some("aa"));
    let root_custom = scope(17, 0, None, 2, Some("aa"));
    let root = scope(17, 0, None, 2, None);
    let regular4 = scope(17, 0, None, 4, None);
    let namespace1 = scope(17, 1, None, 2, None);
    let peer18 = scope(18, 0, None, 2, None);
    let full = |key: &Value, version: i32| {
        let mut row = key.as_array().unwrap().to_vec();
        row.push(json!(version));
        json!(row)
    };
    step(
        &mut rows,
        "TG05",
        vec![
            json!(["get-invalidation", aa]),
            json!(["invalidate", plain]),
            json!(["invalidate", aa]),
            json!(["invalidate", aa]),
            json!(["invalidate", bb]),
            json!(["invalidate", thread8]),
            json!(["get-invalidation", aa]),
            json!(["get-including-custom", plain]),
            json!([
                "sort-invalidations",
                [
                    peer18,
                    namespace1,
                    root,
                    root_custom,
                    thread8,
                    aa,
                    plain,
                    bb,
                    regular4
                ]
            ]),
            json!(["compare-invalidations", root, namespace1]),
            json!(["compare-invalidations", aa, aa]),
        ],
        json!([
            null,
            full(&aa, 1),
            [full(&plain, 0), full(&aa, 1), full(&bb, 0)],
            [
                full(&aa, 0),
                full(&bb, 0),
                full(&plain, 0),
                full(&thread8, 0),
                full(&root_custom, 0),
                full(&root, 0),
                full(&regular4, 0),
                full(&namespace1, 0),
                full(&peer18, 0)
            ],
            [true, false],
            [false, false]
        ]),
    );
    check(rows);
}
