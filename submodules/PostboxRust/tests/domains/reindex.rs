use super::*;

fn reindex_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn summary(peers: &[(i32, bool, i32, i32, bool)]) -> Value {
    let mut categories = [[0; 4]; 3];
    let mut namespaces = [[0; 2]; 2];
    for &(peer, contact, primary, secondary, marked) in peers {
        let total = (primary + secondary).max(marked as i32);
        for i in [contact as usize, 2] {
            categories[i][0] += total;
            categories[i][1] += (total > 0) as i32;
            if peer != 2 {
                categories[i][2] += total;
                categories[i][3] += (total > 0) as i32;
            }
        }
        for (i, count) in [primary, secondary].into_iter().enumerate() {
            namespaces[i][0] += count;
            namespaces[i][1] += (count > 0) as i32;
        }
    }
    json!([
        categories[0],
        categories[1],
        categories[2],
        namespaces[0],
        namespaces[1]
    ])
}

#[test]
fn incremental_and_rebuilt_totals_agree_across_read_changes_and_group_moves() {
    let seed = json!([
        "reindex",
        ["seed", 1, 0, 100],
        ["seed", 2, 0, 200],
        ["seed", 3, 1, 300]
    ]);
    let mut steps = vec![(seed, json!([]))];
    let mut peers = [
        (1, false, 0, 0, false),
        (2, false, 0, 0, false),
        (3, false, 0, 0, false),
    ];
    for (id, ns, count) in [
        (1, 0, 3),
        (2, 0, 5),
        (1, 1, 7),
        (3, 0, 2),
        (1, 0, 1),
        (1, 1, 0),
        (2, 0, 0),
        (2, 1, 4),
    ] {
        if ns == 0 {
            peers[id - 1].2 = count;
        } else {
            peers[id - 1].3 = count;
        }
        let expected = json!([summary(&peers[..2]), summary(&peers[2..])]);
        steps.push((
            json!(["reindex", ["read", id, ns, count, false]]),
            json!([]),
        ));
        steps.push((
            json!(["reindex", ["stats", 0], ["stats", 1]]),
            expected.clone(),
        ));
        steps.push((
            json!(["reindex", ["rebuild"], ["stats", 0], ["stats", 1]]),
            expected,
        ));
    }
    peers[0].1 = true;
    peers[2].1 = true;
    steps.extend([
        (json!(["reindex", ["contacts", [1, 3]]]), json!([])),
        (
            json!(["reindex", ["stats", 0], ["stats", 1]]),
            json!([summary(&peers[..2]), summary(&peers[2..])]),
        ),
        (json!(["reindex", ["move", 2, 1]]), json!([])),
        (
            json!(["reindex", ["stats", 0], ["stats", 1]]),
            json!([summary(&peers[..1]), summary(&peers[1..])]),
        ),
        (json!(["reindex", ["move", 1, null]]), json!([])),
        (
            json!(["reindex", ["stats", 0], ["stats", 1]]),
            json!([summary(&[]), summary(&peers[1..])]),
        ),
        (
            json!(["reindex", ["rebuild"], ["stats", 0], ["stats", 1]]),
            json!([summary(&[]), summary(&peers[1..])]),
        ),
    ]);
    reindex_case("reindex-totals", steps);
}

#[test]
fn unread_mark_counts_as_one_for_badges_but_not_for_namespace_message_totals() {
    let marked = summary(&[(1, false, 0, 0, true)]);
    let contact = summary(&[(1, true, 0, 0, true)]);
    reindex_case(
        "reindex-mark",
        vec![
            (json!(["reindex", ["seed", 1, 0, 100]]), json!([])),
            (json!(["reindex", ["read", 1, 0, 0, true]]), json!([])),
            (
                json!(["reindex", ["stats", 0], ["rebuild"], ["stats", 0]]),
                json!([marked, marked]),
            ),
            (json!(["reindex", ["contacts", [1]]]), json!([])),
            (
                json!(["reindex", ["stats", 0], ["rebuild"], ["stats", 0]]),
                json!([contact, contact]),
            ),
            (json!(["reindex", ["contacts", []]]), json!([])),
            (json!(["reindex", ["stats", 0]]), json!([marked])),
            (json!(["reindex", ["read", 1, 0, 0, false]]), json!([])),
            (json!(["reindex", ["stats", 0]]), json!([summary(&[])])),
        ],
    );
}

