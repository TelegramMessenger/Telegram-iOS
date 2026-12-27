use super::*;

fn across_modes(case: &str, moves: Value, expected: Value, rules: &[&str]) {
    let mut rows = vec![];
    for mode in ["swift", "lean", "checked"] {
        let decisions = if mode == "swift" { &[][..] } else { rules };
        let checked = if mode == "checked" { rules } else { &[][..] };
        push(
            &mut rows,
            case,
            json!(["index", mode, false, moves]),
            json!([expected, decisions, checked, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn derived_anchor_stops_at_first_gap_and_resumes_after_close() {
    across_modes(
        "index-anchor",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["order", [1, 2, 3], null, 0],
            ["random", [9], null, 0],
            ["holes", null, 0, 1, 40],
            ["rows", 0, [1, 2, 3, 4, 9]],
            ["close", null, 0, 4, 5],
            ["rows", 0, [1, 5, 9]],
            ["fill", [6, 7], null, 0, 6, 8],
            ["close", null, 0, 6, 8],
            ["rows", 0, [1, 6, 7, 8, 9]],
            ["holes", null, 0, 1, 40],
            ["anchor", 4],
            ["rows", 0, [3, 4, 9]],
            ["upper", [14], null, 0],
            ["holes", null, 0, 1, 40],
            ["order", [10, 11], null, 0],
            ["holes", null, 0, 1, 40],
            ["rows", 0, [9, 10, 11, 12, 13, 14]]
        ]),
        json!([
            [[[4, 8]]],
            [3, [1, 2, 3, 9]],
            [5, [1, 9]],
            [9, [1, 6, 7, 9]],
            [[]],
            [9, [3, 9]],
            [[[10, 13]]],
            [[[12, 13]]],
            [11, [9, 10, 11, 14]]
        ]),
        &[
            "closeRange",
            "raiseAnchor",
            "raiseAnchor",
            "inOrder",
            "random",
            "closeRange",
            "raiseAnchor",
            "fill",
            "closeRange",
            "raiseAnchor",
            "writeAnchor",
            "upper",
            "inOrder",
        ],
    );
}

#[test]
fn holes_fan_out_to_seeded_spaces_and_thread_marks_protect_prefix() {
    let tid = 8_500_000_123_i64;
    across_modes(
        "index-spaces",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["close", tid, 0, 1, 2147483646],
            ["close", tid, 2, 1, 2147483646],
            ["mark", tid, 1, 6, 6],
            ["mark", tid, 7, 8, 9],
            ["mark", tid, 1, 3, 3],
            ["all", 2, 10],
            ["holes", null, 0, 1, 20],
            ["holes", null, 2, 1, 20],
            ["holes", tid, 0, 1, 20],
            ["holes", tid, 2, 1, 20],
            ["add", tid, 2, 14, 17],
            ["close", tid, 2, 15, 16],
            ["start", tid, 9],
            ["holes", tid, 0, 1, 20],
            ["holes", tid, 2, 1, 20],
            ["start", null, 10],
            ["holes", null, 0, 1, 20],
            ["holes", tid, 2, 1, 20]
        ]),
        json!([
            [true, 6],
            [false, 6],
            [true, 6],
            [[[2, 10]]],
            [[[2, 10]]],
            [[[7, 10]]],
            [[[2, 10]]],
            [[[9, 10]]],
            [[[9, 10], [14, 14], [17, 17]]],
            [[[10, 10]]],
            [[[10, 10], [14, 14], [17, 17]]]
        ]),
        &[
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "closeRange",
            "raiseMark",
            "raiseMark",
            "raiseMark",
            "addHoleEverywhere",
            "addHole",
            "closeRange",
            "historyStart",
            "historyStart",
            "raiseAnchor",
        ],
    );
}

#[test]
fn retag_sent_in_place_and_clears() {
    across_modes(
        "index-clear",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["order", [1, 2], null, 0],
            ["random", [7], null, 0],
            ["tag", 7, 2],
            ["holes", null, 2, 1, 18],
            ["holes", null, 4, 1, 18],
            ["sent", 10, false],
            ["sent", 12, true],
            ["holes", null, 0, 1, 18],
            ["rows", 0, [1, 2, 7, 10, 12]],
            ["clear", null],
            ["holes", null, 0, 1, 18],
            ["clearTo", 15],
            ["rows", 0, [1, 2, 7, 10, 12]],
            ["holes", null, 0, 1, 18]
        ]),
        json!([
            [[[3, 6]]],
            [[]],
            [[[3, 9]]],
            [2, [1, 2, 7, 10, 12]],
            [[[1, 12]]],
            [15, []],
            [[]]
        ]),
        &[
            "closeRange",
            "raiseAnchor",
            "raiseAnchor",
            "inOrder",
            "random",
            "raiseAnchor",
            "retag",
            "sentInPlace",
            "raiseAnchor",
            "sentInPlace",
            "raiseAnchor",
            "clear",
            "clearTo",
            "raiseAnchor",
        ],
    );
}

