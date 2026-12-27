use super::*;

fn request(rows: &mut Vec<Value>, case: &str, operation: Value, reads: Value) {
    let mut op = vec![json!("peergaps")];
    op.extend(operation.as_array().unwrap().iter().cloned());
    push(rows, case, json!(op), reads, json!([]));
}

#[test]
fn external_peer_updates_reload_transactions_and_fresh_views() {
    let mut rows = vec![];
    let initial = json!([
        [1, 2], {"1": [11, 500], "2": [11, 500]}, {"1": 100, "2": 200}, {"2": [22, null]}, 500
    ]);
    let local = json!([
        [1, 2], {"1": [13, 300], "2": [13, 300]}, {"1": 100, "2": 202}, {"2": [22, null]}, 300
    ]);
    let acknowledged = json!([
        [1, 2], {"1": [13, 300], "2": [13, 300]}, {"1": 100, "2": 202}, {}, 300
    ]);
    let fresh = json!([
        [1, 2], {"1": [14, 250], "2": [14, 250]}, {"1": 104, "2": 202}, {}, 250
    ]);
    request(
        &mut rows,
        "D10-peer-gaps-external-views",
        json!([
            "shared",
            [
                ["peer", 1, "Account", null],
                ["peer", 2, "Associated", 1],
                ["current", 1, 11, 500],
                ["current", 2, 21, null],
                ["pending", 2, 22],
                ["presence", 1, 100],
                ["presence", 2, 200]
            ],
            [2, 1, 2],
            ["reader", [["seq"], ["read", 1], ["read", 2]]],
            [
                "writer",
                [
                    ["current", 1, 12, 400],
                    ["pending", 2, 23],
                    ["presence", 1, 101],
                    ["presence", 2, 201]
                ]
            ],
            ["reader", [["seq"], ["read", 1], ["read", 2]]],
            ["refresh"],
            ["reader", [["presence", 3, 333]]],
            ["reader", [["current", 3, 99, null]]],
            [
                "reader",
                [
                    ["current", 1, 13, 300],
                    ["presence", 2, 202],
                    ["read", 1],
                    ["read", 2]
                ]
            ],
            ["reader", [["pending", 2, null], ["read", 2]]],
            ["writer", [["current", 1, 14, 250], ["presence", 1, 104]]],
            ["reader", [["seq"], ["read", 1], ["read", 2]]],
            ["fresh"]
        ]),
        json!([
            [initial],
            [
                [0, [[11, 500], null, 100], [[22, null], [22, null], 200]],
                []
            ],
            [],
            [
                [1, [[12, 400], null, 101], [[23, null], [23, null], 201]],
                []
            ],
            [false, false, false, false],
            [[], []],
            [[], []],
            [
                [[[13, 300], null, 101], [[23, null], [23, null], 202]],
                [local]
            ],
            [[[[21, null], null, 202]], [acknowledged]],
            [],
            [[2, [[14, 250], null, 104], [[21, null], null, 202]], []],
            fresh
        ]),
    );
    check(rows);
}

#[test]
fn peer_name_shapes_support_order_aliases_phones_and_prefix_tokens() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-gaps-name-shapes",
        json!([
            "names",
            [["title", "", []], ""],
            [["title", "", ["Mirror Alias"]], "mir"],
            [["title", "Brick", []], "steel"],
            [["title", "One", ["Still Alias"]], "on sti"],
            [["title", "One", ["Still Alias"]], "absent sti"],
            [["person", "", "Rivers", [], null], "riv"],
            [["person", "", "", ["mason"], null], "mas"],
            [["person", "", "", [], "552201"], "552"],
            [["person", "", "", [], ""], "none"],
            [["person", "", "", [], null], ""],
            [["person", "Ana", "Zhou", ["azhome"], "555900"], "an zh"],
            [
                ["person", "Ana", "Zhou", ["azhome"], "555900"],
                "unknown azh"
            ]
        ]),
        json!([
            [true, "", "", false, false, false],
            [false, "", "", true, true, true],
            [false, "Brick", "Brick", false, false, false],
            [false, "One", "One", true, true, true],
            [false, "One", "One", false, false, false],
            [false, "Rivers", "Rivers", true, true, true],
            [false, "", "", true, true, true],
            [false, "", "", true, true, true],
            [true, "", "", false, false, false],
            [true, "", "", false, false, false],
            [false, "AnaZhou", "ZhouAna", true, true, true],
            [false, "AnaZhou", "ZhouAna", false, false, false]
        ]),
    );
    check(rows);
}

#[test]
fn same_transaction_replaces_name_tokens_as_index_categories_change() {
    let mut rows = vec![];
    let case = "D10-peer-gaps-reindex-name";
    request(
        &mut rows,
        case,
        json!(["tx", ["peer", 1, "Old Archive", null], ["contacts", 1]]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["categorySearch", "old", 0],
            ["categorySearch", "old", 1],
            ["categorySearch", "old", 2],
            ["search", "old"]
        ]),
        json!([[[], []], [[], []], [[], [1]], [1]]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", 1, "New Harbor", null],
            ["group", 1, 6],
            ["peer", 2, "Old Studio", null],
            ["group", 2, 0]
        ]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["categorySearch", "new", 0],
            ["categorySearch", "harbor", 1],
            ["categorySearch", "harbor", 2],
            ["categorySearch", "harbor", 3],
            ["search", "old"],
            ["search", "archive"]
        ]),
        json!([[[], []], [[1], []], [[], [1]], [[1], []], [2], []]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["peer", 1, "Final Quarry", null], ["contacts"]]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["categorySearch", "final", 1],
            ["categorySearch", "final", 2],
            ["search", "harbor"],
            ["search", "quarry"],
            ["search", "studio"]
        ]),
        json!([[[1], []], [[], []], [], [1], [2]]),
    );
    check(rows);
}
