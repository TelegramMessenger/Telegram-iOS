use super::*;

fn probe(case: &str, mode: &str, messages: Value, actions: Value, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        case,
        json!(["historygaps", mode, messages, actions]),
        expected,
        json!([]),
    );
    check(rows)
}

fn stored(count: i32) -> Value {
    json!((1..=count).map(|n| [n]).collect::<Vec<_>>())
}

#[test]
fn nearest_hole_chooses_shorter_side_and_forward_on_a_tie() {
    let max = i32::MAX - 1;
    probe(
        "HG01",
        "views",
        stored(9),
        json!([
            {"at":5,"holes":[4,9]},
            {"at":5,"holes":[4,8],"tag":1},
            {"at":5,"holes":[2,8]},
            {"at":5,"holes":[6]},
            {"at":"lo","holes":[1]},
            {"holes":[9]},
            {"at":"unread","read":0},
            {"input":"list","list":[2,5,8],"tag":1}
        ]),
        json!([
            [[5, 6, 7, 8], true, true, false, null, [[4, 1], 100]],
            [[5, 6, 7], true, true, false, null, [[8, max], 100]],
            [[3, 4, 5, 6, 7], true, true, false, null, [[8, max], 100]],
            [[], true, true, true, null, [[6, max], 100]],
            [[], false, true, true, null, [[1, max], 100]],
            [[], true, false, true, null, [[9, 1], 100]],
            [[1, 2, 3, 4, 5, 6, 7, 8, 9], false, false, false, 0, null],
            [[2, 5, 8], false, false, false, null, null]
        ]),
    );
}

#[test]
fn empty_external_view_tracks_direction_and_anchor_without_entries() {
    let max = i32::MAX - 1;
    probe(
        "HG02",
        "views",
        json!([]),
        json!([
            {"at":"lo","holes":[2]},
            {"at":4,"holes":[2]},
            {"message":3,"holes":[3],"refresh":true,"describe":true},
            {"at":4,"holes":[4],"describe":true}
        ]),
        json!([
            [[], false, false, true, null, [[1, max], 100]],
            [[], true, true, true, null, [[max, 1], 100]],
            [
                [],
                true,
                true,
                true,
                null,
                [
                    "peer(peerId: 3:Id(rawValue: 516), namespace: 0, threadId: Optional(8))",
                    "aroundId(3:Id(rawValue: 516):0_3)"
                ]
            ],
            [
                [],
                true,
                true,
                true,
                null,
                [
                    "peer(peerId: 3:Id(rawValue: 516), namespace: 0, threadId: Optional(8))",
                    "aroundId(3:Id(rawValue: 516):0_4)"
                ]
            ]
        ]),
    );
}

#[test]
fn external_thread_and_persisted_thread_choose_different_hole_sources() {
    let max = i32::MAX - 1;
    probe(
        "HG03",
        "views",
        stored(5),
        json!([
            {"input":"thread","message":2,"refresh":true},
            {"input":"thread","at":"lo"},
            {"input":"chat","at":3},
            {"holes":[2],"describe":true},
            {"at":"lo","holes":[4],"tag":1},
            {"at":3,"read":1,"count":2}
        ]),
        json!([
            [[], true, true, true, null, [[2], 100]],
            [[], false, true, true, null, [[1, max], 100]],
            [[], true, true, true, null, [[3], 100]],
            [
                [3, 4, 5],
                true,
                false,
                false,
                null,
                [
                    "peer(peerId: 3:Id(rawValue: 516), namespace: 0, threadId: Optional(8))",
                    "range(3:Id(rawValue: 516):0_2, 3:Id(rawValue: 516):0_1)"
                ]
            ],
            [[1, 2, 3], false, true, false, null, [[4, max], 100]],
            [[2, 3, 4, 5], false, false, false, 1, null]
        ]),
    );
}

#[test]
fn directional_repair_restores_id_order_when_timestamps_disagree() {
    probe(
        "HG04",
        "views",
        json!([[1, 30], [2, 10], [3, 20], [4, 60], [5, 40], [6, 50]]),
        json!([{"at":"lo"},{}]),
        json!([
            [[1, 2, 3, 4, 5, 6], false, false, false, null, null],
            [[1, 2, 3, 4, 5, 6], false, false, false, null, null]
        ]),
    );
}

#[test]
fn tagged_album_expansion_truncates_at_each_window_edge() {
    let group: Vec<_> = (1..=5)
        .map(|n| [n, n * 10, i32::from(n == 3), 88])
        .collect();
    probe(
        "HG05",
        "views",
        json!(group),
        json!([
            {"input":"chat","tag":1,"expand":true,"count":2,"at":"lo"},
            {"input":"chat","tag":1,"expand":true,"count":2},
            {"input":"chat","tag":1,"expand":true,"at":3}
        ]),
        json!([
            [[3, 4], false, false, false, null, null],
            [[4, 5], false, false, false, null, null],
            [[1, 2, 3, 4, 5], false, false, false, null, null]
        ]),
    );
}

#[test]
fn history_entry_value_semantics_and_input_identity() {
    let keys = [0, 0, 1, 2, 3];
    let matrix: Vec<_> = keys.iter().map(|n| keys.map(|k| *n == k)).collect();
    probe(
        "HG06",
        "values",
        stored(3),
        json!([]),
        json!([
            [1, 2, 3],
            true,
            false,
            true,
            false,
            true,
            true,
            false,
            [null, 0, 1],
            matrix,
            6,
            [1, 1],
            1,
            70
        ]),
    );
}

