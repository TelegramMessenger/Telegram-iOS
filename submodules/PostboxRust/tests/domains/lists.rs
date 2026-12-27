use super::*;

fn trace(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

fn tx(rows: &mut Vec<Value>, id: &str, actions: Value, reads: Value) {
    let mut op = vec![json!("lists"), json!("tx")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    trace(rows, id, Value::Array(op), reads);
}

fn drain(rows: &mut Vec<Value>, id: &str, snapshots: Value) {
    trace(rows, id, json!(["lists", "drain"]), snapshots);
}

#[test]
fn ordered_lists_promote_evict_replace_and_publish() {
    let mut rows = vec![];
    let id = "L01";
    let a = json!(["01", "aa"]);
    let b = json!(["0100", "bb"]);
    let c = json!(["03", "cc"]);
    let moved = json!(["0100", "bbbb"]);
    let d = json!(["ff00", "dd"]);
    let replaced = json!(["01", "00ff"]);
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", [["ordered", 1]]]),
        json!([[[]]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["orderedReplace", 2, [["01", "42"]]],
            ["orderedReplace", 1, [a, b, c]],
            ["orderedIds", 1],
            ["orderedItems", 1],
            ["orderedGet", 1, "0100"]
        ]),
        json!([["01", "0100", "03"], [a, b, c], b]),
    );
    drain(&mut rows, id, json!([[[a, b, c]]]));
    tx(
        &mut rows,
        id,
        json!([["orderedFront", 1, moved, 3], ["orderedItems", 1]]),
        json!([[moved, a, c]]),
    );
    drain(&mut rows, id, json!([[[moved, a, c]]]));
    tx(
        &mut rows,
        id,
        json!([
            ["orderedFront", 1, d, 3],
            ["orderedGet", 1, "03"],
            ["orderedItems", 1],
            ["orderedGet", 2, "01"]
        ]),
        json!([null, [d, moved, a], ["01", "42"]]),
    );
    drain(&mut rows, id, json!([[[d, moved, a]]]));
    tx(
        &mut rows,
        id,
        json!([
            ["orderedRemove", 1, "03"],
            ["orderedUpdate", 1, "03", "1234"],
            ["orderedUpdate", 2, "01", "43"],
            ["orderedGet", 1, "03"]
        ]),
        json!([null]),
    );
    drain(&mut rows, id, json!([]));
    let d2 = json!(["ff00", "eeee"]);
    tx(
        &mut rows,
        id,
        json!([
            ["orderedFront", 1, d2, 2],
            ["orderedUpdate", 1, "01", "00ff"],
            ["orderedRemove", 1, "0100"],
            ["orderedIds", 1],
            ["orderedGet", 1, "0100"],
            ["orderedItems", 1]
        ]),
        json!([["ff00", "01"], null, [d2, replaced]]),
    );
    drain(&mut rows, id, json!([[[d2, replaced]]]));
    trace(&mut rows, id, json!(["restart"]), json!([]));
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", [["ordered", 1], ["ordered", 2]]]),
        json!([[[d2, replaced], [["01", "43"]]]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["orderedGet", 1, "ff00"],
            ["orderedReplace", 1, []],
            ["orderedGet", 1, "01"],
            ["orderedIds", 1],
            ["orderedIds", 2]
        ]),
        json!([d2, null, [], ["01"]]),
    );
    drain(&mut rows, id, json!([[[], [["01", "43"]]]]));
    trace(&mut rows, id, json!(["lists", "stop"]), json!([]));
    tx(
        &mut rows,
        id,
        json!([["orderedFront", 1, a, null], ["orderedItems", 1]]),
        json!([[a]]),
    );
    drain(&mut rows, id, json!([]));
    check(rows);
}

