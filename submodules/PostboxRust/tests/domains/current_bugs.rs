use super::*;

#[test]
fn album_halves_rejoin_in_history_after_separator_deletion_and_reopen() {
    let case = "CURBUG-ALBUM";
    let mut rows = Vec::new();
    let joined = json!([
        [1, [1, 2, 4, 5]],
        [2, [1, 2, 4, 5]],
        [4, [1, 2, 4, 5]],
        [5, [1, 2, 4, 5]]
    ]);
    let split = json!([[1, [1, 2]], [2, [1, 2]], [3, []], [4, [4, 5]], [5, [4, 5]]]);
    push(
        &mut rows,
        case,
        json!([
            "holdback", "groups", {"at": 3},
            [["put", [1, 2, 4, 5], {"group": 77}]],
            [["put", [3], {}]],
            [["delete", [3]]]
        ]),
        json!([
            [["Initial", joined]],
            [["Generic", split]],
            [["Generic", joined]]
        ]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["holdback", "groups", {"at": 3}, []]),
        json!([[["Initial", joined]]]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!(["messages", 909, 0, ["group", 1], ["group", 5]]),
        json!([[1, 2, 4, 5], [1, 2, 4, 5]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn invalidation_namespace_order_breaks_peer_ties() {
    let root = json!([17, 0, null, 2, null]);
    let other_namespace = json!([17, 1, null, 2, null]);
    let other_peer = json!([18, 0, null, 2, null]);
    let mut rows = Vec::new();
    push(
        &mut rows,
        "CURBUG-NAMESPACE",
        json!([
            "taggaps",
            ["compare-invalidations", root, root],
            ["compare-invalidations", root, other_namespace],
            ["compare-invalidations", other_namespace, other_peer]
        ]),
        json!([[false, false], [true, false], [true, false]]),
        json!([]),
    );
    check(rows);
}