#[test]
fn group_recalculation_repairs_only_the_requested_summary() {
    let root = summary(&[(1, false, 4, 0, false)]);
    let archived = summary(&[(2, false, 0, 5, false)]);
    let mut bad_root = root.clone();
    let mut bad_archive = archived.clone();
    bad_root[3] = json!([99, 9]);
    bad_archive[4] = json!([71, 7]);
    reindex_case(
        "reindex-repair",
        vec![
            (
                json!([
                    "reindex",
                    ["seed", 1, 0, 100],
                    ["seed", 2, 1, 200],
                    ["seed", 3, 1, 300]
                ]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    ["read", 1, 0, 4, false],
                    ["read", 2, 1, 5, false]
                ]),
                json!([]),
            ),
            (
                json!(["reindex", ["reset", 0, 0, 99, 9], ["reset", 1, 1, 71, 7]]),
                json!([]),
            ),
            (
                json!(["reindex", ["stats", 0], ["stats", 1]]),
                json!([bad_root, bad_archive]),
            ),
            (
                json!(["reindex", ["recalculate", 1], ["stats", 0], ["stats", 1]]),
                json!([bad_root, archived]),
            ),
            (
                json!(["reindex", ["rebuild"], ["stats", 0], ["stats", 1]]),
                json!([root, archived]),
            ),
        ],
    );
}

#[test]
fn table_windows_resume_at_exclusive_cursors_and_count_skips_after_filtering() {
    let mut setup = vec![json!("reindex")];
    for p in 1..=8 {
        setup.push(json!(["seed", p, 0, p * 100]));
    }
    reindex_case(
        "reindex-ranges",
        vec![
            (Value::Array(setup), json!([])),
            (json!(["reindex", ["pin", 0, [1, 2]]]), json!([])),
            (
                json!([
                    "reindex",
                    ["top", 0, 3],
                    ["indices", 0, 3],
                    ["inventory", 0]
                ]),
                json!([
                    [1, 2, 8],
                    [1, 2, 8],
                    [
                        [1, 2, 3, 4, 5, 6, 7, 8],
                        [1, 2, 8, 7, 6, 5, 4, 3],
                        [3, 4, 5, 6, 7, 8, 2, 1],
                        false
                    ]
                ]),
            ),
            (
                json!([
                    "reindex",
                    ["around", 0, 6, 2, null],
                    ["around", 0, 6, 2, [5, 7]],
                    ["around", 0, 1, 2, null],
                    ["side", 0, 6, 3, null],
                    ["side", 0, 6, 2, [5, 7]],
                    ["side", 0, null, 3, null]
                ]),
                json!([
                    [3, [4, 5, 6, 7], 8],
                    [null, [3, 4, 6, 8], 2],
                    [7, [8, 2, 1], null],
                    [[5, 4, 3], [7, 8, 2]],
                    [[4, 3], [8, 2]],
                    [[1, 2, 8], [3, 4, 5]]
                ]),
            ),
            (json!(["reindex", ["hole", 0, 99, 750]]), json!([])),
            (
                json!([
                    "reindex",
                    ["indices", 0, 5],
                    ["range", 0, 8, 6],
                    ["range", 0, null, 8],
                    ["inventory", 0]
                ]),
                json!([
                    [1, 2, 8, 7, 6],
                    [[8, 800], ["hole", 750], [7, 700], [6, 600]],
                    [[1, 100], [2, 200], [8, 800]],
                    [
                        [1, 2, 3, 4, 5, 6, 7, 8],
                        [1, 2, 8, 99, 7, 6, 5, 4, 3],
                        [3, 4, 5, 6, 7, 99, 8, 2, 1],
                        true
                    ]
                ]),
            ),
        ],
    );
}

#[test]
fn matching_count_uses_explicit_inclusions_outside_scanned_groups_without_double_counting() {
    reindex_case(
        "reindex-matching",
        vec![
            (
                json!([
                    "reindex",
                    ["seed", 1, 0, 100],
                    ["seed", 2, 0, 200],
                    ["seed", 3, 1, 300],
                    ["seed", 4, 1, 400]
                ]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    ["read", 1, 0, 2, false],
                    ["read", 3, 0, 1, false],
                    ["contacts", [2]],
                    ["hole", 0, 99, 110]
                ]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    ["matching", 0, [], []],
                    ["matching", 1, [], []],
                    ["matching", 0, [1, 3, 4, 999], []],
                    ["matching", 1, [], [1, 2]]
                ]),
                json!([2, 3, 4, 1]),
            ),
        ],
    );
}

#[test]
fn chat_entry_equality_detects_state_and_content_changes_and_compares_group_previews() {
    let fields = [
        "messages", "mute", "peer", "state", "count", "failed", "contact", "timer", "story",
        "cache",
    ];
    reindex_case(
        "reindex-equality",
        vec![
            (
                json!([
                    "reindex",
                    ["seed", 1, 0, 100],
                    ["seed", 2, 0, 200],
                    ["seed", 3, 1, 300],
                    ["seed", 4, 2, 400]
                ]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    "compare",
                    ["equal", "less", "different", "hole", "group", "groupRead"]
                ]),
                json!([
                    true,
                    true,
                    false,
                    [true, false, false, true],
                    [true, false, true],
                    false
                ]),
            ),
            (
                json!(["reindex", "compare", fields]),
                json!(vec![false; fields.len()]),
            ),
        ],
    );
}