#[test]
fn local_namespace_skips_anchored_rules() {
    across_modes(
        "index-local",
        json!([["local", [1, 5, 10], null, 0], ["rows", 1, [1, 2, 5, 10]]]),
        json!([["untracked", [1, 5, 10]]]),
        &[],
    );
}

#[test]
fn checked_mode_catches_extra_hole_without_applying_it() {
    let mut rows = vec![];
    let rules = json!([
        "closeRange",
        "raiseAnchor",
        "raiseAnchor",
        "inOrder",
        "random"
    ]);
    let moves = json!([
        ["close", null, 0, 1, 2147483646],
        ["order", [1, 2, 3], null, 0],
        ["random", [8], null, 0],
        ["holes", null, 0, 1, 50],
        ["rows", 0, [1, 2, 3, 8]]
    ]);
    let diagnostic = "The Lean index's decision and Postbox's Swift rule differ: chat 0:Id(rawValue: 17) namespace 0, rule random; the decision's writes on the index before the rule vs the index after Postbox's Swift rule: space 0/0 [4-7,30] vs [4-7]";
    push(
        &mut rows,
        "index-difference",
        json!(["index", "checked", true, moves]),
        json!([[[[[4, 7]]], [3, [1, 2, 3, 8]]], rules, rules, [diagnostic]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn replacing_a_stored_message_joins_tag_space_once_and_preserves_existing_gap() {
    across_modes(
        "index-retag-replacement",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["order", [1, 2], null, 0],
            ["random", [7], null, 0],
            ["random", [7], null, 2],
            ["holes", null, 2, 1, 18],
            ["holes", null, 4, 1, 18],
            ["random", [7], null, 2],
            ["random", [7], null, 0],
            ["holes", null, 2, 1, 18],
            ["rows", 0, [1, 2, 7]]
        ]),
        json!([[[[3, 6]]], [[]], [[[3, 6]]], [2, [1, 2, 7]]]),
        &[
            "closeRange",
            "raiseAnchor",
            "raiseAnchor",
            "inOrder",
            "random",
            "random",
            "raiseAnchor",
            "retag",
            "random",
            "random",
        ],
    );
}

fn delivery_at_boundary(location: &str, rule: &str) {
    across_modes(
        "index-at-anchor",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["anchor", 13],
            ["add", null, 0, 14, 2147483646],
            [location, [13], null, 0],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [12, 13, 14]]
        ]),
        json!([[[[14, 60]]], [13, [13]]]),
        &["closeRange", "raiseAnchor", "writeAnchor", "addHole", rule],
    );
}

#[test]
fn delivery_at_anchor_preserves_open_upper_range() {
    delivery_at_boundary("order", "inOrder");
}

#[test]
fn delivery_of_dialog_top_at_anchor_preserves_open_upper_range() {
    delivery_at_boundary("upper", "upper");
}

