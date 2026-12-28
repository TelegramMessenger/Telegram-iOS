use super::*;

fn replay(id: &str, mode: &str, options: Value, batches: Value, observations: Vec<Value>) {
    let mut request = vec![json!("holdback"), json!(mode), options];
    request.extend(batches.as_array().unwrap().iter().cloned());
    let expected = observations
        .into_iter()
        .enumerate()
        .map(|(i, observation)| {
            if observation.is_null() {
                json!([])
            } else {
                let kind = if i == 0 {
                    "Initial"
                } else if mode == "gap" {
                    "FillHole"
                } else {
                    "Generic"
                };
                json!([[kind, observation]])
            }
        })
        .collect();
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        Value::Array(request),
        Value::Array(expected),
        json!([]),
    );
    if id == "HB06" {
        push(
            &mut rows,
            id,
            json!(["messages", 909, 0, ["group", 1], ["group", 3]]),
            json!([[1, 3], [1, 3]]),
            json!([]),
        );
        push(
            &mut rows,
            id,
            json!(["holdback","groups",{"at":2},[]]),
            json!([[["Initial", [[1, [1, 3]], [3, [1, 3]]]]]]),
            json!([]),
        );
        push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
        push(
            &mut rows,
            id,
            json!(["holdback","groups",{"at":2},[]]),
            json!([[["Initial", [[1, [1, 3]], [3, [1, 3]]]]]]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn history_holds_back_older_entries_until_backward_gap_is_closed() {
    let visible = json!([5, 6, 7]);
    replay(
        "HB01",
        "gap",
        json!({"at":6}),
        json!([
            [["put", [5, 6, 7], {}], ["close", 1, i32::MAX - 1]],
            [["hole", 2, 4], ["put", [1], {}]],
            [["put", [2], {}], ["close", 2, 2]],
            [["put", [3, 4], {}], ["close", 3, 4]]
        ]),
        vec![
            visible.clone(),
            visible.clone(),
            visible,
            json!([1, 2, 3, 4, 5, 6, 7]),
        ],
    );
}

#[test]
fn history_recomputes_read_edge_but_never_claims_reads_on_partial_album() {
    let reads = json!([[], [0, 5], [3, 2], [4, 1], [5, 1], [8, 0]]);
    let full = json!([
        [3, 4, 5, 6],
        [2, 3, 4, 5],
        false,
        2,
        7,
        [null, [2, 30], [3, 30], [5, 50], [5, 50], null]
    ]);
    let album = json!([
        [3, 4],
        [null, null],
        true,
        null,
        null,
        [null, null, null, null, null, null]
    ]);
    replay(
        "HB02",
        "read",
        json!({"at":4,"count":2,"positions":true,"reads":reads}),
        json!([
            [["put",[1,2],{}],["put",[3,4],{"group":77}],["put",[5],{"out":true}],["put",[6,7],{}]]
        ]),
        vec![json!([full, album])],
    );
}

#[test]
fn history_search_uses_inclusive_predecessor_across_entry_representations() {
    let messages = [2, 5, 7, 11];
    let queries = json!(["lo", 1, 2, 3, 5, 6, 7, 10, 11, 12, "hi"]);
    let expected: Vec<_> = queries
        .as_array()
        .unwrap()
        .iter()
        .map(|q| {
            let n = q.as_i64().unwrap_or(if q == "lo" { 0 } else { 100 });
            let p = messages.iter().filter(|&&id| id <= n).count() as i64 - 1;
            json!([p, p, p, p, p, messages.map(|id| n <= id)])
        })
        .collect();
    replay(
        "HB03",
        "search",
        json!({"queries":queries}),
        json!([[["put", messages, {}]]]),
        vec![json!(expected)],
    );
}

#[test]
fn filtered_replies_resolve_a_late_target_on_both_sides_of_anchor() {
    let missing = json!([[2, [1], [null]], [4, [1], [null]]]);
    let attached = json!([[2, [1], ["target"]], [4, [1], ["target"]]]);
    replay(
        "HB04",
        "reply",
        json!({"at":3,"tag":1}),
        json!([
            [["put",[2,4],{"reply":1,"tag":1}]],
            [["put",[1],{"text":"target"}]],
            [["delete",[1]]],
            [["delete",[2,4]]]
        ]),
        vec![missing.clone(), attached, missing, json!([])],
    );
}

#[test]
fn pending_timestamps_cross_anchor_in_both_directions() {
    replay(
        "HB05",
        "time",
        json!({"at":3}),
        json!([
            [["put",[1,3,5],{}],["put",[2,4],{"pending":true}]],
            [["move",1,[4],45]],
            [["move",3,[],15]]
        ]),
        vec![
            json!([[1, 10], [2, 20], [3, 30], [4, 40], [5, 50]]),
            json!([[1, 10], [3, 30], [4, 40], [2, 45], [5, 50]]),
            json!([[1, 10], [4, 15], [3, 30], [2, 45], [5, 50]]),
        ],
    );
}

#[test]
fn live_album_group_info_rejoins_after_separator_deletion() {
    let joined = json!([[1, [1, 3]], [3, [1, 3]]]);
    replay(
        "HB06",
        "groups",
        json!({"at":2}),
        json!([
            [["put",[1,3],{"group":77}]],
            [["put",[2],{}]],
            [["delete",[2]]]
        ]),
        vec![joined.clone(), json!([[1, [1]], [2, []], [3, [3]]]), joined],
    );
}

#[test]
fn live_thread_read_receipts_interleave_with_typing_draft_and_removal() {
    let start = json!([["m2", true], ["m4", false]]);
    let typing = json!([["m2", true], ["typing", false], ["m4", false]]);
    let read = json!([["m2", true], ["typing", false], ["m4", true]]);
    replay(
        "HB07",
        "text",
        json!({"thread":7}),
        json!([
            [["peers"],["put",[2,4],{"thread":7,"out":true}],["info",7,2]],
            [["draft",7,"typing"]],
            [["info",7,4]],
            [["draft",7,null]]
        ]),
        vec![start, typing, read, json!([["m2", true], ["m4", true]])],
    );
}

#[test]
fn filtered_order_statistics_count_thread_and_custom_intersections() {
    let setup = json!([[["put",[1,3],{"thread":7,"tag":1,"custom":"ab"}],
        ["put",[2],{"thread":7}],["put",[4],{"tag":1,"custom":"ab"}],
        ["put",[5],{"tag":1,"custom":"cd"}]]]);
    for (case, opts, expected) in [
        (
            "HB08",
            json!({"positions":true,"thread":7}),
            json!([[1, 0, 3], [2, 1, 3], [3, 2, 3]]),
        ),
        (
            "HB09",
            json!({"positions":true,"thread":7,"tag":1}),
            json!([[1, 0, 2], [3, 1, 2]]),
        ),
        (
            "HB10",
            json!({"positions":true,"tag":1,"custom":"ab"}),
            json!([[1, 0, 3], [3, 1, 3], [4, 2, 3]]),
        ),
    ] {
        replay(case, "positions", opts, setup.clone(), vec![expected]);
    }
}

#[test]
fn live_custom_tag_admits_untagged_album_siblings_but_skips_other_albums() {
    replay(
        "HB11",
        "ids",
        json!({"at":"lo","tag":1,"custom":"aa"}),
        json!([
            [["put",[1],{"tag":1,"custom":"aa","group":41}],["put",[2],{"group":41}]],
            [["put",[3],{"group":41}]],
            [["put",[4],{"tag":1,"custom":"bb","group":42}]],
            [["put",[5],{"tag":1,"custom":"aa","group":43}]]
        ]),
        vec![
            json!([1, 2]),
            json!([1, 2, 3]),
            json!(null),
            json!([1, 2, 3, 5]),
        ],
    );
}
