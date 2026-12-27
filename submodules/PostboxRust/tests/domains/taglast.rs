use super::*;

type Reference = [i64; 4];

fn reverse_wire(references: &[Reference]) -> String {
    let mut data = vec![];
    for [namespace, collection, index, id] in references {
        data.extend((*namespace as i32).to_le_bytes());
        data.extend(collection.to_le_bytes());
        data.extend((*index as i32).to_le_bytes());
        data.extend(id.to_le_bytes());
    }
    data.iter().map(|b| format!("{b:02x}")).collect()
}

#[test]
fn reverse_reference_cache_and_namespace_prefix_survive_reopen() {
    let mut rows = vec![];
    let a = [1, 4, 1, 100];
    let b = [1, 4, 3, 300];
    let c = [1, 4, 5, 500];
    let d = [2, 8, 1, 190];
    let e = [3, 8, 1, 290];
    let actions = json!([
        ["add", 7, ["61"], c],
        ["add", 7, ["61"], a],
        ["add", 7, ["61"], a],
        ["add", 7, ["6162", "62"], b],
        ["add", 7, ["62"], c],
        ["add", 8, ["61"], d],
        ["add", null, ["61"], e],
        ["exact", 7, "61"],
        ["match", 7, ["61"], false],
        ["flush"],
        ["raw", "0000000761"],
        ["exact", 7, "61"],
        ["match", 7, ["61"], false],
        ["match", 7, ["61", "62"], false],
        ["match", 7, ["61", "62"], true],
        ["exact", 8, "61"],
        ["exact", null, "61"],
        ["remove", 7, ["63"], a],
        ["remove", 7, ["61"], b],
        ["exact", 7, "61"],
        ["add", 7, ["62"], a],
        ["exact", 7, "62"],
        ["match", 7, ["62"], false],
        ["remove", 7, ["61"], c],
        ["remove", 7, ["61"], a],
        ["remove", 7, ["61"], a],
        ["exact", 7, "61"],
        ["raw", "0000000761"],
        ["reopen"],
        ["raw", "0000000761"],
        ["exact", 7, "61"],
        ["match", 7, ["61"], false],
        ["exact", 7, "62"],
        ["raw", "0000000762"],
        ["match", 7, ["63", "62"], false],
        ["match", 7, ["63", "62"], true],
        ["match", 7, ["62", "63"], true],
        ["match", 7, [], true]
    ]);
    push(
        &mut rows,
        "TL01",
        json!(["taglast", "reverse", actions]),
        json!([
            [],
            [],
            reverse_wire(&[a, c]),
            [a, c],
            [a, b, c],
            [b, c],
            [a, b, c],
            [d],
            [e],
            [a, c],
            [a, b, c],
            [a, b, c],
            [],
            reverse_wire(&[a, c]),
            null,
            [],
            [b],
            [a, b, c],
            reverse_wire(&[a, b, c]),
            [],
            [],
            [a, b, c],
            []
        ]),
        json!([]),
    );
    check(rows);
}

fn summary(namespace: i32, thread: Option<i64>, mask: u32, tag: Option<&str>, count: i32) -> Value {
    json!(["set", 713, namespace, thread, mask, tag, count, 22])
}

#[test]
fn custom_tag_summaries_replay_only_matching_peers_namespaces_and_threads() {
    let mut rows = vec![];
    let actions = json!([
        [
            summary(0, None, 0, Some("aa"), 3),
            summary(0, Some(7), 0, Some("bb"), 2),
            ["custom", 713, 0, null, 0],
            ["custom", 713, 0, 7, 0],
            ["summary", 713, 0, null, 0, "aa"]
        ],
        [
            summary(1, None, 0, Some("aa"), 9),
            ["set", 714, 0, null, 0, "aa", 9, 22],
            summary(0, Some(8), 0, Some("aa"), 9),
            summary(0, None, 0, None, 9)
        ],
        [
            summary(0, None, 0, Some("aa"), 3),
            ["summary", 713, 0, null, 0, "aa"]
        ],
        [
            summary(0, None, 0, Some("aa"), 0),
            summary(0, None, 0, Some("cc"), 4),
            ["custom", 713, 0, null, 0],
            ["summary", 713, 0, null, 0, "aa"]
        ],
        [
            summary(0, None, 8, Some("ee"), 5),
            ["custom", 713, 0, null, 8]
        ],
        [
            summary(0, Some(7), 0, Some("bb"), 0),
            ["custom", 713, 0, 7, 0]
        ]
    ]);
    push(
        &mut rows,
        "TL02",
        json!(["taglast", "summaries", actions]),
        json!([
            [[{}, {}, null]],
            [[["aa"],["bb"],[0,3,22]], [[{"aa":3},{"bb":2},3]]],
            [[], []],
            [[[1,3,22]], [[{"aa":3},{"bb":2},3]]],
            [[["aa","aa","bb","cc"],[2,0,22]], [[{"cc":4},{"bb":2},0]]],
            [[["ee"]], [[{"cc":4},{"bb":2},0]]],
            [[["bb"]], [[{"cc":4},{},0]]]
        ]),
        json!([]),
    );
    check(rows);
}
