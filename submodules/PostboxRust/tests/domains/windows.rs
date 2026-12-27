use super::*;

fn album() -> Value {
    json!([
        "put",
        [1, true, null, 1],
        [2, true, 42, 0],
        [3, true, 42, 1],
        [4, true, 42, 0],
        [5, true, null, 1]
    ])
}

fn alternating() -> Value {
    json!([
        "put",
        [1, true, null, 0],
        [2, false, null, 0],
        [3, true, null, 0],
        [4, false, null, 0],
        [5, true, null, 0]
    ])
}

#[test]
fn additional_history_data_replays_contacts_groups_cached_peers_and_cache() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV01", op, reads, json!([]));
    step(
        json!([
            "windows",
            0,
            "tx",
            ["peers"],
            album(),
            ["related", [601, 999], null],
            ["pref", "ab"]
        ]),
        json!([]),
    );
    let snapshot = |kind, title, contact, related, messages, pref, cache| {
        json!([[
            kind,
            [title, contact, contact, related, messages, pref, cache]
        ]])
    };
    let old = json!([601, 602]);
    let new = json!([602, 603]);
    let group = json!([2, 3, 4]);
    let smaller = json!([3, 4]);
    step(
        json!([
            "windows",
            0,
            "details",
            {},
            [["contacts", [603]]],
            [["title", "edited"]],
            [["related", [603], null]],
            [["pref", "cc"]],
            [["cache", "1234"]],
            [["delete", 2]],
            [["contacts", []], ["cache", null]]
        ]),
        json!([
            snapshot("Initial", "author", false, &old, &group, "ab", json!(null)),
            snapshot("Generic", "author", true, &old, &group, "ab", json!(null)),
            snapshot("Generic", "edited", true, &old, &group, "ab", json!(null)),
            snapshot("Generic", "edited", true, &new, &group, "ab", json!(null)),
            [],
            snapshot("Generic", "edited", true, &new, &group, "ab", json!("1234")),
            snapshot(
                "Generic",
                "edited",
                true,
                &new,
                &smaller,
                "ab",
                json!("1234")
            ),
            snapshot(
                "Generic",
                "edited",
                false,
                &new,
                &smaller,
                "ab",
                json!(null)
            )
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!(["windows", 0, "details", {}]),
        json!([snapshot(
            "Initial",
            "edited",
            false,
            &new,
            &smaller,
            "cc",
            json!(null)
        )]),
    );
    check(rows);
}

#[test]
fn grouped_history_expands_tagged_album_and_keeps_siblings_while_loading() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV02", op, reads, json!([]));
    step(json!(["windows", 0, "tx", ["peers"], album()]), json!([]));
    step(
        json!(["windows", 0, "grouped", {}]),
        json!([[["Initial", [1, 3, 5], [null, 42, null], [false, true, false]]]]),
    );
    step(
        json!(["windows",0,"grouped",{"expand":true}]),
        json!([[[
            "Initial",
            [1, 2, 3, 4, 5],
            [null, 42, 42, 42, null],
            [false, true, true, true, false]
        ]]]),
    );
    step(
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            album(),
            ["read", [2, 0, 5, 3]]
        ]),
        json!([]),
    );
    step(
        json!(["windows",3,"anchor",{"id":4},[["close",1,i32::MAX-1]]]),
        json!([
            [["Initial", 4, [2, 3, 4], true, true, null]],
            [["FillHole", 4, [1, 2, 3, 4, 5], false, false, 2]]
        ]),
    );
    check(rows);
}

#[test]
fn history_of_interest_prioritizes_custom_then_unread_then_scroll() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV03", op, reads, json!([]));
    step(
        json!([
            "windows",
            0,
            "tx",
            ["peers"],
            alternating(),
            ["scroll", 3, [2, 4, 99]]
        ]),
        json!([]),
    );
    step(
        json!(["windows",0,"interest",{"count":2}]),
        json!([[["Initial", "upper", [4, 5], false, null, "chat", 3, [2, 4]]]]),
    );
    step(
        json!(["windows", 0, "tx", ["include"], ["read", [5, 4, 5, 0]]]),
        json!([]),
    );
    step(
        json!(["windows",0,"interest",{"count":2}]),
        json!([[["Initial", 3, [2, 3, 4, 5], true, null, "chat", 3, [2, 4]]]]),
    );
    step(
        json!(["windows", 0, "tx", ["read", [1, 2, 5, 2]]]),
        json!([]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!(["windows",0,"interest",{"count":2}]),
        json!([[["Initial", 1, [1, 2, 3], true, 2, "chat", 3, [2, 4]]]]),
    );
    step(
        json!(["windows",0,"interest",{"custom":4}]),
        json!([[["Initial", 4, [1, 2, 3, 4, 5], true, 2, "chat", 3, [2, 4]]]]),
    );
    check(rows);
}

