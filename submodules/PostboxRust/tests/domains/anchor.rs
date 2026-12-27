use super::*;

fn put(owner: Option<i64>, thread: Option<i64>, ids: &[i32]) -> Value {
    let mut action = vec![json!("put"), json!(owner), json!(thread)];
    for id in ids {
        let group = (3..=4).contains(id).then_some(88);
        action.push(json!([id, group, false, format!("m{id}")]));
    }
    Value::Array(action)
}

fn tail(ids: &[i32]) -> Value {
    json!(["hi", ids, null, null, false, false, false, null, null])
}

#[test]
fn anchor_index_orders_bounds_and_ties() {
    let mut rows = vec![];
    let sorted = [
        json!("lo"),
        json!([71, 1, 8, 99]),
        json!([71, 0, 1, 100]),
        json!([72, 0, 1, 100]),
        json!([71, 0, 2, 100]),
        json!([71, 1, 1, 100]),
        json!("hi"),
    ];
    let order = [4, 6, 0, 3, 1, 5, 2, 3];
    let values: Vec<_> = order.iter().map(|&i| &sorted[i]).collect();
    let matrix: Vec<Vec<_>> = order
        .iter()
        .map(|&i| {
            order
                .iter()
                .map(|&j| {
                    if sorted[j].is_array() {
                        json!([i < j, i == j, i < j, i <= j])
                    } else {
                        json!([i < j, i == j])
                    }
                })
                .collect()
        })
        .collect();
    push(
        &mut rows,
        "AH01",
        json!(["anchor", "compare", values]),
        json!(matrix),
        json!([]),
    );
    check(rows);
}

#[test]
fn supplied_indices_define_subset_window_filtering_and_album_projection() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH02", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            put(None, None, &[1, 2, 3, 4, 5, 6, 7, 8, 9])
        ]),
        json!([]),
    );
    let list = [1, 3, 4, 6, 7, 9];
    step(json!(["anchor","messages",{"messages":[]}]), tail(&[]));
    step(
        json!(["anchor","messages",{"messages":list,"at":"lo","count":2}]),
        json!(["lo", [1, 3], null, 4, false, false, false, null, null]),
    );
    step(
        json!(["anchor","messages",{"messages":list,"count":2}]),
        json!(["hi", [7, 9], 6, null, false, false, false, null, null]),
    );
    step(
        json!(["anchor","messages",{"messages":list,"at":4,"count":2,"read":3}]),
        json!([
            4,
            [3, 4, 6, 7],
            1,
            9,
            false,
            false,
            false,
            3,
            [[3, 4], true, true, true, true, null]
        ]),
    );
    step(
        json!(["anchor","messages",{"messages":list,"at":4,"ignore":[4],"skip":[6,8],"read":3}]),
        json!([4, [1, 3, 9], null, null, false, false, false, 3, null]),
    );
    step(
        json!(["anchor","messages",{"messages":list,"holes":[[5,5]]}]),
        json!(["hi", [6, 7, 9], null, null, true, false, false, null, null]),
    );
    check(rows);
}

#[test]
fn external_thread_interest_reanchors_on_input_and_replaces_holes() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH03", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            put(None, Some(5), &[1, 2, 3, 4, 6]),
            put(None, Some(9), &[5])
        ]),
        json!([]),
    );
    let full = [1, 2, 3, 4, 6];
    let loaded = json!([
        3,
        full,
        null,
        null,
        false,
        false,
        false,
        3,
        [[3, 4], true, true, true, true, null]
    ]);
    let blocked = json!(["hi", [], null, null, true, true, true, null, null]);
    step(
        json!(["anchor","interest",{"read":3},{"read":3,"holes":[[2,4]]},{"read":3},{},
        {"read":6,"messages":[1,5,6]}]),
        json!([
            [["Initial", loaded]],
            [["FillHole", blocked]],
            [["FillHole", loaded]],
            [["FillHole", tail(&full)]],
            [[
                "FillHole",
                [
                    6,
                    [1, 5, 6],
                    null,
                    null,
                    false,
                    false,
                    false,
                    6,
                    [[6], true, true, true, true, null]
                ]
            ]]
        ]),
    );
    check(rows);
}

