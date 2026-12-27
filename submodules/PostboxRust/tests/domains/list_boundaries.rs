use super::*;

fn transition(
    id: &str,
    selectors: Value,
    setup: (Value, Value),
    change: (Value, Value),
    snapshots: Value,
    reopened: Value,
) {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, id, op, reads, json!([]));
    let watch = json!(["lists", "watch", selectors]);
    step(setup.0, json!([]));
    step(watch.clone(), json!([setup.1]));
    step(change.0, change.1);
    step(json!(["lists", "drain"]), snapshots);
    step(json!(["restart"]), json!([]));
    step(watch, json!([reopened]));
    check(rows);
}

fn ordered(id: &str, initial: Value, actions: Value, expected: Value, missing: &[&str]) {
    let mut op = vec![json!("lists"), json!("tx")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    op.push(json!(["orderedItems", 1]));
    op.push(json!(["orderedIds", 1]));
    let entries = expected.as_array().unwrap();
    let ids: Vec<_> = entries.iter().map(|item| &item[0]).collect();
    let mut reads = vec![expected.clone(), json!(ids)];
    for item in entries {
        op.push(json!(["orderedGet", 1, item[0]]));
        reads.push(item.clone());
    }
    for key in missing {
        op.push(json!(["orderedGet", 1, key]));
        reads.push(Value::Null);
    }
    transition(
        id,
        json!([["ordered", 1]]),
        (
            json!(["lists", "tx", ["orderedReplace", 1, initial]]),
            json!([initial]),
        ),
        (Value::Array(op), Value::Array(reads)),
        json!([[expected]]),
        json!([expected]),
    );
}

#[test]
fn single_slot_eviction_allows_reinsertion_with_new_contents() {
    ordered(
        "LBND01",
        json!([["01", "aa"]]),
        json!([
            ["orderedFront", 1, ["02", "bb"], 1],
            ["orderedFront", 1, ["01", "cc"], 1]
        ]),
        json!([["01", "cc"]]),
        &["02"],
    );
}

#[test]
fn lowering_limit_on_head_refresh_keeps_existing_tail() {
    ordered(
        "LBND02",
        json!([["01", "aa"], ["02", "bb"]]),
        json!([["orderedFront", 1, ["01", "00ff"], 1]]),
        json!([["01", "00ff"], ["02", "bb"]]),
        &[],
    );
}

#[test]
fn tail_promotion_over_limit_retains_every_existing_id() {
    ordered(
        "LBND03",
        json!([["01", "aa"], ["02", "bb"], ["03", "cc"]]),
        json!([["orderedFront", 1, ["03", "ff"], 1]]),
        json!([["03", "ff"], ["01", "aa"], ["02", "bb"]]),
        &[],
    );
}

#[test]
fn insertion_above_reduced_limit_evicts_only_one_tail() {
    ordered(
        "LBND04",
        json!([["01", "aa"], ["02", "bb"], ["03", "cc"]]),
        json!([
            ["orderedFront", 1, ["04", "dd"], 1],
            ["orderedUpdate", 1, "03", "ff"]
        ]),
        json!([["04", "dd"], ["01", "aa"], ["02", "bb"]]),
        &["03"],
    );
}

#[test]
fn removing_nested_prefix_ids_preserves_their_longer_sibling() {
    ordered(
        "LBND05",
        json!([
            ["ff", "aa"],
            ["ff00", "bb"],
            ["ff0000", "cc"],
            ["ffff", "dd"]
        ]),
        json!([
            ["orderedRemove", 1, "ff00"],
            ["orderedRemove", 1, "ff"],
            ["orderedUpdate", 1, "ff0000", "00"]
        ]),
        json!([["ff0000", "00"], ["ffff", "dd"]]),
        &["ff", "ff00"],
    );
}

#[test]
fn replacing_after_promotion_discards_previous_positions_and_payloads() {
    ordered(
        "LBND06",
        json!([["01", "aa"], ["02", "bb"]]),
        json!([
            ["orderedFront", 1, ["02", "cc"], null],
            ["orderedReplace", 1, [["03", "dd"], ["02", "ee"]]],
            ["orderedRemove", 1, "02"]
        ]),
        json!([["03", "dd"]]),
        &["01", "02"],
    );
}

#[test]
fn removing_only_entry_then_updating_it_does_not_recreate_it() {
    ordered(
        "LBND07",
        json!([["00", "ff"]]),
        json!([
            ["orderedRemove", 1, "00"],
            ["orderedUpdate", 1, "00", "00"],
            ["orderedRemove", 1, "00"]
        ]),
        json!([]),
        &["00"],
    );
}

#[test]
fn empty_ordered_payload_survives_promotion_and_reopen() {
    ordered(
        "LBND08",
        json!([["01", "aa"], ["02", "bb"]]),
        json!([
            ["orderedFront", 1, ["02", ""], 2],
            ["orderedUpdate", 1, "01", ""]
        ]),
        json!([["02", ""], ["01", ""]]),
        &[],
    );
}

#[test]
fn restoring_original_order_in_one_transaction_still_publishes_once() {
    ordered(
        "LBND09",
        json!([["01", "aa"], ["02", "bb"]]),
        json!([
            ["orderedFront", 1, ["02", "bb"], 2],
            ["orderedFront", 1, ["01", "aa"], 2]
        ]),
        json!([["01", "aa"], ["02", "bb"]]),
        &[],
    );
}

#[test]
fn adjacent_ordered_collections_keep_independent_indices_for_shared_ids() {
    let initial = json!([["00", "aa"], ["ff", "bb"]]);
    let result = json!([[["ff", "bb"]], [["00", "aa"]]]);
    transition(
        "LBND10",
        json!([["ordered", 255], ["ordered", 256]]),
        (
            json!([
                "lists",
                "tx",
                ["orderedReplace", 255, initial],
                ["orderedReplace", 256, initial]
            ]),
            json!([initial, initial]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["orderedRemove", 255, "00"],
                ["orderedRemove", 256, "ff"],
                ["orderedGet", 255, "00"],
                ["orderedGet", 256, "ff"]
            ]),
            json!([null, null]),
        ),
        json!([result]),
        result,
    );
}

