use super::*;

fn step(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    push(rows, case, op, reads, json!([]));
}

#[test]
fn author_and_forward_author_removal_scopes_survive_reopen() {
    let mut rows = vec![];
    let batch = json!([{"id":1,"time":10,"author":80},{"id":2,"time":20,"author":81,"forward":80,"uid":9002},
        {"id":3,"time":30,"author":80,"forward":81,"uid":9003},{"id":4,"time":40,"forward":80},{"id":5,"time":50}]);
    step(
        &mut rows,
        "RG01",
        json!(["ranges", 0, 11, 0, ["store", batch]]),
        json!([]),
    );
    step(
        &mut rows,
        "RG01",
        json!(["ranges",0,11,1,["store",[{"id":1,"time":10,"author":80,"forward":80}]]]),
        json!([]),
    );
    step(
        &mut rows,
        "RG01",
        json!(["ranges",0,12,0,["store",[{"id":1,"time":10,"author":80}]]]),
        json!([]),
    );
    step(&mut rows, "RG01", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "RG01",
        json!([
            "ranges",
            0,
            11,
            0,
            ["all", null, 2],
            ["deleteAuthor", 80],
            ["all", null, 10],
            ["recent", [1, 2, 3, 4, 5]],
            ["deleteForward", 80],
            ["all", null, 10],
            ["recent", [1, 2, 3, 4, 5]]
        ]),
        json!([
            [[0, 1], [0, 2]],
            [[0, 2], [0, 4], [0, 5], [1, 1]],
            [true, false, true, false, false],
            [[0, 5], [1, 1]],
            [true, true, true, true, false]
        ]),
    );
    step(
        &mut rows,
        "RG01",
        json!(["ranges", 0, 12, 0, ["all", null, 10]]),
        json!([[[0, 1]]]),
    );
    check(rows);
}

#[test]
fn bidirectional_fetch_equal_timestamps_and_thread_endpoints() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RG02",
        json!(["ranges",0,20,0,["store",[
        {"id":1,"time":100,"thread":7},{"id":4,"time":110,"thread":7},
        {"id":3,"time":110,"thread":8},{"id":2,"time":110,"thread":7},{"id":5,"time":120,"thread":7}]],
        ["all",0,10],["fetch",[2,110],true,[5,120],9],["fetch",[2,110],false,[5,120],9],
        ["fetch",[5,120],true,[1,100],2],["fetch",[4,110],false,[1,100],9],
        ["thread",[2,110],true,[5,120],8,7],["thread",[5,120],false,[1,100],8,7],
        ["thread",[2,110],true,[4,110],8,8]]),
        json!([
            [[0, 1], [0, 2], [0, 3], [0, 4], [0, 5]],
            [2, 3, 4],
            [3, 4],
            [5, 4],
            [3, 2],
            [2, 4, 5],
            [4, 2, 1],
            [3]
        ]),
    );
    check(rows);
}

#[test]
fn date_clear_reopens_only_affected_thread_and_chat_holes() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RG03",
        json!(["ranges",3,30,0,["store",[
        {"id":1,"time":90,"thread":7},{"id":2,"time":100,"thread":7},
        {"id":3,"time":105,"thread":8},{"id":5,"time":110,"thread":7},{"id":6,"time":120,"thread":8}]],
        ["close",null,1,10],["close",7,1,10],["close",8,1,10],["holes",null,1,10],["holes",7,1,10]]),
        json!([[], []]),
    );
    step(
        &mut rows,
        "RG03",
        json!(["ranges",3,30,1,["store",[{"id":2,"time":100,"thread":7}]]]),
        json!([]),
    );
    step(
        &mut rows,
        "RG03",
        json!([
            "ranges",
            3,
            30,
            0,
            ["clear", 7, 100, 110, "just"],
            ["holes", null, 1, 10],
            ["holes", 7, 1, 10],
            ["holes", 8, 1, 10],
            ["recent", [1, 2, 3, 4, 5, 6]],
            ["all", null, 20]
        ]),
        json!([
            [[2, 5]],
            [[2, 5]],
            [],
            [false, true, false, false, true, false],
            [[0, 1], [0, 3], [0, 6], [1, 2]]
        ]),
    );
    step(&mut rows, "RG03", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "RG03",
        json!([
            "ranges",
            3,
            30,
            0,
            ["holes", 7, 1, 10],
            ["clear", null, 100, 100, "except"],
            ["all", null, 20],
            ["clear", 8, null, null, "all"],
            ["all", null, 20],
            ["holes", 8, 1, 10],
            ["holes", null, 1, 10]
        ]),
        json!([
            [[2, 5]],
            [[0, 1], [0, 3], [0, 6]],
            [[0, 1]],
            [[3, 6]],
            [[2, 6]]
        ]),
    );
    check(rows);
}