#[test]
fn ordered_lists_match_model_across_transactions_and_reopen() {
    let mut rows = vec![];
    let id = "L02";
    let mut model: [Vec<(String, String)>; 2] = [vec![], vec![]];
    let mut seed = 0x98_42_c0_u64;
    let mut next = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        seed >> 32
    };
    for round in 0..3 {
        if round != 0 {
            trace(&mut rows, id, json!(["restart"]), json!([]));
        }
        trace(
            &mut rows,
            id,
            json!(["lists", "watch", [["ordered", 1], ["ordered", 2]]]),
            json!([model]),
        );
        for _ in 0..60 {
            let mut actions = vec![];
            let mut reads = vec![];
            let mut published = false;
            for _ in 0..(1 + next() % 4) {
                let c = (next() % 2) as usize;
                let cid = c + 1;
                let key = format!("{:02x}", next() % 10);
                let value = format!("{:04x}", next() % 1000);
                let collection = &mut model[c];
                let index = collection.iter().position(|row| row.0 == key);
                match next() % 7 {
                    0 => {
                        actions.push(json!(["orderedReplace", cid, [[key, value]]]));
                        *collection = vec![(key, value)];
                        published = true;
                    }
                    1 => {
                        actions.push(json!(["orderedRemove", cid, key]));
                        if let Some(i) = index {
                            collection.remove(i);
                            published = true;
                        }
                    }
                    2 => {
                        actions.push(json!(["orderedUpdate", cid, key, value]));
                        if let Some(i) = index {
                            collection[i].1 = value;
                            published = true;
                        }
                    }
                    3 => {
                        actions.push(json!(["orderedGet", cid, key]));
                        reads.push(json!(index.map(|i| &collection[i])));
                    }
                    4 => {
                        actions.push(json!(["orderedIds", cid]));
                        reads.push(json!(collection
                            .iter()
                            .map(|row| &row.0)
                            .collect::<Vec<_>>()));
                    }
                    action => {
                        let cap = (action == 6).then_some(3);
                        actions.push(json!(["orderedFront", cid, [key, value], cap]));
                        if let Some(i) = index {
                            collection.remove(i);
                        } else if cap.is_some_and(|n| collection.len() >= n) {
                            collection.pop();
                        }
                        collection.insert(0, (key, value));
                        published = true;
                    }
                }
            }
            for (c, collection) in model.iter().enumerate() {
                actions.push(json!(["orderedItems", c + 1]));
                reads.push(json!(collection));
            }
            tx(&mut rows, id, json!(actions), json!(reads));
            drain(
                &mut rows,
                id,
                if published { json!([model]) } else { json!([]) },
            );
        }
    }
    check(rows);
}

#[test]
fn unordered_lists_compare_metadata_and_report_hash_differences() {
    let mut rows = vec![];
    let id = "L03";
    let a = json!(["00", -1, "a"]);
    let b = json!(["0001", i64::MIN, "b"]);
    let c = json!(["02", 7, "c"]);
    let d = json!(["ff", i64::MAX, "d"]);
    let b2 = json!(["0001", 55, "b′"]);
    tx(
        &mut rows,
        id,
        json!([
            ["unorderedDiff", "10", [["ff", 1], ["00", -1]]],
            ["unorderedApply", "10", "unknown", "ignored", [a], []],
            ["unorderedScan", "10"],
            ["unorderedApply", "10", null, "r1", [c, b, a], []],
            ["unorderedApply", "11", null, "", [["00", 9, "other"]], []],
            ["unorderedScan", "10"]
        ]),
        json!([
            [null, ["00", "ff"], [], []],
            false,
            [],
            true,
            true,
            [a, b, c]
        ]),
    );
    tx(
        &mut rows,
        id,
        json!([
            [
                "unorderedDiff",
                "10",
                [["0001", 55], ["ff", i64::MAX], ["02", 7]]
            ],
            ["unorderedApply", "10", null, "ignored", [d], ["02"]],
            ["unorderedApply", "10", "wrong", "ignored", [d], ["02"]],
            ["unorderedScan", "10"],
            ["unorderedApply", "10", "r1", "r2", [d, b2], ["00"]],
            ["unorderedScan", "11"],
            ["unorderedScan", "10"]
        ]),
        json!([
            ["r1", ["ff"], [a], [b]],
            false,
            false,
            [a, b, c],
            true,
            [["00", 9, "other"]],
            [b2, c, d]
        ]),
    );
    trace(&mut rows, id, json!(["restart"]), json!([]));
    tx(
        &mut rows,
        id,
        json!([
            [
                "unorderedDiff",
                "10",
                [["0001", 55], ["02", 7], ["ff", i64::MAX]]
            ],
            ["unorderedDiff", "11", []],
            [
                "unorderedApply",
                "10",
                "r2",
                "r3",
                [],
                ["0001", "02", "ff", "fe"]
            ],
            ["unorderedScan", "10"],
            ["unorderedDiff", "10", []]
        ]),
        json!([
            ["r2", [], [], []],
            ["", [], [["00", 9, "other"]], []],
            true,
            [],
            ["r3", [], [], []]
        ]),
    );
    check(rows);
}