#[test]
fn clearing_cache_then_rewriting_one_key_refreshes_only_that_selector() {
    transition(
        "LBND11",
        json!([["cache", 1, "01"], ["cache", 1, "02"]]),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 1, "01", "aa"],
                ["cachePut", 1, "02", "bb"]
            ]),
            json!(["aa", "bb"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cacheClear", 1],
                ["cachePut", 1, "02", "cc"],
                ["cacheGet", 1, "01"],
                ["cacheGet", 1, "02"]
            ]),
            json!([null, "cc"]),
        ),
        json!([["aa", "cc"]]),
        json!([null, "cc"]),
    );
}

#[test]
fn clearing_after_put_replays_the_final_absence_for_the_touched_key() {
    transition(
        "LBND12",
        json!([["cache", 1, "ff"]]),
        (
            json!(["lists", "tx", ["cachePut", 1, "ff", "aa"]]),
            json!(["aa"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 1, "ff", "bb"],
                ["cacheGet", 1, "ff"],
                ["cacheClear", 1],
                ["cacheGet", 1, "ff"]
            ]),
            json!(["bb", null]),
        ),
        json!([[null]]),
        json!([null]),
    );
}

#[test]
fn removing_missing_cache_key_still_invalidates_its_view() {
    transition(
        "LBND13",
        json!([["cache", 1, "00"]]),
        (
            json!(["lists", "tx", ["cachePut", 1, "0000", "ab"]]),
            json!([null]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cacheRemove", 1, "00"],
                ["cacheGet", 1, "0000"]
            ]),
            json!(["ab"]),
        ),
        json!([[null]]),
        json!([null]),
    );
}

#[test]
fn identical_cache_overwrites_publish_once_per_transaction() {
    transition(
        "LBND14",
        json!([["cache", 1, "01"]]),
        (
            json!(["lists", "tx", ["cachePut", 1, "01", "abcd"]]),
            json!(["abcd"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 1, "01", "abcd"],
                ["cachePut", 1, "01", "abcd"]
            ]),
            json!([]),
        ),
        json!([["abcd"]]),
        json!(["abcd"]),
    );
}

#[test]
fn cache_remove_then_empty_put_distinguishes_absence_from_empty_bytes() {
    transition(
        "LBND15",
        json!([["cache", -128, "ff00"]]),
        (
            json!(["lists", "tx", ["cachePut", -128, "ff00", "00"]]),
            json!(["00"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cacheRemove", -128, "ff00"],
                ["cacheGet", -128, "ff00"],
                ["cachePut", -128, "ff00", ""],
                ["cacheGet", -128, "ff00"]
            ]),
            json!([null, ""]),
        ),
        json!([[""]]),
        json!([""]),
    );
}

#[test]
fn clearing_highest_positive_cache_collection_leaves_signed_neighbor_intact() {
    transition(
        "LBND16",
        json!([["cache", 127, "ffff"], ["cache", -128, "ffff"]]),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 127, "ffff", "aa"],
                ["cachePut", -128, "ffff", "bb"]
            ]),
            json!(["aa", "bb"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cacheClear", 127],
                ["cacheClear", 127],
                ["cacheGet", 127, "ffff"],
                ["cacheGet", -128, "ffff"]
            ]),
            json!([null, "bb"]),
        ),
        json!([]),
        json!([null, "bb"]),
    );
}

#[test]
fn removing_cache_prefix_does_not_invalidate_longer_key_views() {
    transition(
        "LBND17",
        json!([["cache", 0, "ff00"], ["cache", 0, "ffff"]]),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 0, "ff", "aa"],
                ["cachePut", 0, "ff00", "bb"],
                ["cachePut", 0, "ffff", "cc"]
            ]),
            json!(["bb", "cc"]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["cacheRemove", 0, "ff"],
                ["cacheGet", 0, "ff"]
            ]),
            json!([null]),
        ),
        json!([]),
        json!(["bb", "cc"]),
    );
}

#[test]
fn ordered_eviction_and_cache_overwrite_publish_one_combined_snapshot() {
    let result = json!(["cc", [["02", "bb"]]]);
    transition(
        "LBND18",
        json!([["cache", 1, "01"], ["ordered", 1]]),
        (
            json!([
                "lists",
                "tx",
                ["cachePut", 1, "01", "aa"],
                ["orderedReplace", 1, [["01", "ff"]]]
            ]),
            json!(["aa", [["01", "ff"]]]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["orderedFront", 1, ["02", "bb"], 1],
                ["cachePut", 1, "01", "cc"],
                ["orderedGet", 1, "01"],
                ["cacheGet", 1, "01"]
            ]),
            json!([null, "cc"]),
        ),
        json!([result]),
        result,
    );
}
