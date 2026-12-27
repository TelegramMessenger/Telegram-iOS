use super::*;

const TOP: i32 = i32::MAX - 1;

fn check_modes(id: &str, custom: bool, moves: Value, reads: Value, views: Value) {
    let mut rows = vec![];
    for mode in ["swift", "lean", "checked"] {
        let views = if mode == "swift" {
            json!([])
        } else {
            views.clone()
        };
        push(
            &mut rows,
            id,
            json!(["rulegaps", mode, false, custom, moves]),
            json!([reads, views, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn index_rules_apply_broad_holes_to_initialized_custom_spaces_and_close_in_order() {
    check_modes(
        "RG01",
        true,
        json!([
            ["close", null, 0, null, 1, TOP],
            ["anchor", 10],
            ["close", 7, 0, null, 1, TOP],
            ["close", null, 0, "aa", 1, TOP],
            ["close", null, 2, "aa", 1, TOP],
            ["close", 7, 0, "aa", 1, TOP],
            ["close", 7, 2, "aa", 1, TOP],
            ["open", 99, 0, "bb", 2, 2],
            ["all", 11, 14],
            ["holes", null, 0, null, 1, 30],
            ["holes", null, 0, "aa", 1, 30],
            ["holes", null, 2, "aa", 1, 30],
            ["holes", 7, 0, "aa", 1, 30],
            ["holes", 7, 2, "aa", 1, 30],
            ["holes", 99, 0, "bb", 1, 30],
            ["store", "order", [[14, 7, 2, ["aa"]]]],
            ["anchorRead"],
            ["holes", null, 0, null, 1, 30],
            ["holes", null, 0, "aa", 1, 30],
            ["holes", null, 2, "aa", 1, 30],
            ["holes", 7, 0, "aa", 1, 30],
            ["holes", 7, 2, "aa", 1, 30],
            ["open", null, 0, "aa", 21, 22],
            ["open", 7, 2, "aa", 16, 19],
            ["close", 7, 2, "aa", 17, 18],
            ["holes", null, 0, "aa", 1, 30],
            ["holes", 7, 2, "aa", 1, 30],
            ["initialized", 7, 4, "aa"],
            ["rows", [14]]
        ]),
        json!([
            [[11, 14]],
            [[11, 14]],
            [[11, 14]],
            [[11, 14]],
            [[11, 14]],
            [[2, 2]],
            [14],
            [],
            [],
            [],
            [],
            [],
            [[21, 22]],
            [[16, 16], [19, 19]],
            [false],
            [[14, 7, 2, ["aa"]]]
        ]),
        json!([["inOrder", [[14, 7, [2], 1]]]]),
    );
}

#[test]
fn index_rule_unions_same_thread_duplicate_spaces_and_keeps_last_row() {
    check_modes(
        "RG02",
        true,
        json!([
            ["close", null, 0, null, 1, TOP],
            ["close", 7, 0, null, 1, TOP],
            ["close", 7, 2, null, 1, TOP],
            ["close", 7, 4, null, 1, TOP],
            ["close", null, 0, "aa", 1, TOP],
            ["close", null, 0, "bb", 1, TOP],
            ["anchor", 3],
            ["store", "random", [[9, 7, 2, ["aa"]], [9, 7, 4, ["bb"]]]],
            ["anchorRead"],
            ["holes", null, 0, null, 1, 30],
            ["holes", 7, 2, null, 1, 30],
            ["holes", 7, 4, null, 1, 30],
            ["holes", null, 0, "aa", 1, 30],
            ["holes", null, 0, "bb", 1, 30],
            ["initialized", 7, 2, "bb"],
            ["rows", [9]]
        ]),
        json!([
            [3],
            [[4, 8]],
            [[4, 8]],
            [[4, 8]],
            [[4, 8]],
            [[4, 8]],
            [false],
            [[9, 7, 4, ["bb"]]]
        ]),
        json!([["random", [[9, 7, [2, 4], 2], [9, 7, [4], 1]]]]),
    );
}

#[test]
fn checked_store_skips_duplicate_copies_with_different_threads() {
    let mut rows = vec![];
    let moves = json!([
        ["close", null, 0, null, 1, TOP],
        ["close", 7, 0, null, 1, TOP],
        ["close", 8, 0, null, 1, TOP],
        ["anchor", 3],
        ["store", "random", [[9, 7, 0, []], [9, 8, 0, []]]],
        ["holes", 7, 0, null, 1, 30],
        ["holes", 8, 0, null, 1, 30],
        ["rows", [9]]
    ]);
    for mode in ["swift", "lean", "checked"] {
        let old_thread = if mode == "lean" {
            json!([])
        } else {
            json!([[4, 8]])
        };
        let views = if mode == "lean" {
            json!([["random", [[9, 8, [], 0], [9, 8, [], 0]]]])
        } else {
            json!([])
        };
        push(
            &mut rows,
            "RG03",
            json!(["rulegaps", mode, false, false, moves]),
            json!([[old_thread, [[4, 8]], [[9, 8, 0, []]]], views, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn thread_clear_uses_stored_rows_drops_one_mark_and_keeps_the_chat_anchor() {
    check_modes(
        "RG04",
        false,
        json!([
            ["close", null, 0, null, 1, TOP],
            ["anchor", 10],
            ["mark", 7, 11, 20, 20],
            ["mark", 8, 11, 19, 19],
            ["store", "random", [[11, 7, 0, []]]],
            ["markRead", 7],
            ["anchorRead"],
            ["clear", 7],
            ["markRead", 7],
            ["markRead", 8],
            ["anchorRead"],
            ["holes", null, 0, null, 1, 30],
            ["rows", [11]],
            ["clearTo", 0],
            ["markRead", 8],
            ["anchorRead"],
            ["close", 8, 0, null, 1, TOP],
            ["open", 8, 0, null, 25, 26],
            ["holes", 8, 0, null, 24, 27]
        ]),
        json!([
            [true, 20],
            [true, 19],
            [20, false],
            [11],
            [null, true],
            [19, false],
            [11],
            [[11, 11]],
            [],
            [null, false],
            [11],
            [[25, 26]]
        ]),
        json!([["random", [[11, 7, [], 0]]]]),
    );
}

#[test]
fn checked_anchor_and_mark_diagnostics_never_write_the_faulted_values() {
    let mut rows = vec![];
    push(
        &mut rows,
        "RG05",
        json!([
            "rulegaps",
            "checked",
            true,
            false,
            [
                ["close", null, 0, null, 1, TOP],
                ["anchor", 10],
                ["mark", 7, 11, 20, 20],
                ["anchorRead"],
                ["markRead", 7]
            ]
        ]),
        json!([
            [[true, 20], [10], [20, false]],
            [],
            ["anchor 99 vs 10", "marks [7: 77] vs [7: 20]"]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn no_custom_hole_seed_skips_whole_chat_custom_threads_and_empty_fanout() {
    check_modes(
        "RG06",
        false,
        json!([
            ["close", null, 0, null, 1, TOP],
            ["open", null, 0, "aa", 2, 2],
            ["close", 7, 0, "aa", 1, TOP],
            ["close", 7, 2, "aa", 1, TOP],
            ["all", 3, 4],
            ["holes", null, 0, "aa", 1, 30],
            ["holes", 7, 0, "aa", 1, 30],
            ["holes", 7, 2, "aa", 1, 30],
            ["store", "order", [[1, 7, 2, ["aa"]]]],
            ["anchorRead"],
            ["holes", null, 0, null, 1, 30],
            ["holes", 7, 0, "aa", 1, 30],
            ["holes", 7, 2, "aa", 1, 30],
            ["initialized", 7, 0, null],
            ["rows", [1]]
        ]),
        json!([
            [[2, 2]],
            [[3, 4]],
            [[3, 4]],
            [1],
            [],
            [[3, 4]],
            [[3, 4]],
            [false],
            [[1, 7, 2, ["aa"]]]
        ]),
        json!([["inOrder", [[1, 7, [2], 0]]]]),
    );
}

#[test]
fn custom_fills_use_the_newest_stored_id_in_each_space() {
    check_modes(
        "RG07",
        true,
        json!([
            ["close", null, 0, null, 1, TOP],
            ["anchor", 10],
            [
                "store",
                "random",
                [[15, null, 2, ["aa", "bb"]], [20, null, 2, ["aa", "bb"]]]
            ],
            ["close", null, 0, "aa", 1, TOP],
            ["close", null, 2, "bb", 1, TOP],
            ["fill", null, 0, "aa", 40, 50, [[45, null, 0, ["aa"]]]],
            ["fill", null, 2, "bb", 40, 50, [[46, null, 2, ["bb"]]]],
            ["holes", null, 0, "aa", 1, 60],
            ["holes", null, 2, "bb", 1, 60],
            ["anchorRead"],
            ["rows", [15, 20, 45, 46]]
        ]),
        json!([
            [[21, 39]],
            [[21, 39]],
            [10],
            [
                [15, null, 2, ["aa", "bb"]],
                [20, null, 2, ["aa", "bb"]],
                [45, null, 0, ["aa"]],
                [46, null, 2, ["bb"]]
            ]
        ]),
        json!([
            ["random", [[15, 0, [2], 2], [20, 0, [2], 2]]],
            ["fill", [[45, 0, [], 1]], 20, 0],
            ["fill", [[46, 0, [2], 1]], 20, 0]
        ]),
    );
}

#[test]
fn held_rows_retag_at_the_anchor_change_threads_and_coexist_with_new_rows() {
    let mut rows = vec![];
    let final_rows = json!([[11, 7, 2, ["aa"]], [12, 8, 2, ["aa"]], [13, 8, 0, []]]);
    push(
        &mut rows,
        "RG20",
        json!([
            "rulegaps",
            "swift",
            false,
            false,
            [
                ["close", null, 0, null, 1, TOP],
                ["anchor", 10],
                ["store", "random", [[11, 7, 0, []], [12, 7, 0, []]]],
                ["anchorRead"],
                ["store", "random", final_rows],
                ["rows", [11, 12, 13]],
                ["holes", null, 2, null, 1, 15],
                ["anchorRead"]
            ]
        ]),
        json!([[[10], final_rows, [], [10]], [], []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn stored_anchor_policy_normalizes_once_and_preserves_later_values() {
    let mut rows = vec![];
    push(
        &mut rows,
        "RG21",
        json!([
            "rulegaps",
            "swift",
            false,
            true,
            [
                ["anchor", 10],
                ["anchorRead"],
                ["anchorRead"],
                ["anchor", 15],
                ["anchorRead"]
            ],
            true
        ]),
        json!([[[12], [12], [15]], [], []]),
        json!([]),
    );
    check(rows);
}

#[test]
fn retag_without_custom_hole_seed_only_opens_regular_space() {
    let mut rows = vec![];
    push(
        &mut rows,
        "RG22",
        json!([
            "rulegaps",
            "swift",
            false,
            false,
            [
                ["close", null, 0, null, 1, TOP],
                ["close", null, 2, null, 1, TOP],
                ["anchor", 10],
                ["store", "random", [[15, 7, 0, []]]],
                ["store", "random", [[15, 7, 2, ["aa"]]]],
                ["rows", [15]],
                ["holes", null, 2, null, 1, 18],
                ["initialized", 7, 0, "aa"],
                ["anchorRead"]
            ]
        ]),
        json!([[[[15, 7, 2, ["aa"]]], [[11, 14]], [false], [10]], [], []]),
        json!([]),
    );
    check(rows);
}