fn delivery_below(location: &str, rule: &str, anchor: i32, ids: &[i32], last_missing: i32) {
    let mut final_ids = ids.to_vec();
    final_ids.push(15);
    let mut after = vec![[10, last_missing]];
    let mut next_anchor = anchor;
    if anchor + 1 == 15 {
        next_anchor = 15;
    } else {
        after.push([anchor + 1, 14]);
    }
    across_modes(
        "index-below-anchor",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["anchor", anchor],
            ["add", null, 0, 10, last_missing],
            [location, ids, null, 0],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [10, 11, 12, 13, 14, 15]],
            ["random", [15], null, 0],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [10, 11, 12, 13, 14, 15]]
        ]),
        json!([
            [[[10, last_missing]]],
            [anchor, ids],
            [after],
            [next_anchor, final_ids]
        ]),
        &[
            "closeRange",
            "raiseAnchor",
            "writeAnchor",
            "addHole",
            rule,
            "random",
        ],
    );
}

#[test]
fn delivery_below_anchor_preserves_next_owed_id_after_newer_store() {
    delivery_below("order", "inOrder", 13, &[10], 11);
}

#[test]
fn delivery_of_dialog_top_below_anchor_preserves_next_owed_id() {
    delivery_below("upper", "upper", 13, &[10], 11);
}

#[test]
fn delivery_batch_below_anchor_preserves_next_owed_id() {
    delivery_below("order", "inOrder", 14, &[10, 11], 12);
}

#[test]
fn delivery_spanning_anchor_clears_only_upper_holes() {
    across_modes(
        "index-spanning-anchor",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["anchor", 13],
            ["add", null, 0, 10, 11],
            ["add", null, 0, 14, 2147483646],
            ["order", [10, 11, 15], null, 0],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [10, 11, 12, 13, 14, 15]]
        ]),
        json!([[[[10, 11]]], [15, [10, 11, 15]]]),
        &[
            "closeRange",
            "raiseAnchor",
            "writeAnchor",
            "addHole",
            "addHole",
            "inOrder",
        ],
    );
}

#[test]
fn delivery_below_anchor_keeps_hole_over_stored_message() {
    across_modes(
        "index-owed-stored",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["anchor", 13],
            ["add", null, 0, 10, 11],
            ["add", null, 0, 14, 14],
            ["random", [14], null, 0],
            ["rows", 0, [10, 11, 14]],
            ["order", [10], null, 0],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [10, 11, 14]]
        ]),
        json!([[13, [14]], [[[10, 11], [14, 14]]], [13, [10, 14]]]),
        &[
            "closeRange",
            "raiseAnchor",
            "writeAnchor",
            "addHole",
            "addHole",
            "random",
            "inOrder",
        ],
    );
}

#[test]
fn delivery_of_older_thread_page_preserves_gap_free_thread() {
    across_modes(
        "index-older-thread",
        json!([
            ["close", null, 0, 1, 2147483646],
            ["close", 5, 0, 1, 2147483646],
            ["anchor", 10],
            ["fill", [30], 5, 0, 30, 30],
            ["close", null, 0, 1, 2147483646],
            ["close", 5, 0, 1, 2147483646],
            ["anchor", 10],
            ["fill", [18, 20, 22], 5, 0, 18, 22],
            ["holes", 5, 0, 1, 60],
            ["rows", 0, [18, 20, 22, 30]]
        ]),
        json!([[[]], [30, [18, 20, 22, 30]]]),
        &[
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "writeAnchor",
            "fill",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "writeAnchor",
            "fill",
        ],
    );
}

const ANCHOR_PARITY_MAX_ID: i32 = i32::MAX - 1;