#[test]
fn batched_tag_scans_callback_stops_and_reindex_idempotence() {
    let mut rows = vec![];
    let data = (1..=35)
        .map(|id| json!({"id":id,"time":id*10,"thread":1+id%2,"tag":8,"custom":["01ff"]}))
        .collect::<Vec<_>>();
    step(
        &mut rows,
        "RG04",
        json!([
            "ranges",
            0,
            40,
            0,
            ["store", data],
            ["summary", null, 8, "01ff"],
            ["summary", 1, 8, "01ff"]
        ]),
        json!([35, 17]),
    );
    let ascending = (1..=35).collect::<Vec<_>>();
    let even = (2..=34).step_by(2).collect::<Vec<_>>();
    let latest = (16..=35).rev().collect::<Vec<_>>();
    step(
        &mut rows,
        "RG04",
        json!([
            "ranges",
            0,
            40,
            0,
            ["scan", 8, null, true],
            ["scan", 8, 1, true],
            ["scan", 8, null, false],
            ["scan", 8, 1, false],
            ["top", 11, true],
            ["top", 21, false],
            ["attributes", 33, false],
            ["reindex", null, "01ff"],
            ["reindex", 1, "01ff"],
            ["reindex", null, "01ff"],
            ["summary", null, 8, "01ff"],
            ["summary", 1, 8, "01ff"]
        ]),
        json!([
            ascending,
            even,
            [1, 11, 21, 31],
            [2, 22],
            latest,
            [35, 25, 15],
            [[35, ["01ff"]], [3, ["01ff"]]],
            35,
            17
        ]),
    );
    step(&mut rows, "RG04", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "RG04",
        json!([
            "ranges",
            0,
            40,
            0,
            ["reindex", 1, "01ff"],
            ["summary", 1, 8, "01ff"],
            ["scan", 8, 1, true]
        ]),
        json!([17, even]),
    );
    check(rows);
}

#[test]
fn constrained_random_tag_selection_and_timestamp_boundaries() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RG05",
        json!(["ranges",0,50,0,["pick",1,[]],["store",[
        {"id":1,"time":100,"tag":3},{"id":2,"time":200,"tag":1},{"id":3,"time":300,"tag":4}]],
        ["pick",1,[2]],["pick",1,[1,2]],["pick",1,[2,1]],["pick",2,[1]],["pick",4,[]],
        ["first",1,90,100],["first",1,100,200],["first",1,100,201],["first",4,200,301],["first",8,1,500]]),
        json!([null, 1, 1, 2, null, 3, 1, null, 2, 3, null]),
    );
    check(rows);
}

#[test]
fn media_enumeration_pages_over_embedded_shared_and_empty_messages() {
    let mut rows = vec![];
    step(
        &mut rows,
        "RG06",
        json!([
            "references",
            "tx",
            [
                "add",
                1,
                "first",
                [[null, "inline"], [70, "shared"], [71, "private"]]
            ],
            ["add", 2, "second", [[70, "shared"]]],
            ["add", 3, "none", []],
            ["add", 4, "last", [[72, "last"]]]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "RG06",
        json!([
            "ranges",
            0,
            804,
            0,
            ["media", null, null, 2],
            ["media", [2, 202], [4, 204], 8],
            ["media", [3, 203], null, 2],
            ["media", [4, 204], null, 2]
        ]),
        json!([[{"804":[70,71]},[70,71],2,{"70":[1,2],"71":[1]},[70,71],2],
            [{},[],3,{},[],3],[{"804":[72]},[72],4,{"72":[4]},[72],4],[{},[],null,{},[],null]]),
    );
    check(rows);
}