#[test]
fn fixed_unread_separator_and_transient_outgoing_receipts() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV04", op, reads, json!([]));
    step(
        json!([
            "windows",
            0,
            "tx",
            ["peers"],
            alternating(),
            ["read", [1, 2, 5, 2]]
        ]),
        json!([]),
    );
    let ids = [1, 2, 3, 4, 5];
    let before = [false, true, false, false, false];
    let after = [false, true, false, true, false];
    step(
        json!(["windows",0,"read",{"fixed":[3,0,5,1]},[["read",[5,4,5,0]]]]),
        json!([
            [["Initial", ids, before, 1, 2, 4]],
            [["Generic", ids, after, 1, 0, 4]]
        ]),
    );
    step(
        json!(["windows", 0, "read", {}]),
        json!([[["Initial", ids, after, 0, 0, null]]]),
    );
    check(rows);
}

#[test]
fn migrated_tagged_gallery_renumbers_both_histories() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV05", op, reads, json!([]));
    step(
        json!([
            "windows",
            0,
            "tx",
            ["peers"],
            ["contacts", [603]],
            ["old", [1, true, null, 1], [2, true, null, 1]],
            [
                "put",
                [1, true, null, 1],
                [2, true, null, 0],
                [3, true, null, 1]
            ]
        ]),
        json!([]),
    );
    let positions = |kind: &str, items: &[(i32, i32)]| {
        let entries: Vec<_> = items
            .iter()
            .enumerate()
            .map(|(i, (peer, id))| json!([peer, id, i, items.len(), true]))
            .collect();
        json!([[kind, entries]])
    };
    let own = [(600, 1), (600, 3)];
    let all = [(601, 1), (601, 2), (600, 1), (600, 3)];
    step(
        json!(["windows", 0, "positions", {}, [["related", [], 2]]]),
        json!([positions("Initial", &own), positions("UpdateVisible", &all)]),
    );
    step(
        json!(["windows",0,"positions",{"single":true}]),
        json!([positions("Initial", &own)]),
    );
    step(
        json!([
            "windows",
            0,
            "positions",
            {},
            [["deleteOld", 1]],
            [["delete", 1]]
        ]),
        json!([
            positions("Initial", &all),
            positions("Generic", &all[1..]),
            positions("Generic", &[(601, 2), (600, 3)])
        ]),
    );
    check(rows);
}

#[test]
fn open_history_holds_back_a_gap_and_rebuilt_view_keeps_only_handed_over_ids() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV06", op, reads, json!([]));
    let five = [1, 2, 3, 4, 5];
    let nine = [1, 2, 3, 4, 5, 6, 7, 8, 9];
    step(
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            album(),
            ["close", 1, i32::MAX - 1]
        ]),
        json!([]),
    );
    step(
        json!([
            "windows",
            3,
            "clip",
            {},
            [["hole", 6, 8], ["put", [9, true, null, 0]]],
            [["put", [8, true, null, 0]], ["close", 8, 8]],
            [
                ["put", [6, true, null, 0], [7, true, null, 0]],
                ["close", 6, 7]
            ]
        ]),
        json!([
            [["Initial", "upper", five, false, false, null]],
            [["FillHole", "upper", five, false, false, null]],
            [["FillHole", "upper", five, false, false, null]],
            [["FillHole", "upper", nine, false, false, null]]
        ]),
    );
    step(
        json!(["windows",3,"clip",{"id":5},[["hole",1,8]]]),
        json!([
            [["Initial", 5, nine, false, false, null]],
            [["FillHole", 5, nine, false, false, null]]
        ]),
    );
    step(
        json!(["windows",3,"clip",{"id":5}]),
        json!([[["Initial", 5, [], true, false, null]]]),
    );
    let keep = [1, 2, 3, 5, 6, 7, 8, 9];
    step(
        json!(["windows",3,"clip",{"id":5,"keep":keep},[["delete",6],["close",1,8]]]),
        json!([
            [["Initial", 5, keep, false, false, null]],
            [["FillHole", 5, [1, 2, 3, 4, 5, 7, 8, 9], false, false, null]]
        ]),
    );
    check(rows);
}