#[test]
fn external_thread_late_gap_holds_back_only_its_own_replies() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH04", op, reads, json!([]));
    let max = i32::MAX - 1;
    step(
        json!(["anchor","tx",{"namespace":3},put(None,Some(5),&[1,2,3,4,5]),["close",null,1,max],["close",5,1,max]]),
        json!([]),
    );
    let first = tail(&[1, 2, 3, 4, 5]);
    step(
        json!(["anchor","thread",{"namespace":3},[["hole",5,6,8],put(None,Some(5),&[9])],
        [["close",5,6,8]]]),
        json!([
            [["Initial", first]],
            [["Generic", first]],
            [["Generic", tail(&[1, 2, 3, 4, 5, 9])]]
        ]),
    );
    check(rows);
}

#[test]
fn combined_history_key_filters_thread_and_replays_deletes() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH05", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            put(None, Some(5), &[1, 2, 3, 4]),
            put(None, Some(6), &[5])
        ]),
        json!([]),
    );
    step(
        json!(["anchor","combined",{"thread":5,"ignore":[2]},[["delete",null,[4]]],
        [put(None,Some(5),&[6])]]),
        json!([[tail(&[1, 3, 4])], [tail(&[1, 3])], [tail(&[1, 3, 6])]]),
    );
    check(rows);
}

#[test]
fn top_chat_messages_follow_watched_peers_and_edits() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH06", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            ["include", [71, 72, 73]],
            put(Some(71), None, &[1, 2])
        ]),
        json!([]),
    );
    let one = json!([71, 2, "m2"]);
    let two = json!([72, 1, "m1"]);
    step(
        json!(["anchor","top",{"peers":[72,71]},[put(Some(73),None,&[8])],
        [put(Some(72),None,&[1])],[["edit",71,null,[2,null,false,"revised"]]],
        [["delete",71,[2]]],[["delete",72,[1]]]]),
        json!([
            [[one]],
            [],
            [[one, two]],
            [[[71, 2, "revised"], two]],
            [[[71, 1, "m1"], two]],
            [[[71, 1, "m1"]]]
        ]),
    );
    check(rows);
}

#[test]
fn top_indexable_message_can_be_outside_history_page() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH07", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            ["put", null, null, [1, null, true, "a"]],
            put(None, None, &[2, 3])
        ]),
        json!([]),
    );
    step(
        json!(["anchor","tagged",{"count":2},[["put",null,null,[4,null,true,"b"]]],
        [["delete",null,[4]]]]),
        json!([[[[2, 3], [1]]], [[[3, 4], [4]]], [[[2, 3], []]]]),
    );
    step(json!(["restart"]), json!([]));
    step(json!(["anchor", "tagged", {}]), json!([[[[1, 2, 3], []]]]));
    check(rows);
}

#[test]
fn saved_messages_stats_count_indexed_dialogs_after_boundary() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH08", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "stats",
            {},
            [put(None, Some(5), &[1, 2]), ["info", 5, true]],
            [["boundary", 1]],
            [put(None, Some(6), &[3]), ["info", 6, true]],
            [["delete", null, [2]]],
            [["info", 6, false]]
        ]),
        json!([
            [[true, 0]],
            [[true, 0]],
            [],
            [[false, 2]],
            [[false, 2]],
            [[false, 1]]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!(["anchor", "stats", {}, [["delete", null, [1]]]]),
        json!([[[false, 1]], [[false, 0]]]),
    );
    check(rows);
}

#[test]
fn thread_location_reemission_reports_fill_for_both_id_and_index_anchors() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH-REEMIT", op, reads, json!([]));
    step(
        json!(["anchor", "tx", {}, put(None, Some(5), &[1, 2, 3])]),
        json!([]),
    );
    let loaded = json!([
        2,
        [1, 2, 3],
        null,
        null,
        false,
        false,
        false,
        null,
        [[2], true, true, true, true, null]
    ]);
    for mode in ["thread", "threadId"] {
        step(
            json!(["anchor",mode,{"at":2},{}]),
            json!([[["Initial", loaded]], [["FillHole", loaded]]]),
        );
    }
    check(rows);
}

#[test]
fn stale_top_tag_reference_does_not_hide_surviving_history() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "AH-STALE", op, reads, json!([]));
    step(
        json!([
            "anchor",
            "tx",
            {},
            put(None, None, &[1, 2, 3]),
            ["put", null, null, [4, null, true, "top"]]
        ]),
        json!([]),
    );
    step(json!(["anchor", "danglingTop", {}]), json!([4, true]));
    step(json!(["anchor", "tagged", {}]), json!([[[[1, 2, 3], []]]]));
    check(rows);
}