#[test]
fn loaded_history_rejects_missing_and_offscreen_changes_and_moves_across_anchor() {
    let original = [[3, 30], [4, 40], [5, 50], [6, 60], [7, 70], [8, 80]];
    let moved = [[3, 30], [5, 50], [6, 60], [4, 65], [7, 70]];
    probe(
        "HG07",
        "changes",
        stored(11),
        json!([
            ["move", -4, 65],
            ["move", 1, 65],
            ["buffer", -1],
            ["buffer", 1],
            ["group", -1],
            ["group", 4],
            ["buffer", 6],
            ["put", 1],
            ["put", 10],
            ["put", 11],
            ["peer", 0],
            ["story", 0],
            ["move", 4, 65],
            ["put", 2],
            ["delete", 7]
        ]),
        json!([
            original,
            [false, original],
            [false, original],
            [false, original],
            [false, original],
            [false, original],
            [true, original],
            [true, original],
            [false, original],
            [false, original],
            [false, original],
            [false, original],
            [false, original],
            [true, moved],
            [true, [[2, 20], [3, 30], [5, 50], [6, 60], [4, 65], [7, 70]]],
            [true, [[2, 20], [3, 30], [5, 50], [6, 60], [4, 65]]]
        ]),
    );
}

#[test]
fn reverse_reply_index_rebuilds_across_both_partitions_and_removes_last_reference() {
    probe(
        "HG08",
        "replies",
        json!([[2], [4], [6], [7]]),
        json!([
            ["add", 4],
            ["add", 6],
            ["add", 2],
            ["add", 7],
            ["refill"],
            ["drop", 4],
            ["drop", 6],
            ["refill"],
            ["drop", 2],
            ["drop", 7]
        ]),
        json!([
            [4],
            [4, 6],
            [2, 4, 6],
            [2, 4, 6, 7],
            [2, 4, 6, 7],
            [2, 6, 7],
            [2, 7],
            [2, 7],
            [7],
            null
        ]),
    );
}

#[test]
fn loading_and_loaded_hole_edits_preserve_late_ranges_separately() {
    probe(
        "HG09",
        "loading",
        stored(5),
        json!([
            ["insert", 3, 4],
            ["insert", 7, 9],
            ["insert", 7, 9],
            ["remove", 7, 9],
            ["remove", 4, 4],
            ["remove", 3, 5]
        ]),
        json!([
            [true, true, [3, 4, 5], 4],
            [false, true, [3, 4, 5], 4],
            [false, false, [3, 4, 5], 4],
            [false, true, [3, 4, 5], 4],
            [true, true, [3, 5], null],
            [true, true, [], null]
        ]),
    );
}

#[test]
fn pre_epoch_anchor_includes_only_the_selected_positive_indices() {
    probe(
        "HG10",
        "views",
        stored(9),
        json!([{"input":"list","list":[2,5,8],"at":-1}]),
        json!([[[2, 5, 8], false, false, false, null, null]]),
    );
}

#[test]
fn tagged_album_keeps_the_pre_epoch_anchor_and_excludes_its_older_sibling() {
    probe(
        "HG14",
        "views",
        json!([[1, -30, 0, 88], [2, -20, 1, 88]]),
        json!([{"input":"chat","message":2,"tag":1,"expand":true}]),
        json!([[[2], false, false, false, null, null]]),
    );
}

#[test]
fn contact_and_identity_alias_are_resolved_before_history_opens() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "HG11", op, reads, json!([]));
    step(
        json!([
            "windows",
            0,
            "tx",
            ["peers"],
            ["contacts", [603]],
            ["put", [3, true, null, 0]],
            ["related", [601], null],
            ["pref", "ab"]
        ]),
        json!([]),
    );
    step(
        json!(["windows", 0, "details", {}, [["contacts", []]]]),
        json!([
            [[
                "Initial",
                ["author", true, true, [601, 602], [3], "ab", null]
            ]],
            [[
                "Generic",
                ["author", false, false, [601, 602], [3], "ab", null]
            ]]
        ]),
    );
    check(rows);
}

fn filled_chat(case: &str, count: i32, hole: [i32; 2]) -> Vec<Value> {
    let mut rows = vec![];
    let mut messages = vec![json!("put")];
    messages.extend((1..=count).map(|id| json!([id, true, null, 0])));
    for op in [
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            messages,
            ["close", 1, i32::MAX - 1]
        ]),
        json!(["windows", 3, "tx", ["hole", hole[0], hole[1]]]),
    ] {
        push(&mut rows, case, op, json!([]), json!([]));
    }
    rows
}

#[test]
fn retained_history_removes_a_deleted_message_before_the_hole_closes() {
    let mut rows = filled_chat("HG12", 9, [1, 8]);
    let keep = [1, 2, 3, 4, 5, 6, 7, 8, 9];
    push(
        &mut rows,
        "HG12",
        json!(["windows", 3, "clip", {"id":5, "keep":keep}, [["delete", 3]]]),
        json!([
            [["Initial", 5, keep, false, false, null]],
            [["Generic", 5, [1, 2, 4, 5, 6, 7, 8, 9], false, false, null]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn rebuilt_bottom_window_keeps_all_messages_across_a_new_middle_hole() {
    let mut rows = filled_chat("HG13", 5, [3, 4]);
    let keep = [1, 2, 3, 4, 5];
    push(
        &mut rows,
        "HG13",
        json!(["windows", 3, "clip", {"keep":keep}]),
        json!([[["Initial", "upper", keep, false, false, null]]]),
        json!([]),
    );
    check(rows);
}
