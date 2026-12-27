use super::*;

fn step(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

fn one(id: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    step(&mut rows, id, op, reads);
    check(rows);
}

#[test]
fn summary_values_compare_counts_and_validity_ranges_independently() {
    one(
        "TA01",
        json!([
            "tagaudit",
            "summaries",
            [3, 4, 25],
            [[3, 4, 25], [3, 4, 26], [3, 5, 25]]
        ]),
        json!([
            [true, true, "(version: 3, count: 4, range: (maxId: 25))"],
            [false, false, "(version: 3, count: 4, range: (maxId: 26))"],
            [true, false, "(version: 3, count: 5, range: (maxId: 25))"]
        ]),
    );
}

#[test]
fn invalidation_key_order_places_nil_thread_after_the_concrete_thread() {
    one(
        "TA02",
        json!([
            "tagaudit",
            "keys",
            [
                [[null, null], [7, null]],
                [[7, "aa"], [7, "aa"]],
                [[null, "ff"], [null, "0001"]]
            ]
        ]),
        json!([
            [false, true, false],
            [false, false, true],
            [false, true, false]
        ]),
    );
}

#[test]
fn seeded_local_tag_view_ignores_read_replay_and_decodes_nil_thread_invalidations() {
    let initial = json!([[[5, "tagged"]], false, []]);
    let added = json!([[[5, "tagged"]], false, [[null, "aa", 0]]]);
    one(
        "TA03",
        json!(["tagaudit", "local", 5, "aa", "tagged"]),
        json!([[initial], [], [added], added, [[null, "aa", 0]], [initial]]),
    );
}

#[test]
fn a_restored_external_hole_matches_the_retained_endpoint_without_replay() {
    one(
        "TA04",
        json!(["tagaudit", "external", [1, 20], [2, 30], 2, 5]),
        json!([
            [[[["hole", 1, 20]], 2]],
            true,
            [],
            [[["hole", 2, 30]], 5],
            [],
            [[["hole", 1, 20]], 5]
        ]),
    );
}

#[test]
fn retiming_a_stored_row_updates_its_retained_hole_until_resubscription() {
    let mut rows = vec![];
    let id = "TA05";
    step(
        &mut rows,
        id,
        json!([
            "tagextra",
            "view",
            1,
            4,
            null,
            [
                ["hole", 1, null, [90, 5]],
                ["add", 1, 10, 1, true],
                ["hole", 1, [90, 5], [1, 10]],
                ["add", 2, 20, 1, false]
            ],
            [["offset", 0, 30]]
        ]),
        json!([
            [[null, [["hole", 1, 10], ["message", 2, 20]], null]],
            [[null, [["message", 2, 20], ["hole", 1, 30]], null]]
        ]),
    );
    step(
        &mut rows,
        id,
        json!(["tagextra", "view", 1, 4, null, []]),
        json!([[[null, [["message", 2, 20], ["message", 1, 30]], null]]]),
    );
    check(rows);
}

#[test]
fn empty_named_space_fill_leaves_holes_and_only_lean_seeds_the_spaces() {
    let mut rows = vec![];
    let moves = json!([
        ["close", null, 0, null, 1, 2147483646],
        ["anchor", 10],
        ["open", null, 0, null, 11, 11],
        ["fill", 7, 0, "aa", 11, 11, [[11, 7, 2, ["aa"]]]],
        ["fill", 7, 2, "aa", 11, 11, [[11, 7, 2, ["aa"]]]],
        ["fill", 7, 2, null, 11, 11, [[11, 7, 2, ["aa"]]]],
        ["fill", null, 2, null, 11, 11, [[11, 7, 2, ["aa"]]]],
        ["initialized", 7, 0, "aa"],
        ["initialized", 7, 2, "aa"],
        ["initialized", 7, 2, null],
        ["holes", null, 2, null, 1, 30],
        ["anchorRead"],
        ["rows", [11]]
    ]);
    let decisions = json!([
        ["fill", [[11, 7, [2], 1]], null, 0],
        ["fill", [[11, 7, [2], 1]], 11, 0],
        ["fill", [[11, 7, [2], 1]], 11, 0],
        ["fill", [[11, 7, [2], 1]], 11, 0]
    ]);
    for mode in ["swift", "lean", "checked"] {
        let initialized = mode == "lean";
        let views = if mode == "swift" {
            json!([])
        } else {
            decisions.clone()
        };
        step(
            &mut rows,
            "TA06",
            json!(["rulegaps", mode, false, true, moves]),
            json!([
                [
                    [initialized],
                    [initialized],
                    [initialized],
                    [[11, 11]],
                    [10],
                    [[11, 7, 2, ["aa"]]]
                ],
                views,
                []
            ]),
        );
    }
    check(rows);
}

#[test]
fn collection_search_orders_registered_collections_before_indexed_orphans() {
    let mut rows = vec![];
    let id = "TA07";
    let first = json!([0, 1, "first", ["aa"]]);
    let second = json!([0, 2, "second", ["aa"]]);
    let orphan = json!([0, 3, "orphan", ["aa"]]);
    let anonymous = json!([1, 4, "identical", ["d0"]]);
    step(
        &mut rows,
        id,
        json!([
            "lists",
            "tx",
            [
                "collectionsReplace",
                19,
                [
                    [50, "removed", [orphan, anonymous]],
                    [10, "second", [second]],
                    [90, "first", [first]]
                ]
            ],
            [
                "collectionInfosReplace",
                19,
                [[90, "first"], [10, "second"]]
            ],
            ["collectionItemsReplace", 19, 51, [anonymous]],
            ["collectionInfo", 19, 50],
            ["collectionItems", 19, 50]
        ]),
        json!([null, [orphan, anonymous]]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    let mut queries = vec![json!("lists"), json!("tx")];
    let mut reads = vec![];
    for _ in 0..32 {
        queries.push(json!(["collectionSearch", 19, "exact", ["aa"]]));
        reads.push(json!([first, second, orphan]));
    }
    queries.push(json!(["collectionSearch", 19, "exact", ["d0"]]));
    reads.push(json!([anonymous, anonymous]));
    step(&mut rows, id, json!(queries), json!(reads));
    check(rows);
}

#[test]
fn live_global_tag_mask_coalesces_two_insertions_of_the_same_intermediate_row() {
    one(
        "TA08",
        json!([
            "tagextra",
            "view",
            3,
            4,
            null,
            [["hole", 1, null, null], ["hole", 2, null, null]],
            [["add", 1, 10, 3, false]]
        ]),
        json!([[[null, [], null]], [[null, [["message", 1, 10]], null]]]),
    );
}

#[test]
fn inserting_a_hole_between_loaded_global_tag_rows_keeps_both_message_boundaries() {
    one(
        "TA09",
        json!([
            "tagextra",
            "view",
            1,
            8,
            null,
            [
                ["hole", 1, null, [90, 5]],
                ["add", 1, 10, 1, false],
                ["add", 2, 20, 1, false],
                ["add", 3, 30, 1, false]
            ],
            [["hole", 1, [90, 5], [90, 15]]]
        ]),
        json!([
            [[
                null,
                [
                    ["hole", 90, 5],
                    ["message", 1, 10],
                    ["message", 2, 20],
                    ["message", 3, 30]
                ],
                null
            ]],
            [[
                null,
                [
                    ["message", 1, 10],
                    ["hole", 90, 15],
                    ["message", 2, 20],
                    ["message", 3, 30]
                ],
                null
            ]]
        ]),
    );
}

#[test]
fn retiming_a_rewritten_tagged_message_compares_different_rendered_versions() {
    one(
        "TA10",
        json!([
            "tagextra",
            "view",
            1,
            8,
            null,
            [
                ["hole", 1, null, null],
                ["add", 1, 10, 1, true],
                ["add", 2, 20, 1, false],
                ["add", 3, 30, 1, false],
                ["add", 1, 10, 1, true]
            ],
            [["offset", 0, 25]]
        ]),
        json!([
            [[
                null,
                [["message", 1, 10], ["message", 2, 20], ["message", 3, 30]],
                null
            ]],
            [[
                null,
                [["message", 2, 20], ["message", 1, 25], ["message", 3, 30]],
                null
            ]]
        ]),
    );
}

#[test]
fn adding_a_tag_to_an_existing_row_compares_different_intermediate_versions() {
    one(
        "TA11",
        json!([
            "tagextra",
            "view",
            1,
            8,
            null,
            [["hole", 1, null, null], ["add", 1, 25, 0, false]],
            [
                ["add", 2, 20, 1, false],
                ["add", 3, 30, 1, false],
                ["add", 1, 25, 1, false]
            ]
        ]),
        json!([
            [[null, [], null]],
            [[
                null,
                [["message", 2, 20], ["message", 1, 25], ["message", 3, 30]],
                null
            ]]
        ]),
    );
}

#[test]
fn collection_union_deduplicates_tokens_and_orders_partial_metadata() {
    let orphan = json!([0, 1, "unlisted", ["ab"]]);
    let mut groups = vec![];
    let mut infos = vec![];
    let mut expected = vec![];
    for id in 1..=20 {
        let item = json!([0, id, "listed", ["ab", "cd"]]);
        groups.push(json!([id, "listed", [item]]));
        groups.push(json!([100 + id, "unlisted", [orphan]]));
        infos.push(json!([id, "listed"]));
        expected.push(item);
    }
    infos.reverse();
    expected.reverse();
    expected.extend(vec![orphan; infos.len()]);
    let mut rows = vec![];
    step(
        &mut rows,
        "TA12",
        json!([
            "lists",
            "tx",
            ["collectionsReplace", 20, groups],
            ["collectionInfosReplace", 20, infos]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "TA12",
        json!(["lists", "tx", ["collectionSearch", 20, "any", ["ab", "cd"]]]),
        json!([expected]),
    );
    check(rows);
}