#[test]
fn missing_anchor_keeps_loading_history_empty() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV07", op, reads, json!([]));
    step(json!(["windows", 3, "tx", ["peers"]]), json!([]));
    step(
        json!(["windows", 3, "anchor", {"id": 5}]),
        json!([[["Initial", "upper", [], true, false, null]]]),
    );
    check(rows);
}

#[test]
fn deleting_a_cached_anchor_empties_the_live_loading_view() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV08", op, reads, json!([]));
    step(
        json!(["windows", 3, "tx", ["peers"], ["put", [5, true, null, 0]]]),
        json!([]),
    );
    step(
        json!(["windows", 3, "anchor", {"id": 5}, [["delete", 5]]]),
        json!([
            [["Initial", 5, [5], true, true, null]],
            [["Generic", "upper", [], true, false, null]]
        ]),
    );
    check(rows);
}

#[test]
fn same_batch_insert_into_a_singleton_hole_admits_the_successor() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV09", op, reads, json!([]));
    step(
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            [
                "put",
                [1, true, null, 0],
                [2, true, null, 0],
                [3, true, null, 0],
                [4, true, null, 0],
                [5, true, null, 0]
            ],
            ["close", 1, i32::MAX - 1]
        ]),
        json!([]),
    );
    step(
        json!([
            "windows",
            3,
            "clip",
            {},
            [
                ["hole", 6, 6],
                ["put", [6, true, null, 0], [7, true, null, 0]]
            ]
        ]),
        json!([
            [["Initial", "upper", [1, 2, 3, 4, 5], false, false, null]],
            [[
                "FillHole",
                "upper",
                [1, 2, 3, 4, 5, 6, 7],
                false,
                false,
                null
            ]]
        ]),
    );
    check(rows);
}

#[test]
fn partial_single_message_anchor_makes_no_read_claim() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV11", op, reads, json!([]));
    step(
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            ["read", [3, 0, 10, 2]],
            ["put", [5, true, null, 0]]
        ]),
        json!([]),
    );
    step(
        json!(["windows", 3, "anchor", {"id": 5, "count": 10}]),
        json!([[["Initial", 5, [5], true, true, null]]]),
    );
    check(rows);
}

#[test]
fn closing_the_history_hole_loads_the_same_anchor_once() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV12", op, reads, json!([]));
    step(
        json!(["windows", 3, "tx", ["peers"], ["put", [5, true, null, 0]]]),
        json!([]),
    );
    step(
        json!([
            "windows",
            3,
            "anchor",
            {"id": 5, "count": 10},
            [["close", 1, i32::MAX - 1]]
        ]),
        json!([
            [["Initial", 5, [5], true, true, null]],
            [["FillHole", 5, [5], false, false, null]]
        ]),
    );
    step(
        json!(["windows", 3, "anchor", {"id": 5, "count": 10}]),
        json!([[["Initial", 5, [5], false, false, null]]]),
    );
    check(rows);
}

#[test]
fn open_history_admits_the_next_message_without_loading_or_evicting() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "WV13", op, reads, json!([]));
    step(
        json!([
            "windows",
            3,
            "tx",
            ["peers"],
            [
                "put",
                [1, true, null, 0],
                [2, true, null, 0],
                [3, true, null, 0],
                [4, true, null, 0],
                [5, true, null, 0]
            ],
            ["close", 1, i32::MAX - 1]
        ]),
        json!([]),
    );
    step(
        json!(["windows", 3, "clip", {}, [["put", [6, true, null, 0]]]]),
        json!([
            [["Initial", "upper", [1, 2, 3, 4, 5], false, false, null]],
            [["Generic", "upper", [1, 2, 3, 4, 5, 6], false, false, null]]
        ]),
    );
    check(rows);
}