#[test]
fn cache_values_are_namespaced_and_cached_views_replay_key_writes() {
    let mut rows = vec![];
    let id = "L04";
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", [["cache", 1, "00"], ["cache", 2, "00"]]]),
        json!([[null, null]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["cacheGet", 1, "00"],
            ["cachePut", 1, "00", "ab00"],
            ["cachePut", 1, "0000", ""],
            ["cachePut", 2, "00", "77"],
            ["cacheGet", 1, "00"],
            ["cacheGet", 1, "0000"],
            ["cacheGet", 2, "00"]
        ]),
        json!([null, "ab00", "", "77"]),
    );
    drain(&mut rows, id, json!([["ab00", "77"]]));
    tx(
        &mut rows,
        id,
        json!([
            ["cachePut", 1, "ff", "11"],
            ["cachePut", 1, "0000", "22"],
            ["cacheGet", 1, "0000"]
        ]),
        json!(["22"]),
    );
    drain(&mut rows, id, json!([]));
    tx(
        &mut rows,
        id,
        json!([
            ["cachePut", 1, "00", "12"],
            ["cacheRemove", 1, "00"],
            ["cacheGet", 1, "00"],
            ["cacheGet", 2, "00"]
        ]),
        json!([null, "77"]),
    );
    drain(&mut rows, id, json!([[null, "77"]]));
    trace(&mut rows, id, json!(["restart"]), json!([]));
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", [["cache", 1, "0000"], ["cache", 2, "00"]]]),
        json!([["22", "77"]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["cacheGet", 1, "ff"],
            ["cacheClear", 1],
            ["cacheGet", 1, "0000"],
            ["cacheGet", 1, "ff"],
            ["cacheGet", 2, "00"]
        ]),
        json!(["11", null, null, "77"]),
    );
    drain(&mut rows, id, json!([]));
    trace(&mut rows, id, json!(["restart"]), json!([]));
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", [["cache", 1, "0000"], ["cache", 2, "00"]]]),
        json!([[null, "77"]]),
    );
    check(rows);
}

#[test]
fn item_collections_search_by_namespace_and_replay_info_and_item_changes() {
    let mut rows = vec![];
    let id = "L05";
    let a0 = json!([0, 101, "a0", ["11"]]);
    let a1 = json!([1, 102, "a1", ["11", "22", "11"]]);
    let b0 = json!([0, 103, "b0", ["11", "33"]]);
    let other = json!([0, 101, "other", ["11"]]);
    let selectors = json!([["infos", [7, 8]], ["ids", [7, 8]], ["info", 7, 11]]);
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", selectors]),
        json!([[[[], []], [[], []], null]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["collectionInfo", 7, 11],
            ["collection", 7, 11],
            ["collectionItems", 7, 11],
            [
                "collectionsReplace",
                7,
                [[11, "A", [a1, a0]], [10, "B", [b0]], [12, "empty", []]]
            ],
            ["collectionsReplace", 8, [[11, "other", [other]]]],
            ["collectionInfos", 7],
            ["collectionItems", 7, 11],
            ["collection", 7, 11],
            ["collectionInfo", 7, 12],
            ["collection", 7, 12],
            ["collections", 7]
        ]),
        json!([
            null,
            null,
            [],
            [[11, "A"], [10, "B"], [12, "empty"]],
            [a0, a1],
            ["A", [a0, a1]],
            "empty",
            ["empty", []],
            [[11, "A", [a0, a1]], [10, "B", [b0]], [12, "empty", []]]
        ]),
    );
    drain(
        &mut rows,
        id,
        json!([[
            [
                [[11, "A", 2, a0], [10, "B", 1, b0], [12, "empty", 0, null]],
                [[11, "other", 1, other]]
            ],
            [[10, 11, 12], [11]],
            "A"
        ]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["collectionSearch", 7, "exact", ["11"]],
            ["collectionSearch", 7, "matching", ["11", "22"]],
            ["collectionSearch", 7, "matching", ["11", "44", "22"]],
            ["collectionSearch", 7, "any", ["22", "33", "22"]],
            ["collectionSearch", 7, "any", []],
            ["collectionSearch", 8, "exact", ["11"]]
        ]),
        json!([[a0, a1, b0], [a1], [], [a1, b0], [], [other]]),
    );
    drain(&mut rows, id, json!([]));
    let a2 = json!([0, 201, "a2", []]);
    tx(
        &mut rows,
        id,
        json!([
            ["collectionItemsReplace", 7, 11, [a2, a1]],
            ["collectionItems", 7, 11],
            ["collectionItems", 8, 11]
        ]),
        json!([[a2, a1], [other]]),
    );
    drain(
        &mut rows,
        id,
        json!([[
            [
                [[11, "A", 2, a2], [10, "B", 1, b0], [12, "empty", 0, null]],
                [[11, "other", 1, other]]
            ],
            [[10, 11, 12], [11]],
            "A"
        ]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            [
                "collectionInfosReplace",
                7,
                [[12, "empty"], [10, "B"], [11, "A′"]]
            ],
            ["collectionSearch", 7, "exact", ["11"]],
            ["collectionInfo", 7, 11]
        ]),
        json!([[b0, a1], "A′"]),
    );
    let reordered = json!([[
        [
            [[12, "empty", 0, null], [10, "B", 1, b0], [11, "A′", 2, a2]],
            [[11, "other", 1, other]]
        ],
        [[10, 11, 12], [11]],
        "A′"
    ]]);
    drain(&mut rows, id, reordered.clone());
    trace(&mut rows, id, json!(["restart"]), json!([]));
    trace(
        &mut rows,
        id,
        json!(["lists", "watch", selectors]),
        reordered,
    );
    tx(
        &mut rows,
        id,
        json!([
            ["collectionSearch", 7, "exact", ["11"]],
            ["collectionSearch", 7, "matching", ["11", "33"]],
            ["collectionRemove", 7, 10],
            ["collectionRemove", 7, 99],
            ["collection", 7, 10],
            ["collectionItems", 7, 10],
            ["collectionRemove", 7, 11]
        ]),
        json!([[b0, a1], [b0], null, []]),
    );
    drain(
        &mut rows,
        id,
        json!([[
            [[[12, "empty", 0, null]], [[11, "other", 1, other]]],
            [[12], [11]],
            null
        ]]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["collectionSearch", 7, "exact", ["11"]],
            ["collectionSearch", 7, "any", ["22", "33"]],
            ["collectionSearch", 8, "exact", ["11"]],
            ["collections", 7]
        ]),
        json!([[], [], [other], [[12, "empty", []]]]),
    );
    check(rows);
}

