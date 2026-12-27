use super::*;

fn run_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn stale_index_fallback_and_collision_with_stored_destination() {
    run_case(
        "MG01",
        vec![
            (
                json!([
                    "messagegaps",
                    0,
                    ["top"],
                    ["lookup", 3],
                    ["put", [2, 5, 9], {}],
                    ["neighbors", 5, 2],
                    ["neighbors", 10, 2],
                    ["lookup", 0],
                    ["lookup", 2],
                    ["lookup", 4],
                    ["lookup", 10],
                    ["debug"]
                ]),
                json!([
                    [null, null],
                    [false, null, null, null, null],
                    [9, [2]],
                    [null, [9, 5]],
                    [false, null, 2, null, 2],
                    [true, 20, 2, null, 5],
                    [false, null, 2, 2, 5],
                    [false, null, 9, 9, null],
                    [[2, 20], [5, 50], [9, 90]]
                ]),
            ),
            (
                json!(["messagegaps",0,["rewrite",2,2,{"time":150}],["lookup",2],["top"],["debug"],
            ["rewrite",5,9,{"text":"merged"}],["debug"],["lookup",5],["search","merged"],["top"]]),
                json!([
                    [false, 150, 2, null, 5],
                    [2, 9],
                    [[2, 150], [5, 50], [9, 90]],
                    [[2, 150], [9, 90]],
                    [false, null, 2, 2, 9],
                    [9],
                    [2, 9]
                ]),
            ),
        ],
    );
}

#[test]
fn incoming_counts_distinguish_missing_indices_from_stored_ids_inside_holes() {
    run_case(
        "MG02",
        vec![
            (
                json!(["messagegaps",3,["put",[1,4],{"flags":4}],["put",[2],{}],["put",[5],{"flags":256}],
            ["stats",[1,2,4]],["stats",[3]],["stats",[1,2,3,4,5]],["counts",1,5]]),
                json!([
                    [2, true, 2, false],
                    [0, false, 0, true],
                    [3, true, 3, true],
                    [3, true, [1, 4, 5], [2], 3, true]
                ]),
            ),
            (
                json!([
                    "messagegaps",
                    3,
                    ["close", 1, 2147483646],
                    ["stats", [1, 1, 3, 5]],
                    ["counts", 1, 5],
                    ["counts", 2, 4]
                ]),
                json!([
                    [3, false, 3, false],
                    [3, false, [1, 4, 5], [2], 3, false],
                    [1, false, [4], [2], 1, false]
                ]),
            ),
        ],
    );
}

#[test]
fn history_fetch_exclusions_in_both_directions_and_each_tag_space() {
    let mut steps = vec![(
        json!(["messagegaps",0,["put",[1,2,3,4,5,6,7,8],{"thread":61,"tag":8,"custom":"00ed"}],
            ["count",2,6,null,null,null],["count",2,6,8,null,null],["count",2,6,1,null,null],
            ["count",2,6,8,"00ed",null],["count",2,6,8,"00ed",61],["count",2,6,8,"00ed",62]]),
        json!([5, 5, 0, 5, 5, 0]),
    )];
    for (tag, custom, thread) in [
        (Some(8), Some("00ed"), Some(61)),
        (None, Some("00ed"), None),
        (Some(8), None, Some(61)),
        (None, None, Some(61)),
        (Some(8), None, None),
    ] {
        steps.push((
            json!([
                "messagegaps",
                0,
                ["fetch", 2, 6, tag, custom, thread, [30, 40], [5], 20],
                ["fetch", 6, 2, tag, custom, thread, [30, 40], [5], 20]
            ]),
            json!([[2, 6], [6, 2]]),
        ));
    }
    steps.push((
        json!([
            "messagegaps",
            0,
            ["fetch", 2, 7, null, null, null, [30, 40], [5], 2],
            ["fetch", 7, 2, null, null, null, [30, 40], [5], 2]
        ]),
        json!([[2, 6], [7, 6]]),
    ));
    run_case("MG03", steps);
}

#[test]
fn bounded_group_lookups_and_adjacent_group_insertion() {
    run_case(
        "MG04",
        vec![
            (
                json!(["messagegaps",0,["put",[4,8,10],{"group":1}],["put",[6],{"group":1}],
            ["album",2,5],["album",10,2],["album",6,2],["album",4,2],["same",4,10]]),
                json!([null, [6, 8], [4, 6], [4, 6], true]),
            ),
            (
                json!(["messagegaps",0,["put",[7],{"group":2}],["same",6,8],["same",8,10],
            ["put",[1],{"group":3}],["put",[3],{"group":1}],["put",[2],{"group":3}],
            ["album",1,10],["album",4,10],["album",7,10],["album",8,10],["same",1,2],["same",3,4]]),
                json!([false, true, [1, 2], [3, 4, 6], [7], [8, 10], true, true]),
            ),
        ],
    );
}

#[test]
fn media_reference_promotion_direct_rekey_and_embedded_sibling_removal() {
    run_case(
        "MG05",
        vec![
            (
                json!(["messagegaps",0,["store",null],["put",[1],{"media":[17,18]}],["store",17],["media"],
            ["resolve",17],["embedded",1,18],["embedded",1,99],["move",17,null],["media"],["resolve",17]]),
                json!([
                    [["reference", 1, 10], ["reference", 1, 10]],
                    [true, null, 17],
                    18,
                    null,
                    [1],
                    [["reference", 1, 10]],
                    [false, null, null]
                ]),
            ),
            (
                json!(["messagegaps",0,["put",[2,3],{"media":[18]}],["media"],["resolve",18],["delete",[2]],["media"],
            ["delete",[1,3]],["media"],["store",21],["media"],["move",21,22],["media"],["resolve",21],["resolve",22]]),
                json!([
                    [["direct", 18, 3]],
                    [true, 18, 18],
                    [["direct", 18, 2]],
                    [],
                    [["direct", 21, 2]],
                    [],
                    [["direct", 22, 2]],
                    [false, null, null],
                    [true, 22, 22]
                ]),
            ),
        ],
    );
}

#[test]
fn rendered_peer_and_story_dependencies_and_media_text_reindexing() {
    run_case(
        "MG06",
        vec![
            (
                json!(["messagegaps",0,["links"],["put",[1],{"thread":33,"author":34,"media":[27],"links":true}],
            ["render",1],["search","attachment27"]]),
                json!([[[30, 31, 32, 33, 34, 105], ["ac", "bd"]], [1]]),
            ),
            (
                json!(["messagegaps",0,["rewrite",1,1,{"thread":33,"author":34,"media":[28],"links":true,"text":"changed"}],
            ["render",1],["search","attachment27"],["search","attachment28"]]),
                json!([[[30, 31, 32, 33, 34, 105], ["ac", "bd"]], [], [1]]),
            ),
        ],
    );
}
