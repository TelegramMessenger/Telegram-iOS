use super::*;

type Index = [i32; 2];

fn window(anchor: Value, sorted: &[Index], limit: usize) -> Value {
    let split = match anchor.as_str() {
        Some("upper") => sorted.len(),
        Some("lower") => 0,
        _ => {
            let [id, time]: Index = serde_json::from_value(anchor.clone()).unwrap();
            sorted.partition_point(|&[i, t]| (t, i) <= (time, id))
        }
    };
    let start = split.saturating_sub(limit);
    let end = sorted.len().min(split + limit);
    let earlier = start.checked_sub(1).map(|i| sorted[i]);
    json!([
        anchor,
        &sorted[start..end],
        earlier,
        sorted.get(end),
        false,
        false,
        false,
        false,
        false
    ])
}

#[test]
fn history_anchor_windows_and_page_cursors() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "HV01", op, reads, json!([]));
    step(
        json!(["history", 0, "view", "upper", 3, true, [], []]),
        window(json!("upper"), &[], 3),
    );
    let sorted: Vec<Index> = (1..=13).map(|i| [2 * i, 100 + i / 3]).collect();
    let reversed: Vec<_> = sorted.iter().rev().collect();
    step(json!(["history", 0, "insert", reversed]), json!([]));
    for count in [2, 3, 7, 13] {
        for bound in ["lower", "upper"] {
            step(
                json!(["history", 0, "view", bound, count, true, [], []]),
                window(json!(bound), &sorted, count),
            );
        }
        for pair in &sorted {
            step(
                json!(["history", 0, "view", pair, count, true, [], []]),
                window(json!(pair), &sorted, count),
            );
        }
    }
    step(json!(["restart"]), json!([]));
    for id in 1..=27 {
        let resolved = sorted
            .iter()
            .find(|p| p[0] >= id)
            .map_or(json!("upper"), |p| json!(p));
        step(
            json!(["history", 0, "view", id, 2, true, [], []]),
            window(resolved, &sorted, 2),
        );
    }
    let visible: Vec<_> = sorted
        .iter()
        .copied()
        .filter(|[i, t]| ![2, 26].contains(i) && !(101..=102).contains(t))
        .collect();
    step(
        json!([
            "history",
            0,
            "view",
            [15, 102],
            15,
            true,
            [2, 26],
            [101, 102]
        ]),
        window(json!([15, 102]), &visible, 15),
    );
    check(rows);
}

#[test]
fn history_live_insert_evict_delete_and_refill() {
    let mut rows = vec![];
    let data = [[1, 10], [2, 20], [3, 30], [4, 40], [5, 50], [6, 60]];
    let top = |items: &[Index]| window(json!("upper"), items, 2);
    push(
        &mut rows,
        "HV02",
        json!(["history", 0, "insert", &data[..4]]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        "HV02",
        json!([
            "history",
            0,
            "watch",
            "upper",
            2,
            ["insert", &data[4..]],
            ["delete", [6]],
            ["delete", [4, 5]],
            ["delete", [1, 2, 3]]
        ]),
        json!([
            [["Initial", top(&data[..4])]],
            [["Generic", top(&data)]],
            [["Generic", top(&data[..5])]],
            [["Generic", top(&data[..3])]],
            [["Generic", top(&[])]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn history_gap_clipping_cached_anchor_and_fill() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "HV03", op, reads, json!([]));
    let data = [[1, 10], [2, 20], [3, 30], [4, 40], [5, 50]];
    step(json!(["history", 3, "insert", data]), json!([]));
    step(json!(["history", 3, "close", 1, i32::MAX - 1]), json!([]));
    step(json!(["history", 3, "hole", 3, 3]), json!([]));
    step(json!(["restart"]), json!([]));
    step(
        json!(["history", 3, "view", "upper", 8, true, [], []]),
        json!([
            "upper",
            &data[3..],
            null,
            null,
            true,
            false,
            false,
            false,
            false
        ]),
    );
    step(
        json!(["history", 3, "view", "lower", 8, true, [], []]),
        json!([
            "lower",
            &data[..2],
            null,
            null,
            false,
            true,
            false,
            false,
            false
        ]),
    );
    step(
        json!(["history", 3, "view", "upper", 8, false, [], []]),
        window(json!("upper"), &data, 8),
    );
    step(
        json!(["history", 3, "view", 3, 8, true, [], []]),
        json!(["upper", [], null, null, true, true, true, true, false]),
    );
    let loading = json!([data[2], [data[2]], null, null, true, true, true, true, true]);
    let filled = window(json!(data[2]), &data, 8);
    step(
        json!(["history", 3, "watch", 3, 8, ["close", 3, 3]]),
        json!([[["Initial", loading]], [["FillHole", filled]]]),
    );
    step(json!(["history", 3, "view", 3, 8, true, [], []]), filled);
    check(rows);
}

#[test]
fn history_interleaves_namespaces_above_anchor_without_duplicates() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "HV04", op, reads, json!([]));
    let ordered: Vec<[i32; 3]> = (0..20)
        .map(|rank| [rank % 2, 1 + rank / 2, 100 + rank])
        .collect();
    let mut inserts: Vec<_> = ordered
        .iter()
        .map(|&[ns, id, time]| [id, time, ns])
        .collect();
    inserts.sort_by_key(|&[id, _, ns]| (1 - ns, id));
    step(json!(["history", 0, "insert", inserts]), json!([]));
    for limit in [7, 8, 20] {
        step(
            json!(["history", 0, "view", "lower", limit, true, [], [], [0, 1]]),
            json!([
                "lower",
                &ordered[..limit],
                null,
                ordered.get(limit),
                false,
                false,
                false,
                false,
                false
            ]),
        );
    }
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        compare(&want, &replies).unwrap_or_else(|error| panic!("{exe}: {error}"));
        for reply in &replies[1..] {
            let entries = reply["reads"][1].as_array().unwrap();
            let mut ids = std::collections::BTreeSet::new();
            for entry in entries {
                let [namespace, id, _]: [i32; 3] = serde_json::from_value(entry.clone()).unwrap();
                assert!(ids.insert((namespace, id)), "duplicate {namespace}/{id}");
            }
        }
        replies[1]["reads"][1].as_array_mut().unwrap().swap(2, 3);
        assert!(compare(&want, &replies)
            .unwrap_err()
            .starts_with("\"HV04\"/2 "));
    }
}