#[test]
fn collection_windows_publish_ordered_items_and_pagination_bounds() {
    let mut rows = vec![];
    let id = "L06";
    let a0 = json!([0, 1, "a0", []]);
    let a1 = json!([1, 2, "a1", []]);
    let b0 = json!([0, 3, "b0", []]);
    let b1 = json!([1, 4, "b1", []]);
    let b2 = json!([2, 5, "b2", []]);
    let c0 = json!([0, 6, "c0", []]);
    let order = json!([["aa", "90"]]);
    tx(
        &mut rows,
        id,
        json!([
            [
                "collectionsReplace",
                7,
                [
                    [11, "A", [a0, a1]],
                    [10, "B", [b0, b1, b2]],
                    [12, "C", [c0]]
                ]
            ],
            ["orderedReplace", 3, order]
        ]),
        json!([]),
    );
    let info = json!([[7, 11, "A", a0], [7, 10, "B", b0], [7, 12, "C", c0]]);
    let a0_entry = json!([0, 7, 11, a0]);
    let a1_entry = json!([0, 7, 11, a1]);
    let b0_entry = json!([1, 7, 10, b0]);
    let b1_entry = json!([1, 7, 10, b1]);
    let b2_entry = json!([1, 7, 10, b2]);
    let c0_entry = json!([2, 7, 12, c0]);
    trace(
        &mut rows,
        id,
        json!(["lists", "watchWindow", [3], [7, 8], null, 2]),
        json!([[[order], info, [a0_entry, a1_entry], null, b0_entry]]),
    );
    trace(
        &mut rows,
        id,
        json!(["lists", "window", [], [7], [7, 10, 1, 4], 3]),
        json!([[[], info, [b0_entry, b1_entry, b2_entry], a1_entry, c0_entry]]),
    );
    trace(
        &mut rows,
        id,
        json!(["lists", "window", [], [7], [7, 777, 1, 4], 2]),
        json!([[[], info, [a0_entry, a1_entry], null, b0_entry]]),
    );
    let order2 = json!([["bb", "91"], ["aa", "90"]]);
    tx(
        &mut rows,
        id,
        json!([["orderedFront", 3, ["bb", "91"], 3]]),
        json!([]),
    );
    drain(
        &mut rows,
        id,
        json!([[[order2], info, [a0_entry, a1_entry], null, b0_entry]]),
    );
    let a2 = json!([0, 7, "a2", []]);
    tx(
        &mut rows,
        id,
        json!([["collectionItemsReplace", 7, 11, [a2]]]),
        json!([]),
    );
    let info2 = json!([[7, 11, "A", a2], [7, 10, "B", b0], [7, 12, "C", c0]]);
    let a2_entry = json!([0, 7, 11, a2]);
    let top = json!([[[order2], info2, [a2_entry, b0_entry], null, b1_entry]]);
    drain(&mut rows, id, top.clone());
    trace(&mut rows, id, json!(["restart"]), json!([]));
    trace(
        &mut rows,
        id,
        json!(["lists", "window", [3], [7], null, 2]),
        top,
    );
    trace(
        &mut rows,
        id,
        json!(["lists", "window", [], [7, 8], null, 10]),
        json!([[
            [],
            info2,
            [a2_entry, b0_entry, b1_entry, b2_entry, c0_entry],
            null,
            null
        ]]),
    );
    check(rows);
}