fn anchor_parity_rulegaps(case: &str, moves: Value, reads: Value, views: Value) {
    let mut rows = vec![];
    for mode in ["swift", "lean", "checked"] {
        let views = if mode == "swift" {
            json!([])
        } else {
            views.clone()
        };
        push(
            &mut rows,
            case,
            json!(["rulegaps", mode, false, false, moves]),
            json!([reads, views, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn anchor_parity_separate_space_queries() {
    across_modes(
        "anchor-separate-space-queries",
        json!([
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 7, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["add", null, 2, 5, 6],
            ["add", 7, 0, 8, 9],
            ["add", null, 0, 20, 30],
            ["holes", null, 0, 1, 25],
            ["holes", null, 2, 1, 10],
            ["holes", null, 4, 1, 30],
            ["holes", 7, 0, 1, 10]
        ]),
        json!([[[[20, 25]]], [[[5, 6]]], [[[20, 30]]], [[[8, 9]]]]),
        &[
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "addHole",
            "addHole",
            "addHole",
        ],
    );
}

#[test]
fn anchor_parity_first_tagged_store() {
    across_modes(
        "anchor-first-tagged-store",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["random", [20], null, 2],
            ["holes", null, 2, 1, 60],
            ["holes", null, 4, 1, 60]
        ]),
        json!([[[[11, 19]]], [[]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "random",
        ],
    );
}

#[test]
fn anchor_parity_first_ordered_delivery_holes_unrelated_stored_thread() {
    anchor_parity_rulegaps(
        "anchor-first-ordered-delivery-holes-unrelated-stored-thread",
        json!([
            ["anchor", null],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["store", "random", [[2, 5, 0, []]]],
            ["anchor", null],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["store", "order", [[9, null, 0, []]]],
            ["holes", null, 0, null, 1, 60],
            ["holes", null, 2, null, 1, 60],
            ["holes", 5, 0, null, 1, 60],
            ["anchorRead"]
        ]),
        json!([[[1, 8]], [[1, 8]], [[1, 8]], [9]]),
        json!([["random", [[2, 5, [], 0]]], ["inOrder", [[9, 0, [], 0]]]]),
    );
}

#[test]
fn anchor_parity_upper_batch_clears_only_above_maximum() {
    across_modes(
        "anchor-upper-batch-clears-only-above-maximum",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["add", null, 0, 15, 30],
            ["add", null, 0, 41, ANCHOR_PARITY_MAX_ID],
            ["upper", [12, 40], null, 0],
            ["holes", null, 0, 1, 60]
        ]),
        json!([[[[11, 39]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "addHole",
            "addHole",
            "upper",
        ],
    );
}

#[test]
fn anchor_parity_main_fill_holes_secondary_thread_below_page() {
    anchor_parity_rulegaps(
        "anchor-main-fill-holes-secondary-thread-below-page",
        json!([
            ["anchor", 10],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["open", null, 0, null, 11, ANCHOR_PARITY_MAX_ID],
            [
                "fill",
                null,
                0,
                null,
                20,
                30,
                [[20, 5, 0, []], [25, 5, 0, []], [30, 5, 0, []]]
            ],
            ["holes", null, 0, null, 1, 60],
            ["holes", 5, 0, null, 1, 60]
        ]),
        json!([[[11, 60]], [[11, 19]]]),
        json!([[
            "fill",
            [[20, 5, [], 0], [25, 5, [], 0], [30, 5, [], 0]],
            null,
            0
        ]]),
    );
}

#[test]
fn anchor_parity_thread_fill_holes_main_history_per_message() {
    across_modes(
        "anchor-thread-fill-holes-main-history-per-message",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["add", 5, 0, 11, ANCHOR_PARITY_MAX_ID],
            ["fill", [20, 25], 5, 0, 20, 30],
            ["holes", null, 0, 1, 60],
            ["holes", 5, 0, 1, 60]
        ]),
        json!([[[[11, 24]]], [[[11, 60]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "addHole",
            "fill",
        ],
    );
}

#[test]
fn anchor_parity_main_fill_holes_below_its_page() {
    across_modes(
        "anchor-main-fill-holes-below-its-page",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["fill", [20, 25, 30], null, 0, 20, 30],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [20, 25, 30]]
        ]),
        json!([[[[11, 19]]], [10, [20, 25, 30]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "fill",
        ],
    );
}

#[test]
fn anchor_parity_tag_fill_holes_tag_by_page_and_main_by_message() {
    anchor_parity_rulegaps(
        "anchor-tag-fill-holes-tag-by-page-and-main-by-message",
        json!([
            ["anchor", 10],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            [
                "fill",
                null,
                2,
                null,
                20,
                30,
                [[20, null, 2, []], [25, null, 2, []]]
            ],
            ["holes", null, 2, null, 1, 60],
            ["holes", null, 0, null, 1, 60]
        ]),
        json!([[[11, 19]], [[11, 24]]]),
        json!([["fill", [[20, 0, [2], 0], [25, 0, [2], 0]], null, 0]]),
    );
}

#[test]
fn anchor_parity_older_tag_page_adds_no_tag_holes() {
    anchor_parity_rulegaps(
        "anchor-older-tag-page-adds-no-tag-holes",
        json!([
            ["anchor", 10],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["store", "random", [[12, null, 2, []], [40, null, 2, []]]],
            ["close", null, 2, null, 1, ANCHOR_PARITY_MAX_ID],
            ["anchorRead"],
            ["fill", null, 2, null, 30, 30, [[30, null, 2, []]]],
            ["holes", null, 2, null, 1, 60]
        ]),
        json!([[10], []]),
        json!([
            ["random", [[12, 0, [2], 0], [40, 0, [2], 0]]],
            ["fill", [[30, 0, [2], 0]], 40, 0]
        ]),
    );
}

#[test]
fn anchor_parity_anchor_write_derives_immediately_and_preserves_none() {
    anchor_parity_rulegaps(
        "anchor-anchor-write-derives-immediately-and-preserves-none",
        json!([
            ["anchor", 10],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["store", "order", [[11, null, 0, []], [12, null, 0, []]]],
            ["anchorRead"],
            ["anchor", 5],
            ["anchorRead"],
            ["open", null, 0, null, 8, 8],
            ["anchor", 5],
            ["anchorRead"],
            ["anchor", null],
            ["anchorRead"]
        ]),
        json!([[12], [12], [7], [null]]),
        json!([["inOrder", [[11, 0, [], 0], [12, 0, [], 0]]]]),
    );
}

#[test]
fn anchor_parity_thread_clear_preserves_chat_and_tag_holes() {
    across_modes(
        "anchor-thread-clear-preserves-chat-and-tag-holes",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["order", [11], 5, 0],
            ["add", null, 0, 20, 30],
            ["holes", null, 0, 1, 60],
            ["clear", 5],
            ["holes", null, 0, 1, 60],
            ["holes", null, 2, 1, 60],
            ["clear", null],
            ["holes", null, 0, 1, 60]
        ]),
        json!([
            [[[20, 30]]],
            [[[11, 11], [20, 30]]],
            [[[20, 30]]],
            [[[1, 11], [20, 30]]]
        ]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "inOrder",
            "addHole",
            "clear",
            "clear",
        ],
    );
}

#[test]
fn anchor_parity_broad_hole_reaches_stored_thread() {
    across_modes(
        "anchor-broad-hole-reaches-stored-thread",
        json!([
            ["anchor", 1],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["random", [3], 5, 0],
            ["anchor", 3],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["all", 4, 9],
            ["holes", null, 0, 1, 60],
            ["holes", null, 4, 1, 60],
            ["holes", 5, 0, 1, 60]
        ]),
        json!([[[[4, 9]]], [[[4, 9]]], [[[4, 9]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "random",
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "addHoleEverywhere",
        ],
    );
}

#[test]
fn anchor_parity_order_clears_only_delivered_thread() {
    across_modes(
        "anchor-order-clears-only-delivered-thread",
        json!([
            ["anchor", 3],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["add", 5, 0, 4, 60],
            ["close", 6, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["add", 6, 0, 4, 60],
            ["order", [4, 5], 5, 0],
            ["holes", 5, 0, 1, 60],
            ["holes", 6, 0, 1, 60]
        ]),
        json!([[[[6, 60]]], [[[4, 60]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "addHole",
            "closeRange",
            "addHole",
            "inOrder",
        ],
    );
}

#[test]
fn anchor_parity_mixed_thread_batch_clears_through_highest_id() {
    anchor_parity_rulegaps(
        "anchor-mixed-thread-batch-clears-through-highest-id",
        json!([
            ["anchor", 3],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["open", 5, 0, null, 4, 60],
            [
                "store",
                "order",
                [[4, 5, 0, []], [5, null, 0, []], [6, 5, 0, []]]
            ],
            ["holes", 5, 0, null, 1, 60],
            ["anchorRead"]
        ]),
        json!([[[7, 60]], [6]]),
        json!([["inOrder", [[4, 5, [], 0], [5, 0, [], 0], [6, 5, [], 0]]]]),
    );
}

#[test]
fn anchor_parity_first_ordered_batch_preserves_internal_holes() {
    anchor_parity_rulegaps(
        "anchor-first-ordered-batch-preserves-internal-holes",
        json!([
            ["anchor", null],
            ["close", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            ["open", null, 0, null, 1, ANCHOR_PARITY_MAX_ID],
            [
                "store",
                "order",
                [[14, null, 0, []], [15, null, 0, []], [16, null, 0, []]]
            ],
            ["holes", null, 0, null, 1, 60],
            ["anchorRead"]
        ]),
        json!([[[1, 15]], [16]]),
        json!([["inOrder", [[14, 0, [], 0], [15, 0, [], 0], [16, 0, [], 0]]]]),
    );
}

#[test]
fn anchor_parity_broad_hole_reaches_initialized_empty_thread() {
    across_modes(
        "anchor-broad-hole-reaches-initialized-empty-thread",
        json!([
            ["anchor", 3],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 6, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["holes", 6, 0, 1, 60],
            ["all", 4, 9],
            ["holes", 6, 0, 1, 60]
        ]),
        json!([[[]], [[[4, 9]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "closeRange",
            "addHoleEverywhere",
        ],
    );
}

#[test]
fn anchor_parity_broad_hole_clips_only_marked_thread() {
    across_modes(
        "anchor-broad-hole-clips-only-marked-thread",
        json!([
            ["anchor", 1],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["random", [3], 5, 0],
            ["random", [4], 6, 0],
            ["anchor", 4],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 6, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["mark", 5, 1, 30, 30],
            ["all", 2, 49],
            ["holes", 5, 0, 1, 60],
            ["holes", 6, 0, 1, 60],
            ["holes", null, 0, 1, 60]
        ]),
        json!([[true, 30], [[[31, 49]]], [[[2, 49]]], [[[2, 49]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "random",
            "random",
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "closeRange",
            "raiseMark",
            "addHoleEverywhere",
        ],
    );
}

#[test]
fn anchor_parity_raise_mark_after_missing_prefix_becomes_a_hole() {
    across_modes(
        "anchor-raise-mark-after-missing-prefix-becomes-a-hole",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["mark", 5, 18, 22, 22],
            ["add", 5, 0, 11, 17],
            ["mark", 5, 18, 22, 22],
            ["mark", 5, 23, 30, 30],
            ["mark", 5, 1, 25, 25]
        ]),
        json!([[false, null], [true, 22], [true, 30], [true, 30]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "raiseMark",
            "addHole",
            "raiseMark",
            "raiseMark",
            "raiseMark",
        ],
    );
}

#[test]
fn anchor_parity_duplicate_does_not_restore_closed_holes() {
    across_modes(
        "anchor-duplicate-does-not-restore-closed-holes",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["close", 5, 0, 1, ANCHOR_PARITY_MAX_ID],
            ["random", [25], null, 0],
            ["close", null, 0, 13, 24],
            ["random", [25], null, 0],
            ["holes", null, 0, 1, 60]
        ]),
        json!([[[[11, 12]]]]),
        &[
            "writeAnchor",
            "closeRange",
            "raiseAnchor",
            "closeRange",
            "random",
            "closeRange",
            "raiseAnchor",
            "random",
        ],
    );
}

fn seed_trace(moves: Value, reads: Value, callbacks: Value, views: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        "index-seed",
        json!(["anchor-seed", 7, moves]),
        json!([reads, callbacks, views]),
        json!([]),
    );
    check(rows);
}

#[test]
fn seed_is_consulted_only_once_on_first_read() {
    seed_trace(
        json!([[0, 1, "rows", 0, []], [0, 1, "rows", 0, []]]),
        json!([[7, []], [7, []]]),
        json!([[1, 0, null]]),
        json!([]),
    );
}

#[test]
fn seed_is_skipped_for_untracked_peer() {
    seed_trace(
        json!([[5, 1, "rows", 0, []]]),
        json!([["untracked", []]]),
        json!([]),
        json!([]),
    );
}

#[test]
fn seed_is_skipped_for_explicit_id_and_none() {
    seed_trace(
        json!([
            [0, 1, "anchor", 12],
            [0, 1, "rows", 0, []],
            [0, 1, "none"],
            [0, 1, "rows", 0, []]
        ]),
        json!([[12, []], [null, []]]),
        json!([]),
        json!([]),
    );
}

#[test]
fn seed_observes_empty_history_before_first_batch() {
    seed_trace(
        json!([[0, 1, "random", [3], null, 0], [0, 1, "rows", 0, [3]]]),
        json!([[7, [3]]]),
        json!([[1, 0, null]]),
        json!([]),
    );
}

#[test]
fn seed_is_not_reconsulted_when_reopening_both_anchor_kinds() {
    let mut rows = vec![];
    push(
        &mut rows,
        "index-seed-reopen",
        json!(["anchor-seed", 7, [[0, 1, "anchor", 12], [0, 2, "none"]]]),
        json!([[], [], []]),
        json!([]),
    );
    push(
        &mut rows,
        "index-seed-reopen",
        json!(["restart"]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        "index-seed-reopen",
        json!([
            "anchor-seed",
            99,
            [[0, 1, "rows", 0, []], [0, 2, "rows", 0, []]]
        ]),
        json!([[[12, []], [null, []]], [], []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn seed_untracked_upper_batch_then_random_preserves_lower_holes_only() {
    seed_trace(
        json!([
            [1, 1, "close", null, 0, 1, 2147483646],
            [1, 1, "add", null, 0, 5, 30],
            [1, 1, "upper", [10, 40], null, 0],
            [1, 1, "random", [50], null, 0],
            [1, 1, "holes", null, 0, 1, 60],
            [1, 1, "rows", 0, [10, 40, 50]]
        ]),
        json!([[[[5, 9]]], ["untracked", [10, 40, 50]]]),
        json!([]),
        json!([]),
    );
}

#[test]
fn seed_in_place_rename_leaves_anchor_until_next_store() {
    let mut rows = vec![];
    push(
        &mut rows,
        "index-rename",
        json!([
            "anchor-seed",
            null,
            [
                [0, 1, "close", null, 0, 1, 2147483646],
                [0, 1, "anchor", 5],
                [0, 1, "order", [1, 2, 3, 4, 5], null, 0],
                [0, 1, "rename", 1, 8],
                [0, 1, "rows", 0, [8]],
                [0, 1, "rows", 1, [1]],
                [0, 1, "random", [9], null, 0],
                [0, 1, "holes", null, 0, 1, 60],
                [0, 1, "rows", 0, [8, 9]]
            ]
        ]),
        json!([[[5, [8]], ["untracked", []], [[]], [9, [8, 9]]], [], []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn seed_open_view_receives_skipped_id_immediately_without_loading() {
    let mut rows = vec![];
    push(
        &mut rows,
        "index-watch",
        json!([
            "anchor-seed",
            null,
            [
                [0, 1, "close", null, 0, 1, 2147483646],
                [0, 1, "anchor", 5],
                [0, 1, "order", [1, 2, 3, 4, 5], null, 0],
                [0, 1, "watch"],
                [0, 1, "wait"],
                [0, 1, "order", [9], null, 0],
                [0, 1, "wait"],
                [0, 1, "holes", null, 0, 1, 60],
                [0, 1, "rows", 0, [9]]
            ]
        ]),
        json!([
            [[[]], [9, [9]]],
            [],
            [[[1, 2, 3, 4, 5], false], [[1, 2, 3, 4, 5, 9], false]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn scoped_clear_scheduled_only_preserves_cloud_anchor_and_holes() {
    seed_trace(
        json!([
            [0, 17, "anchor", 10],
            [0, 17, "close", null, 0, 1, 2147483646],
            [0, 17, "random", [15], null, 0],
            [0, 17, "local", [1], null, 0, 3],
            [0, 17, "rows", 3, [1]],
            [0, 17, "holes", null, 0, 1, 2147483646],
            [0, 17, "rows", 0, [15]],
            [0, 17, "clear", null, 3],
            [0, 17, "rows", 3, [1]],
            [0, 17, "holes", null, 0, 1, 2147483646],
            [0, 17, "rows", 0, [15]]
        ]),
        json!([
            ["untracked", [1]],
            [[[11, 14]]],
            [10, [15]],
            ["untracked", []],
            [[[11, 14]]],
            [10, [15]]
        ]),
        json!([]),
        json!([]),
    );
}

#[test]
fn scoped_clear_migrated_group_reopens_only_old_history() {
    seed_trace(
        json!([
            [0, 17, "anchor", 10],
            [0, 17, "close", null, 0, 1, 2147483646],
            [0, 17, "random", [15], null, 0],
            [1, 7, "random", [5, 9], null, 0],
            [1, 7, "close", null, 0, 1, 2147483646],
            [1, 7, "holes", null, 0, 1, 2147483646],
            [1, 7, "rows", 0, [5, 9]],
            [0, 17, "holes", null, 0, 1, 2147483646],
            [1, 7, "clear", null, null],
            [1, 7, "holes", null, 0, 1, 2147483646],
            [1, 7, "rows", 0, [5, 9]],
            [0, 17, "holes", null, 0, 1, 2147483646],
            [0, 17, "rows", 0, [15]]
        ]),
        json!([
            [[]],
            ["untracked", [5, 9]],
            [[[11, 14]]],
            [[[1, 9]]],
            ["untracked", []],
            [[[11, 14]]],
            [10, [15]]
        ]),
        json!([]),
        json!([]),
    );
}

fn check_index_holes(case: &str, moves: Value, holes: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        case,
        json!(["index", "swift", false, moves]),
        json!([holes, [], [], []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn unpin_preserves_closed_tag_range_and_open_chat_gap() {
    check_index_holes(
        "index-unpin",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, 2147483646],
            ["random", [20], null, 2],
            ["holes", null, 2, 1, 60],
            ["close", null, 2, 11, 19],
            ["tag", 20, 0],
            ["holes", null, 2, 1, 60],
            ["holes", null, 0, 1, 60]
        ]),
        json!([[[[11, 19]]], [[]], [[[11, 19]]]]),
    );
}

#[test]
fn pin_below_anchor_leaves_tag_and_chat_complete() {
    check_index_holes(
        "index-pin-below",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, 2147483646],
            ["random", [8], null, 0],
            ["tag", 8, 2],
            ["holes", null, 2, 1, 60],
            ["holes", null, 0, 1, 60],
            ["rows", 0, [8]]
        ]),
        json!([[[]], [[]], [10, [8]]]),
    );
}

#[test]
fn topic_creation_trims_only_the_thread_prefix() {
    check_index_holes(
        "index-topic-created",
        json!([
            ["anchor", 10],
            ["close", null, 0, 1, 2147483646],
            ["add", 5, 0, 1, 2147483646],
            ["add", null, 0, 30, 40],
            ["holes", 5, 0, 1, 60],
            ["start", 5, 20],
            ["holes", 5, 0, 1, 60],
            ["holes", null, 0, 1, 60]
        ]),
        json!([[[[1, 60]]], [[[20, 60]]], [[[30, 40]]]]),
    );
}

#[test]
fn history_start_at_one_preserves_chat_and_thread_gaps() {
    check_index_holes(
        "index-first-id",
        json!([
            ["none"],
            ["close", null, 0, 1, 2147483646],
            ["add", null, 0, 1, 40],
            ["add", 5, 0, 1, 2147483646],
            ["start", null, 1],
            ["start", 5, 1],
            ["holes", null, 0, 1, 60],
            ["holes", 5, 0, 1, 60]
        ]),
        json!([[[[1, 40]]], [[[1, 60]]]]),
    );
}
