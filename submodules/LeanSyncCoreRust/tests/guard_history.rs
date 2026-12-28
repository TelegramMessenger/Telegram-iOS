mod common;

use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

const TOP: u64 = 2_147_483_646;

fn arr(value: &Value) -> &[Value] {
    value
        .as_array()
        .unwrap_or_else(|| panic!("expected array: {value}"))
}

fn nat(value: &Value) -> u64 {
    value.as_u64().unwrap()
}

fn probe(inputs: &[Value]) -> Vec<Value> {
    let encoded: Vec<_> = inputs.iter().map(Value::to_string).collect();
    let args: Vec<_> = encoded.iter().map(String::as_str).collect();
    common::run("Guardhistory", &args)
        .iter()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect()
}

fn op(kind: &str, fields: Value) -> Value {
    json!({(kind): fields})
}

fn main_space() -> Value {
    json!([null, 0])
}

fn thread(id: u64) -> Value {
    json!([id, 0])
}

fn tag(id: u64) -> Value {
    json!([null, id])
}

fn store(ids: &[u64], holes: &[(u64, u64)], anchor: Option<u64>) -> Value {
    json!({"stored":ids,"holes":holes,"synced":anchor})
}

fn defaults(mut input: Value, values: Value) -> Value {
    let fields = input.as_object_mut().unwrap();
    for (key, value) in values.as_object().unwrap() {
        fields.entry(key.clone()).or_insert_with(|| value.clone());
    }
    input
}

fn complete_store(s: Value) -> Value {
    defaults(
        s,
        json!({"stored":[],"holes":[[1,TOP]],"unverified":[],"behind":[],"spaceHoles":[],"marks":[]}),
    )
}

fn fields(actual: &Value, expected: &Value) {
    for (key, expected) in expected.as_object().unwrap() {
        assert_eq!(&actual[key], expected, "{key} in {actual}");
    }
}

fn covered(ranges: &Value, id: u64) -> bool {
    arr(ranges)
        .iter()
        .any(|range| nat(&range[0]) <= id && id <= nat(&range[1]))
}

fn assert_holes(ranges: &Value, present: &[u64], absent: &[u64]) {
    for id in present {
        assert!(covered(ranges, *id), "expected {id} under {ranges}");
    }
    for id in absent {
        assert!(!covered(ranges, *id), "unexpected {id} under {ranges}");
    }
}

fn index(s: Value, moves: Vec<Value>, spaces: Value, query: &[Value]) -> Value {
    op(
        "index",
        json!({"input":{"store":complete_store(s),"moves":moves,"spaces":spaces,"querySpaces":query}}),
    )
}

fn complete_world(input: Value) -> Value {
    let mut input = defaults(
        input,
        json!({"launched":false,"gaps":0,"stores":[],"deleted":[],"viewing":[],"answered":[],"spaces":[],"moves":[],"observeViews":false}),
    );
    for chat in input["chats"].as_array_mut().unwrap() {
        *chat = defaults(chat.take(), json!({"forum":false}));
    }
    for row in input["stores"].as_array_mut().unwrap() {
        row[1] = complete_store(row[1].take());
    }
    for row in input["spaces"].as_array_mut().unwrap() {
        row[1] = defaults(row[1].take(), json!({"tags":[],"custom":[]}));
    }
    input
}

fn history(input: Value, moves: Vec<Value>) -> Value {
    let mut input = complete_world(input);
    input["moves"] = json!(moves);
    op("history", json!({"input":input}))
}

fn step(kind: &str, fields: Value) -> Value {
    op("next", json!({"choice":op(kind, fields)}))
}

fn atom(kind: &str) -> Value {
    op("next", json!({"choice":kind}))
}

fn indexed(kind: &str, i: u64) -> Value {
    step(kind, json!({"i":i}))
}

fn peer_move(kind: &str, peer: u64) -> Value {
    step(kind, json!({"peer":peer}))
}

fn view(kind: &str, peer: u64) -> Value {
    step(kind, json!({"peer":peer,"sp":main_space()}))
}

fn gap(peer: u64, lo: u64, hi: u64, drop: &[u64]) -> Value {
    step("gap", json!({"peer":peer,"lo":lo,"hi":hi,"drop":drop}))
}

fn reset(peer: u64, how: Value) -> Value {
    step("channelReset", json!({"peer":peer,"how":how}))
}

fn owed(peer: u64, more: u64) -> Value {
    step("deliverOwed", json!({"peer":peer,"more":more}))
}

fn message(kind: &str, peer: u64, id: u64) -> Value {
    step(kind, json!({"peer":peer,"id":id}))
}

fn initial() -> Value {
    json!({"chats":[{"peer":1,"server":[1,2,3,5,8],"reconciles":false},
        {"peer":2,"server":[2,4,6],"reconciles":true}],"nextId":10,"launched":true})
}

fn one_chat(peer: u64, server: Vec<u64>, reconciles: bool, next_id: u64, s: Value) -> Value {
    json!({"chats":[{"peer":peer,"server":server,"reconciles":reconciles}],
        "nextId":next_id,"stores":[[peer,s]]})
}

fn chat_store(result: &Value, peer: u64) -> &Value {
    let row = arr(&result["stores"])
        .iter()
        .find(|row| row[0] == peer)
        .unwrap();
    &row[1]
}

fn server_ids(result: &Value, peer: u64) -> &Value {
    &arr(&result["chats"])
        .iter()
        .find(|chat| chat["peer"] == peer)
        .unwrap()["server"]
}

fn space_holes<'a>(s: &'a Value, space: &Value, full: &'a Value) -> &'a Value {
    if space == &main_space() {
        &s["holes"]
    } else {
        arr(&s["spaceHoles"])
            .iter()
            .find(|entry| &entry[0] == space)
            .map_or(full, |e| &e[1])
    }
}

fn memberships(w: &Value, id: u64) -> Vec<Value> {
    let mut result = vec![main_space()];
    let Some(row) = arr(&w["spaces"]).iter().find(|e| e[0] == id) else {
        return result;
    };
    let space = &row[1];
    assert!(
        arr(&space["custom"]).is_empty(),
        "fixtures use ordinary tags and threads"
    );
    let tags = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];
    if let Some(thread) = space["thread"].as_u64() {
        result.push(json!([thread, 0]));
        result.extend(
            arr(&space["tags"])
                .iter()
                .map(nat)
                .filter(|t| tags.contains(t))
                .map(|tag| json!([thread, tag])),
        );
    }
    result.extend(
        arr(&space["tags"])
            .iter()
            .map(nat)
            .filter(|t| tags.contains(t))
            .map(tag),
    );
    result
}

fn agrees(w: &Value) -> bool {
    let full = json!([[1, TOP]]);
    arr(&w["chats"]).iter().all(|chat| {
        let s = chat_store(w, nat(&chat["peer"]));
        let stored = arr(&s["stored"]);
        let server = arr(&chat["server"]);
        server.iter().all(|id| {
            stored.contains(id)
                || memberships(w, nat(id)).into_iter().all(|space| {
                    covered(space_holes(s, &space, &full), nat(id))
                        || stored
                            .iter()
                            .filter(|j| memberships(w, nat(j)).contains(&space))
                            .all(|j| nat(j) < nat(id))
                })
        }) && stored.iter().all(|id| {
            server.contains(id)
                || covered(&s["holes"], nat(id))
                || arr(&s["unverified"]).contains(id)
        })
    })
}

fn accepted(result: &Value) {
    assert!(
        arr(&result["accepted"]).iter().all(|step| step == true),
        "{result}"
    );
}

fn settle(moves: &mut Vec<Value>, viewed: &[u64], limit: u64) {
    let mut candidates = vec![atom("unwant"), atom("unlink"), owed(1, 0), owed(2, 0)];
    for kind in ["want", "validate"] {
        candidates.extend(viewed.iter().map(|peer| view(kind, *peer)));
    }

    for kind in ["deliver", "perform", "answer", "confirmAnswer", "fire"] {
        candidates.push(indexed(kind, 0));
    }
    let choices = candidates
        .into_iter()
        .map(|c| c["next"]["choice"].clone())
        .collect::<Vec<_>>();
    moves.push(op("firstEnabled", json!({"choices":choices,"limit":limit})));
}

fn drain(moves: &mut Vec<Value>, viewed: &[u64]) {
    settle(moves, viewed, 300);
}

fn opened(peer: u64) -> Vec<Value> {
    let mut moves = vec![view("viewOn", peer)];
    drain(&mut moves, &[peer]);
    moves
}

fn record_spaces() -> Value {
    Value::Array(
        (6..=22)
            .filter(|id| !(13..=17).contains(id))
            .map(|id| {
                let mut spaces = vec![thread(5)];
                if [6, 12].contains(&id) {
                    spaces.push(tag(1));
                }
                json!([id, spaces])
            })
            .collect(),
    )
}

fn synced_four() -> Value {
    let mut s = store(&[1, 2, 3, 4], &[], Some(4));
    s["spaceHoles"] = json!([[thread(5), []], [tag(1), []]]);
    s
}

#[test]
fn history_hole_reopening_and_stale_fill_boundaries() {
    let empty = store(&[], &[], None);
    let rehole = |channel, closed, reopened: &[u64]| {
        index(
            empty.clone(),
            vec![op(
                "rehole",
                json!({"sp":main_space(),"channel":channel,"range":[2,9],"closed":closed,"reopened":reopened}),
            )],
            json!([]),
            &[],
        )
    };
    let mut inputs = vec![
        rehole(false, [4, 6], &[]),
        rehole(true, [4, 6], &[]),
        rehole(false, [2, 9], &[5]),
        rehole(false, [4, 6], &[8]),
        rehole(false, [2, 9], &[12]),
        index(json!({}), vec![], json!([]), &[thread(7)]),
        index(
            json!({}),
            vec![op("setHoles", json!({"sp":thread(7),"ranges":[]}))],
            json!([]),
            &[thread(7)],
        ),
        index(store(&[], &[(3, 4)], None), vec![], json!([]), &[tag(1)]),
    ];
    let page_ids: Vec<_> = (30..=40).collect();
    let stale_close = || {
        vec![
            op("page", json!({"ids":page_ids,"closed":[6,TOP]})),
            op("close", json!({"ids":page_ids,"closed":[6,TOP],"newest":5})),
        ]
    };
    let before = store(&[1, 2, 3, 4, 5], &[(6, 41)], Some(43));
    let mut with_second = before.clone();
    with_second["stored"] = json!([1, 2, 3, 4, 5, 42, 43]);
    let mut then_foreign = stale_close();
    then_foreign.push(op("foreign", json!({"id":44})));
    inputs.extend([
        index(with_second, stale_close(), json!([]), &[]),
        index(before.clone(), stale_close(), json!([]), &[]),
        index(before, then_foreign, json!([]), &[]),
        index(
            store(&[1, 2, 3, 4, 5, 50], &[(6, 49)], Some(5)),
            vec![op("close", json!({"ids":[],"closed":[1,49],"newest":50}))],
            json!([]),
            &[],
        ),
    ]);
    let rows = probe(&inputs);
    for (i, expected) in [
        json!([[2, 3], [7, 9]]),
        json!([]),
        json!([[5, 5]]),
        json!([[2, 3], [7, 9]]),
        json!([]),
    ]
    .iter()
    .enumerate()
    {
        let mut holes = arr(&rows[i]["store"]["holes"]).to_vec();
        if [0, 3].contains(&i) {
            holes.sort_by_key(|h| nat(&h[0]));
        }
        assert_eq!(json!(holes), *expected, "rehole {i}");
    }
    assert_eq!(rows[5]["ranges"][0], json!([[1, TOP]]));
    assert_eq!(rows[6]["ranges"][0], json!([]));
    assert_eq!(rows[6]["store"]["holes"], json!([[1, TOP]]));
    assert_eq!(rows[7]["ranges"][0], json!([[1, TOP]]));
    for row in &rows[8..11] {
        assert_holes(&row["store"]["holes"], &[41], &[]);
    }
    assert_eq!(rows[11]["store"]["holes"], json!([]));
}

#[test]
fn history_per_space_fills_resets_and_delivery() {
    let synced = synced_four();
    let sp = record_spaces();
    let queries = [thread(5), tag(1), tag(1024), json!([5, 1])];
    let job = |s, moves| index(s, moves, sp.clone(), &queries);
    let page_in =
        |sp, ids: &[u64], closed| op("pageIn", json!({"sp":sp,"ids":ids,"closed":closed}));
    let too_long = |server: &[u64], count| op("tooLong", json!({"server":server,"count":count}));
    let mut main_holed = synced.clone();
    main_holed["holes"] = json!([[5, TOP]]);
    let mut link = synced.clone();
    link["stored"] = json!([1, 2, 3, 4, 6, 7, 8, 9, 10]);
    let mut marked = link.clone();
    marked["marks"] = json!([[5, 12]]);
    let mut mark_six = synced.clone();
    mark_six["stored"] = json!([1, 2, 3, 4, 6]);
    mark_six["marks"] = json!([[5, 6]]);
    let mut topic = synced.clone();
    topic["stored"] = json!([1, 2, 3, 4, 6]);
    let mut topic_run = topic.clone();
    topic_run["spaceHoles"] = json!([[thread(5), [[7, 9], [10, TOP]]]]);
    let mut topic_empty = topic.clone();
    topic_empty["spaceHoles"] = json!([[thread(5), []]]);
    topic["spaceHoles"] = json!([[thread(5), [[8, 9]]]]);
    let topic_lower = |s| {
        let mut input = job(s, vec![]);
        input["index"]["input"]["thread"] = json!(5);
        input
    };
    let mut batch = store(&[1, 2, 3], &[], Some(3));
    batch["spaceHoles"] = json!([[thread(5), [[4, TOP]]]]);
    let batch_spaces = json!([[4, [thread(5)]], [6, [thread(5)]]]);
    let deliver = |ids: &[u64]| op("deliver", json!({"ids":ids}));
    let mut thread_delivery = synced.clone();
    thread_delivery["spaceHoles"] = json!([[thread(5), [[5, TOP]]]]);
    let mut unseeded = synced.clone();
    unseeded["spaceHoles"] = json!([]);
    let commit = |channel| {
        op(
            "commitIn",
            json!({"sp":thread(5),"channel":channel,
        "ids":[6,7,8,9,10],"gone":[],"page":[6,7,8,9,10],"closed":[6,TOP],"newest":4}),
        )
    };
    let hole_run = |ranges, id| op("holeRunStart", json!({"ranges":ranges,"id":id}));
    let rows = probe(&[
        job(synced.clone(), vec![page_in(thread(5), &[12], [12, TOP])]),
        job(main_holed, vec![page_in(main_space(), &[12], [12, TOP])]),
        job(
            link,
            vec![page_in(thread(5), &[18, 19, 20, 21, 22], [18, 22])],
        ),
        job(
            marked,
            vec![page_in(thread(5), &[18, 19, 20, 21, 22], [18, 22])],
        ),
        job(synced.clone(), vec![too_long(&[1, 2, 3, 4, 6, 9], 2)]),
        job(mark_six, vec![too_long(&[1, 2, 3, 4, 6, 30, 31], 2)]),
        job(synced.clone(), vec![too_long(&[5, 6, 9], 3)]),
        job(synced.clone(), vec![too_long(&[5, 6, 9], 2)]),
        job(
            synced.clone(),
            vec![op("dialogsReset", json!({"top":0,"ids":[]}))],
        ),
        job(synced.clone(), vec![]),
        job(synced.clone(), vec![json!("accountResetNoTop")]),
        hole_run(json!([[5, 9], [10, 20]]), 10),
        hole_run(json!([[5, 9], [11, 20]]), 11),
        hole_run(json!([]), 1),
        topic_lower(topic_run),
        topic_lower(topic_empty),
        job(topic, vec![op("topicReset", json!({"threads":[5]}))]),
        job(thread_delivery, vec![deliver(&[6])]),
        index(
            batch.clone(),
            vec![deliver(&[4, 5, 6])],
            batch_spaces.clone(),
            &queries,
        ),
        index(
            batch,
            vec![deliver(&[4]), deliver(&[5]), deliver(&[6])],
            batch_spaces,
            &queries,
        ),
        job(unseeded.clone(), vec![commit(true)]),
        job(unseeded, vec![commit(false)]),
    ]);
    assert_holes(&rows[0]["store"]["holes"], &[5, 11], &[12]);
    assert_holes(&rows[0]["ranges"][1], &[5, 11], &[]);
    assert_holes(&rows[1]["ranges"][0], &[5, 11], &[12]);
    assert_holes(&rows[1]["ranges"][1], &[5, 11], &[]);
    for (i, start) in [(2, 11), (3, 13)] {
        let earlier: Vec<_> = arr(&rows[i]["ranges"][0])
            .iter()
            .filter(|b| nat(&b[0]) <= 17)
            .collect();
        assert_eq!(json!(earlier), json!([[start, 17]]));
    }
    assert_holes(&rows[4]["ranges"][0], &[5, 8], &[]);
    assert_holes(&rows[4]["ranges"][1], &[5, 8], &[]);
    assert_holes(&rows[4]["ranges"][2], &[1, 8], &[9]);
    assert_holes(&rows[5]["ranges"][0], &[7], &[6]);
    assert!([5, 6, 9]
        .iter()
        .all(|id| arr(&rows[6]["store"]["stored"]).contains(&json!(id))));
    assert!([6, 9]
        .iter()
        .all(|id| arr(&rows[7]["store"]["stored"]).contains(&json!(id))));
    assert!(!arr(&rows[7]["store"]["stored"]).contains(&json!(5)));
    assert_eq!(rows[8]["store"], rows[9]["store"]);
    assert_eq!(rows[10]["store"]["stored"], json!([]));
    assert_holes(&rows[10]["store"]["holes"], &[1, 4, 9], &[]);
    assert_eq!(&rows[11..14], &[json!(5), json!(11), json!(1)]);
    assert_eq!(rows[14]["topicLower"], 7);
    assert_eq!(rows[15]["topicLower"], 7);
    assert_holes(&rows[16]["ranges"][0], &[8, 100], &[7]);
    assert!(arr(&rows[16]["store"]["spaceHoles"])
        .iter()
        .any(|r| r[0] == json!([5, 1])));
    assert_holes(&rows[16]["ranges"][3], &[1], &[]);
    assert_holes(&rows[17]["ranges"][0], &[7], &[5, 6]);
    assert_eq!(rows[18]["ranges"][0], json!([[7, TOP]]));
    assert_holes(&rows[19]["ranges"][0], &[5], &[]);
    for (i, mark) in [(20, 10), (21, 0)] {
        let actual = arr(&rows[i]["store"]["marks"])
            .iter()
            .find(|m| m[0] == 5)
            .map_or(0, |m| nat(&m[1]));
        assert_eq!(actual, mark);
    }
}

#[test]
fn history_world_channel_reset_anchors_and_eligibility() {
    let chan = one_chat(
        1,
        (1..=5).collect(),
        false,
        6,
        store(&[1, 2, 3, 4, 5], &[], Some(5)),
    );
    let fresh = one_chat(
        1,
        (1..=7).collect(),
        false,
        8,
        store(&[1, 2, 3], &[(4, TOP)], None),
    );
    let mut empty = fresh.clone();
    empty["stores"] = json!([]);
    let mut no_anchor = fresh.clone();
    no_anchor["chats"][0]["server"] = json!([1, 2, 3, 4, 5]);
    let how = |kind, top| op(kind, json!({"top":top}));
    let reset_top = |kind, top| reset(1, how(kind, top));
    let missed = || peer_move("missed", 1);
    let kept = vec![missed(), message("foreignWrite", 1, 6)];
    let no_top = vec![gap(1, 1, 5, &[1, 2, 3, 4, 5]), missed()];
    let with = |prefix: &[Value], suffix: Vec<Value>| {
        prefix.iter().cloned().chain(suffix).collect::<Vec<_>>()
    };
    let mut forum = chan.clone();
    forum["stores"][0][1]["spaceHoles"] = json!([[thread(5), []]]);
    forum["stores"][0][1]["marks"] = json!([[5, 4]]);
    let mut unheld = chan.clone();
    unheld["stores"][0][1] = store(&[1, 2, 3, 4], &[(5, TOP)], Some(4));
    let mut confirming = chan.clone();
    confirming["chats"]
        .as_array_mut()
        .unwrap()
        .push(json!({"peer":2,"server":[1],"reconciles":true}));
    let past_too_long = vec![
        missed(),
        missed(),
        missed(),
        missed(),
        step("tooLong", json!({"peer":1,"drop":[]})),
    ];
    let rows = probe(&[
        history(chan.clone(), vec![]),
        history(chan.clone(), vec![reset(1, json!("unlisted"))]),
        history(chan.clone(), vec![reset_top("ahead", 5)]),
        history(chan.clone(), vec![reset_top("past", 5)]),
        history(chan.clone(), vec![reset_top("atAnswer", 5)]),
        history(fresh.clone(), vec![]),
        history(fresh.clone(), vec![reset_top("fresh", 7)]),
        history(empty.clone(), vec![reset_top("fresh", 7)]),
        history(empty, vec![reset_top("ahead", 7)]),
        history(forum.clone(), vec![]),
        history(forum, vec![reset(1, json!("unlisted"))]),
        history(chan.clone(), no_top.clone()),
        history(
            chan.clone(),
            with(&no_top, vec![reset(1, json!("dropAnchor"))]),
        ),
        history(chan.clone(), kept.clone()),
        history(chan.clone(), with(&kept, vec![reset_top("atAnswer", 5)])),
        history(
            chan.clone(),
            with(&kept, vec![reset_top("atAnswer", 5), owed(1, 0)]),
        ),
        history(chan.clone(), with(&kept, vec![reset_top("ahead", 5)])),
        history(
            chan.clone(),
            with(&kept, vec![reset_top("ahead", 5), owed(1, 0)]),
        ),
        history(no_anchor.clone(), vec![]),
        history(no_anchor.clone(), vec![reset_top("past", 5)]),
        history(no_anchor, vec![reset(1, json!("unlisted"))]),
        history(
            chan.clone(),
            vec![
                reset_top("atAnswer", 4),
                reset_top("ahead", 4),
                reset_top("fresh", 4),
                reset(1, json!("dropAnchor")),
                reset_top("past", 4),
            ],
        ),
        history(unheld, vec![reset_top("past", 4)]),
        history(chan.clone(), vec![reset_top("atAnswer", 7)]),
        history(confirming, vec![reset(2, json!("unlisted"))]),
        history(
            fresh,
            vec![reset_top("fresh", 7), message("foreignWrite", 1, 5)],
        ),
        history(
            chan.clone(),
            vec![
                missed(),
                missed(),
                reset_top("ahead", 7),
                message("delete", 1, 7),
                reset(1, json!("unlisted")),
            ],
        ),
        history(
            chan.clone(),
            vec![
                missed(),
                missed(),
                message("delete", 1, 7),
                reset(1, json!("unlisted")),
            ],
        ),
        history(
            chan.clone(),
            vec![
                missed(),
                reset(1, json!("unlisted")),
                message("foreignWrite", 1, 6),
                reset_top("atAnswer", 5),
            ],
        ),
        history(
            chan.clone(),
            with(&past_too_long, vec![reset_top("past", 5)]),
        ),
        history(
            chan.clone(),
            with(&past_too_long, vec![reset(1, json!("unlisted"))]),
        ),
        history(
            chan,
            with(
                &past_too_long,
                vec![reset(1, json!("unlisted")), message("foreignWrite", 1, 6)],
            ),
        ),
    ]);
    let s = |i| chat_store(&rows[i], 1);
    let stored = |i, id| arr(&s(i)["stored"]).contains(&json!(id));
    for i in (0..rows.len()).filter(|i| ![21, 22, 23, 24, 29].contains(i)) {
        accepted(&rows[i]);
        assert!(agrees(&rows[i]), "reset case {i}: {}", rows[i]);
    }
    assert_eq!(rows[1]["gaps"], 1);
    fields(
        s(1),
        &json!({"synced":5,"stored":[1,2,3,4,5],"unverified":[]}),
    );
    assert_holes(&s(1)["holes"], &[1, 2, 3, 4, 5], &[]);
    for (i, marked) in [(2, json!([1, 2, 3, 4, 5])), (3, json!([])), (4, json!([]))] {
        fields(s(i), &json!({"synced":5,"unverified":marked,"behind":[]}));
        assert_holes(
            &s(i)["holes"],
            &[1, 2, 3, 4],
            if i == 3 { &[] } else { &[6] },
        );
    }
    assert_eq!(s(6)["synced"], 7);
    assert!(stored(6, 7));
    assert_holes(&s(6)["holes"], &[1, 2, 3, 4, 5, 6], &[]);
    assert!([1, 2, 3]
        .iter()
        .all(|id| arr(&s(6)["unverified"]).contains(&json!(id))));
    fields(s(7), &json!({"synced":7,"stored":[7],"unverified":[]}));
    assert_eq!(s(8)["unverified"], json!([7]));
    assert_holes(
        space_holes(s(10), &thread(5), &json!([[1, TOP]])),
        &[5],
        &[4],
    );
    assert_eq!(server_ids(&rows[11], 1), &json!([6]));
    assert_eq!(s(11)["behind"], json!([6]));
    fields(
        s(12),
        &json!({"synced":null,"stored":[1,2,3,4,5],"behind":[6]}),
    );
    assert!([1, 2, 3, 4, 5]
        .iter()
        .all(|id| arr(&s(12)["unverified"]).contains(&json!(id))));
    assert_holes(&s(12)["holes"], &[1, 2, 3, 4, 5, 6], &[]);
    fields(s(13), &json!({"synced":6,"behind":[6]}));
    assert!(stored(14, 6));
    assert_eq!(s(14)["synced"], 6);
    assert_holes(&s(14)["holes"], &[5, 6], &[]);
    assert_eq!(s(15)["behind"], json!([]));
    assert_holes(&s(15)["holes"], &[6], &[]);
    assert!(stored(16, 6) && arr(&s(16)["unverified"]).contains(&json!(6)));
    fields(s(16), &json!({"synced":5,"behind":[6]}));
    assert_holes(&s(16)["holes"], &[6], &[]);
    assert_eq!(s(17)["synced"], 6);
    assert_holes(&s(17)["holes"], &[], &[6]);
    assert!(s(19)["synced"].is_null() && s(20)["synced"].is_null());
    assert_eq!(
        rows[21]["accepted"],
        json!([false, false, false, false, true])
    );
    for row in &rows[22..25] {
        assert_eq!(row["accepted"], json!([false]));
    }
    assert!(stored(25, 5));
    assert_eq!(s(25)["synced"], 7);
    assert!(!stored(26, 7));
    assert_eq!(s(26)["synced"], 7);
    assert_holes(&s(26)["holes"], &[6, 7, 8], &[]);
    assert_eq!(s(27)["synced"], 5);
    assert_holes(&s(27)["holes"], &[6, 7], &[]);
    assert!(stored(28, 6));
    assert_eq!(s(28)["synced"], 5);
    assert_holes(&s(28)["holes"], &[6], &[]);
    assert_eq!(s(29)["behind"], json!([]));
    assert!(!stored(29, 6));
    assert_eq!(
        rows[29]["accepted"],
        json!([true, true, true, true, true, false])
    );
    assert!(agrees(&rows[29]));
    assert_eq!(s(31)["synced"], 9);
    assert_holes(&s(31)["holes"], &[6], &[]);
}

#[test]
fn history_world_past_account_reset_preserves_owed_ids() {
    let mut s = store(&[1, 2, 3, 4, 5, 6, 7, 8, 11], &[(9, 10)], Some(8));
    s["behind"] = json!([9, 12]);
    let base = one_chat(2, (1..=12).collect(), true, 13, s);
    let mut not_owed = base.clone();
    not_owed["stores"][0][1]["behind"] = json!([9]);
    let mut none_kept = base.clone();
    none_kept["stores"][0][1] = store(&[1, 2, 3, 4, 5, 6, 7, 8], &[(1, TOP)], Some(8));
    none_kept["stores"][0][1]["behind"] = json!([9, 11, 12]);
    let mut no_top = base.clone();
    no_top["chats"][0]["server"] = json!([1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12]);
    let mut empty = one_chat(2, vec![12], true, 13, json!({"behind":[12]}));
    empty["launched"] = json!(false);
    let reset = || step("resetPast", json!({"peer":2,"top":10}));
    let reset_empty = || peer_move("resetPastNoTop", 2);
    let rows = probe(&[
        history(base.clone(), vec![]),
        history(base.clone(), vec![reset()]),
        history(base.clone(), vec![reset(), owed(2, 0)]),
        history(base.clone(), vec![reset(), owed(2, 0), owed(2, 0)]),
        history(not_owed, vec![reset()]),
        history(none_kept.clone(), vec![]),
        history(none_kept, vec![reset()]),
        history(no_top.clone(), vec![]),
        history(no_top.clone(), vec![reset_empty()]),
        history(no_top, vec![reset_empty(), owed(2, 0), owed(2, 0)]),
        history(base, vec![reset_empty()]),
        history(empty, vec![reset_empty()]),
    ]);
    let s = |i| chat_store(&rows[i], 2);
    let has = |i, id| arr(&s(i)["stored"]).contains(&json!(id));
    for i in (0..rows.len()).filter(|i| ![4, 10].contains(i)) {
        accepted(&rows[i]);
        assert!(agrees(&rows[i]), "past reset case {i}");
    }
    assert!(has(1, 10) && has(1, 11));
    fields(s(1), &json!({"synced":11,"behind":[9,12]}));
    assert_holes(&s(1)["holes"], &[11], &[]);
    assert!(has(2, 9));
    assert_holes(&s(2)["holes"], &[11], &[]);
    assert!(has(3, 12));
    assert_holes(&s(3)["holes"], &[11], &[]);
    assert_eq!(s(3)["synced"], 12);
    assert_eq!(rows[4]["accepted"], json!([false]));
    fields(s(6), &json!({"synced":10,"behind":[9,11,12]}));
    assert_holes(&s(6)["holes"], &[9, 10, 11], &[]);
    fields(s(8), &json!({"synced":11,"behind":[9,12]}));
    assert_holes(&s(8)["holes"], &[1, 11], &[]);
    assert!(has(9, 12));
    assert_holes(&s(9)["holes"], &[11], &[]);
    assert_eq!(rows[10]["accepted"], json!([false]));
    assert_eq!(s(11)["synced"], Value::Null);
}

#[test]
fn history_world_views_and_owed_batches() {
    let world = initial();
    let first_view = opened(1);
    let opened_second = opened(2);
    let mut incident = first_view.clone();
    incident.extend([
        view("viewOff", 1),
        peer_move("newMessage", 1),
        peer_move("missed", 1),
        peer_move("missed", 1),
        message("foreignWrite", 1, 12),
    ]);
    let mut held = incident.clone();
    held.push(peer_move("newMessage", 1));
    let with = |prefix: &[Value], suffix: Vec<Value>| {
        prefix.iter().cloned().chain(suffix).collect::<Vec<_>>()
    };
    let mut nothing = Vec::new();
    drain(&mut nothing, &[]);
    let view_send = vec![
        view("viewOn", 1),
        view("want", 1),
        indexed("deliver", 0),
        indexed("perform", 0),
    ];
    let gapped = with(
        &view_send,
        vec![
            gap(1, 1, 3, &[2]),
            indexed("answer", 0),
            indexed("deliver", 0),
            indexed("perform", 0),
        ],
    );
    let answered_then_gap = with(
        &view_send,
        vec![
            indexed("answer", 0),
            gap(1, 5, 8, &[8]),
            indexed("deliver", 0),
            indexed("perform", 0),
        ],
    );
    let drained = |mut prefix: Vec<Value>, viewed| {
        drain(&mut prefix, viewed);
        prefix
    };
    let ghost = vec![peer_move("newMessage", 2), gap(2, 1, 10, &[4])];
    let ghost_viewed = drained(with(&ghost, vec![view("viewOn", 2)]), &[2]);
    let channel_gap = with(&first_view, vec![gap(1, 1, 4, &[2])]);
    let sorted_ids = |s: &Value, key: &str| {
        let mut ids: Vec<_> = arr(&s[key]).iter().map(nat).collect();
        ids.sort_unstable();
        ids
    };
    let rows = probe(&[
        history(world.clone(), first_view.clone()),
        history(world.clone(), nothing),
        history(world.clone(), ghost),
        history(world.clone(), ghost_viewed),
        history(world.clone(), view_send),
        history(world.clone(), gapped.clone()),
        history(world.clone(), drained(gapped, &[1])),
        history(world.clone(), answered_then_gap.clone()),
        history(world.clone(), drained(answered_then_gap, &[1])),
        history(world.clone(), channel_gap.clone()),
        history(world.clone(), {
            let mut script = channel_gap;
            settle(&mut script, &[1], 600);
            script
        }),
        history(world.clone(), incident.clone()),
        history(world.clone(), held.clone()),
        history(
            world.clone(),
            with(&held, vec![owed(1, 0), owed(1, 0), owed(1, 0)]),
        ),
        history(
            world.clone(),
            with(&incident, vec![message("delete", 1, 11), owed(1, 0)]),
        ),
        history(
            world.clone(),
            with(
                &incident,
                vec![message("delete", 1, 11), owed(1, 0), owed(1, 0)],
            ),
        ),
        history(world.clone(), with(&held, vec![owed(1, 2)])),
        history(
            world.clone(),
            with(
                &incident,
                vec![
                    peer_move("missed", 1),
                    peer_move("missed", 1),
                    message("foreignWrite", 1, 14),
                    owed(1, 1),
                ],
            ),
        ),
        history(
            world.clone(),
            with(&held, vec![message("delete", 1, 12), owed(1, 2)]),
        ),
        history(
            world.clone(),
            with(
                &held,
                vec![
                    message("delete", 1, 11),
                    message("delete", 1, 12),
                    owed(1, 1),
                ],
            ),
        ),
        history(
            world.clone(),
            with(
                &held,
                vec![
                    message("delete", 1, 11),
                    message("delete", 1, 12),
                    owed(1, 1),
                    owed(1, 0),
                ],
            ),
        ),
        history(world.clone(), vec![peer_move("newMessage", 1)]),
        history(world.clone(), with(&first_view, vec![gap(1, 9, 9, &[])])),
        history(world.clone(), opened_second),
        history(
            world.clone(),
            with(
                &first_view,
                vec![
                    view("viewOff", 1),
                    peer_move("newMessage", 1),
                    peer_move("missed", 1),
                    peer_move("missed", 1),
                    peer_move("missed", 1),
                    message("foreignWrite", 1, 13),
                ],
            ),
        ),
        history(
            world.clone(),
            with(
                &first_view,
                vec![
                    view("viewOff", 1),
                    peer_move("newMessage", 1),
                    peer_move("missed", 1),
                    peer_move("missed", 1),
                    peer_move("missed", 1),
                    message("foreignWrite", 1, 13),
                    step("tooLong", json!({"peer":1,"drop":[]})),
                ],
            ),
        ),
        history(
            world,
            with(
                &first_view,
                vec![
                    view("viewOff", 1),
                    peer_move("missed", 1),
                    message("foreignWrite", 1, 10),
                    peer_move("missed", 1),
                    step("tooLong", json!({"peer":1,"drop":[]})),
                ],
            ),
        ),
        op(
            "tooLongHole",
            json!({"anchor":null,"server":[1,2,3,5,8,10,11]}),
        ),
    ]);
    let s = |i| chat_store(&rows[i], 1);
    for i in [
        0, 3, 5, 6, 7, 8, 10, 11, 13, 14, 15, 16, 17, 18, 19, 21, 24, 25, 26,
    ] {
        assert!(rows[i].is_object(), "invalid world {i}");
        assert!(agrees(&rows[i]), "view/batch case {i}: {}", rows[i]);
    }
    assert_eq!(s(0)["holes"], json!([]));
    assert_eq!(sorted_ids(s(0), "stored"), [1, 2, 3, 5, 8]);
    assert_eq!(s(0)["synced"], 8);
    assert_eq!(rows[1]["requests"], 0);
    assert_eq!(chat_store(&rows[2], 2)["stored"], json!([10]));
    assert_eq!(chat_store(&rows[3], 2)["holes"], json!([]));
    assert_eq!(rows[4]["requests"], 1);
    assert_eq!(arr(&s(5)["holes"]).len(), 2);
    assert_eq!(s(6)["holes"], json!([]));
    assert_holes(&s(7)["holes"], &[8], &[]);
    assert_eq!(sorted_ids(s(9), "unverified"), [1, 2, 3]);
    fields(s(10), &json!({"holes":[],"unverified":[]}));
    assert_eq!(sorted_ids(s(10), "stored"), [1, 3, 5, 8]);
    assert_holes(&s(11)["holes"], &[11], &[]);
    assert_eq!(s(12)["behind"], json!([11, 12, 13]));
    assert!(!arr(&s(12)["stored"]).contains(&json!(13)));
    assert_eq!(s(13)["synced"], 13);
    assert_holes(&s(13)["holes"], &[], &[11]);
    assert_eq!(s(14)["synced"], 10);
    assert_holes(&s(14)["holes"], &[11], &[]);
    assert_eq!(s(15)["synced"], 12);
    assert!(!arr(&s(15)["stored"]).contains(&json!(11)));
    fields(s(16), &json!({"synced":13,"behind":[]}));
    assert_holes(&s(16)["holes"], &[], &[11]);
    fields(s(17), &json!({"synced":12,"behind":[13,14]}));
    assert_holes(&s(17)["holes"], &[13], &[]);
    assert_eq!(s(18)["synced"], 13);
    let actual = arr(&s(18)["stored"]);
    assert!(
        actual.contains(&json!(11)) && !actual.contains(&json!(12)) && actual.contains(&json!(13))
    );
    fields(s(19), &json!({"synced":10,"behind":[13]}));
    assert_eq!(s(20)["synced"], 13);
    assert_holes(&s(21)["holes"], &[9], &[10]);
    assert_eq!(s(22)["synced"], 9);
    assert_holes(&s(22)["holes"], &[9], &[]);
    assert!(chat_store(&rows[23], 2)["synced"].is_null());
    fields(s(24), &json!({"synced":10,"behind":[11,12,13]}));
    fields(s(25), &json!({"holes":[[11,12]],"synced":13,"behind":[]}));
    assert_eq!(s(26)["holes"], json!([[9, 9], [10, 10]]));
    assert_eq!(rows[27], json!([1, 10]));
    let mut missing_gap = rows[11].clone();
    missing_gap["stores"][0][1]["holes"] = json!([]);
    assert!(
        !agrees(&missing_gap),
        "a missing below-top hole must violate agreement"
    );
}

fn refine(frame: &Value) -> bool {
    let c = &frame["coarse"];
    let r = &frame["fine"];
    if c["state"] != r["state"] {
        return false;
    }
    let states = |rows: &Value| {
        arr(rows)
            .iter()
            .map(|row| (nat(&row[0]), row[1].clone()))
            .collect::<BTreeMap<_, _>>()
    };
    let owed = |rows: &Value| arr(rows).iter().map(nat).collect::<BTreeSet<_>>();
    if states(&c["channelStates"]) != states(&r["channelStates"])
        || owed(&c["owed"]) != owed(&r["owed"])
    {
        return false;
    }
    let account: BTreeMap<_, _> = arr(&c["messages"])
        .iter()
        .map(|m| (nat(&m[0]), m))
        .collect();
    for row in arr(&r["chats"]) {
        if !arr(&row[1]["dates"])
            .iter()
            .all(|m| m[1] == row[0] && account.get(&nat(&m[0])) == Some(&m))
        {
            return false;
        }
    }
    if !account.values().all(|m| {
        arr(&r["chats"])
            .iter()
            .any(|row| row[0] == m[1] && arr(&row[1]["dates"]).contains(m))
    }) {
        return false;
    }
    let channel: BTreeMap<_, _> = arr(&c["channels"])
        .iter()
        .map(|row| ((nat(&row[0]), nat(&row[1][0])), &row[1]))
        .collect();
    let fine: BTreeMap<_, _> = arr(&r["channels"])
        .iter()
        .flat_map(|row| {
            arr(&row[1]["dates"])
                .iter()
                .map(|m| ((nat(&row[0]), nat(&m[0])), m))
        })
        .collect();
    let kept: BTreeSet<_> = arr(&r["kept"])
        .iter()
        .map(|row| (nat(&row[0]), nat(&row[1])))
        .collect();
    kept.iter()
        .all(|key| fine.contains_key(key) && !channel.contains_key(key))
        && channel
            == fine
                .into_iter()
                .filter(|(key, _)| !kept.contains(key))
                .collect()
}

fn dated_ids_are_stored(frame: &Value) -> bool {
    let r = &frame["fine"];
    ["chats", "channels"].into_iter().all(|kind| {
        arr(&r[kind]).iter().all(|row| {
            let peer = if kind == "chats" {
                row[0].clone()
            } else {
                json!([2, row[0]])
            };
            arr(&row[1]["dates"]).iter().all(|m| {
                arr(&row[1]["history"]["stored"]).contains(&m[0])
                    || arr(&r["gone"]).contains(&json!([peer, m[0]]))
            })
        })
    })
}

fn fine_chat<'a>(frame: &'a Value, kind: &str, key: &Value) -> &'a Value {
    &arr(&frame["fine"][kind])
        .iter()
        .find(|row| &row[0] == key)
        .unwrap()[1]
}

#[test]
fn finer_store_write_guards_keep_dates_and_held_posts() {
    let user = |id| op("user", json!({"id":id}));
    let channel = |id| op("channel", json!({"id":id}));
    let record = |peer, id, date| json!({"peer":peer,"id":id,"date":date});
    let with_edit = |mut record: Value, edit| {
        record["editDate"] = json!(edit);
        record
    };
    let top = |message, listed| json!({"message":message,"listed":listed});
    let dialog = |pts, top| json!({"channel":301,"pts":pts,"top":top});
    let u201 = |id, date| record(user(201), id, date);
    let u202 = |id, date| record(user(202), id, date);
    let c301 = |id, date| record(channel(301), id, date);
    let state = |pts| json!({"pts":pts,"qts":0,"date":1700000000,"seq":1});
    let chstate = |pts, invalidated: Option<u64>| json!({"pts":pts,"invalidated":invalidated});
    let account = |token, missing, pts, msgs, updates| {
        op(
            "account",
            json!({"token":token,"guardMissing":missing,
        "state":state(pts),"messages":msgs,"updates":updates}),
        )
    };
    let channel_write = |token, guard, state, msgs, updates, hole: Option<u64>| {
        op(
            "channel",
            json!({"token":token,"id":301,
        "guard":guard,"state":state,"messages":msgs,"updates":updates,"hole":hole}),
        )
    };
    let reset = |token, pts, tops, dialogs| {
        op(
            "accountReset",
            json!({"token":token,"pts":pts,"tops":tops,"dialogs":dialogs}),
        )
    };
    let writes =
        |fresh, moves: Vec<Value>| op("writes", json!({"input":{"fresh":fresh,"moves":moves}}));
    let account_base = account(
        0,
        false,
        5,
        json!([u201(3, 10), u202(4, 11), u201(5, 12)]),
        json!([]),
    );
    let rejected = account(1, true, 6, json!([u201(6, 13)]), json!([]));
    let unguarded = account(1, false, 6, json!([u201(6, 13)]), json!([]));
    let updated = account(
        2,
        false,
        6,
        json!([]),
        json!([
            op("edit", json!({"message":with_edit(u201(3,10),20)})),
            op("add", json!({"message":u202(6,14)})),
            op("delete", json!({"ids":[5]})),
        ]),
    );
    let posted = channel_write(
        0,
        chstate(1, None),
        chstate(2, None),
        json!([c301(3, 10), c301(7, 11)]),
        json!([]),
        None,
    );
    let too_long = channel_write(
        1,
        chstate(2, None),
        chstate(9, Some(9)),
        json!([c301(5, 12)]),
        json!([]),
        Some(5),
    );
    let redelivered = channel_write(
        2,
        chstate(9, Some(9)),
        chstate(10, Some(9)),
        json!([c301(7, 11)]),
        json!([]),
        None,
    );
    let deleted = channel_write(
        2,
        chstate(9, Some(9)),
        chstate(10, Some(9)),
        json!([]),
        json!([op("delete", json!({"ids":[7]}))]),
        None,
    );
    let past = reset(
        5,
        3,
        json!([top(u201(3, 10), true)]),
        json!([dialog(1, top(c301(3, 10), true))]),
    );
    let unlisted = reset(5, 3, json!([top(u201(9, 10), false)]), json!([]));
    let install = op(
        "firstLaunch",
        json!({"token":0,"state":{"pts":4,"qts":0,"date":0,"seq":0},
        "tops":[top(u201(3,10),true)],"dialogs":[dialog(2,top(c301(5,12),true))]}),
    );
    let moved = account(3, false, 6, json!([u202(3, 30)]), json!([]));
    let elsewhere = account(
        3,
        false,
        6,
        json!([]),
        json!([op("edit", json!({"message":with_edit(u202(5,12),31)}))]),
    );
    let twice = reset(
        6,
        5,
        json!([top(u201(5, 12), true)]),
        json!([
            dialog(2, top(c301(3, 10), true)),
            dialog(4, top(c301(3, 10), true))
        ]),
    );
    let rows = probe(&[
        writes(false, vec![account_base.clone(), rejected, updated]),
        writes(false, vec![posted.clone(), too_long.clone(), redelivered]),
        writes(false, vec![posted.clone(), too_long, deleted]),
        writes(false, vec![account_base.clone(), posted.clone(), past]),
        writes(
            false,
            vec![
                account_base.clone(),
                posted.clone(),
                unlisted,
                op("deliverHistory", json!({"peer":user(201),"ids":[12]})),
            ],
        ),
        writes(true, vec![install]),
        writes(false, vec![account_base.clone(), moved]),
        writes(false, vec![account_base.clone(), elsewhere]),
        writes(false, vec![account_base.clone(), posted, twice]),
        writes(false, vec![account_base, unguarded]),
    ]);
    let u = |frame, id| fine_chat(frame, "chats", &json!([0, id]));
    let c = |frame| fine_chat(frame, "channels", &json!(301));
    let ids = |chat: &Value| {
        arr(&chat["dates"])
            .iter()
            .map(|r| nat(&r[0]))
            .collect::<BTreeSet<_>>()
    };
    let post = |frame: &Value, id| {
        arr(&frame["coarse"]["channels"])
            .iter()
            .any(|row| row[0] == 301 && row[1][0] == id)
    };
    let committed = &rows[0][1];
    let rejected = &rows[0][2];
    let updated = &rows[0][3];
    let posted = &rows[1][1];
    let too_long = &rows[1][2];
    let redelivered = &rows[1][3];
    let deleted = &rows[2][3];
    let both = &rows[3][2];
    let past = &rows[3][3];
    let unlisted = &rows[4][3];
    let after_unlisted = &rows[4][4];
    let installed = &rows[5][1];
    let moved = &rows[6][2];
    let elsewhere = &rows[7][2];
    let twice = &rows[8][3];
    for frame in [
        &rows[0][0],
        committed,
        updated,
        posted,
        too_long,
        redelivered,
        deleted,
        both,
        past,
        unlisted,
        installed,
        moved,
        elsewhere,
        twice,
    ] {
        assert!(refine(frame), "{frame}");
    }
    for frame in [
        committed,
        updated,
        posted,
        too_long,
        redelivered,
        deleted,
        both,
        past,
        installed,
        moved,
        twice,
    ] {
        assert!(dated_ids_are_stored(frame), "{frame}");
    }
    assert_eq!(arr(&committed["coarse"]["messages"]).len(), 3);
    assert_eq!(ids(u(committed, 201)), BTreeSet::from([3, 5]));
    assert_eq!(ids(u(committed, 202)), BTreeSet::from([4]));
    assert_eq!(u(committed, 202)["history"]["holes"], json!([[1, 3]]));
    assert!(arr(&committed["coarse"]["holes"]).is_empty());
    assert!(
        covered(&u(committed, 202)["history"]["holes"], 1) && ids(u(committed, 202)).contains(&4)
    );
    assert_eq!(rejected, committed);
    assert_ne!(
        &rows[9][2], committed,
        "the same write with no guard must change both stores"
    );
    assert!(arr(&u(updated, 201)["dates"]).contains(&json!([3, [0, 201], 10, 20])));
    assert!(!ids(u(updated, 201)).contains(&5));
    assert!(post(posted, 7));
    assert_eq!(too_long["fine"]["kept"], json!([[301, 7]]));
    assert!(!post(too_long, 7) && ids(c(too_long)).contains(&7));
    let expected = probe(&[index(
        c(posted)["history"].clone(),
        vec![
            op("tooLong", json!({"server":[5],"count":1})),
            json!("raise"),
        ],
        json!([]),
        &[],
    )]);
    assert_eq!(c(too_long)["history"], expected[0]["store"]);
    assert!(arr(&c(too_long)["history"]["stored"]).contains(&json!(5)));
    assert_eq!(c(too_long)["history"]["unverified"], json!([3, 7]));
    assert_eq!(redelivered["fine"]["kept"], json!([]));
    assert!(post(redelivered, 7));
    assert_eq!(deleted["fine"]["kept"], json!([]));
    assert!(!ids(c(deleted)).contains(&7));
    assert_eq!(arr(&past["coarse"]["messages"]).len(), 3);
    assert!(post(past, 7));
    assert_eq!(past["fine"]["kept"], json!([]));
    assert_eq!(
        u(unlisted, 201)["history"]["stored"],
        u(both, 201)["history"]["stored"]
    );
    assert!(u(unlisted, 201)["history"]["synced"].is_null());
    assert_holes(&u(unlisted, 201)["history"]["holes"], &[9], &[]);
    assert_holes(&u(after_unlisted, 201)["history"]["holes"], &[9], &[]);
    assert_eq!(u(after_unlisted, 201)["history"]["synced"], 12);
    fields(
        &u(installed, 201)["history"],
        &json!({"synced":3,"holes":[[1,2]]}),
    );
    assert!(!ids(u(moved, 201)).contains(&3) && ids(u(moved, 202)).contains(&3));
    assert!(!ids(u(elsewhere, 201)).contains(&5));
    assert_eq!(twice["fine"]["kept"], json!([[301, 7]]));
    let mut lost_kept = too_long.clone();
    lost_kept["fine"]["kept"] = json!([]);
    assert!(
        !refine(&lost_kept),
        "the coarse store may omit a dated post only when the finer store records it as kept"
    );
}

fn entry(peer: u64, start: u64, finish: u64, reconciles: bool, validates: bool) -> Value {
    json!({"key":{"peer":peer,"thread":null,"space":0},"direction":{"range":{"start":start,"finish":finish}},
        "count":2,"shape":{"aroundInfers":false,"sparseAround":false,"implicit":false,
        "reconciles":reconciles,"validates":validates,"occupied":false}})
}

fn page_record(token: u64, entry: Value, ids: &[u64], next: u64, newest: u64) -> Value {
    let start = nat(&entry["direction"]["range"]["start"]);
    let finish = nat(&entry["direction"]["range"]["finish"]);
    json!({"token":{"n":token},"gaps":0,"entry":entry,"ids":ids,"next":next,"newest":newest,"batch":[],
        "b":{"offsetId":start+1,"addOffset":0,"limit":2,"maxId":start+1,"minId":if finish == 1 {0} else {finish},
        "lo":finish,"hi":start}})
}

fn commit(token: u64, page: &Value, closed: [u64; 2]) -> Value {
    op(
        "commit",
        json!({"token":token,"plan":{"entry":page["entry"],"content":page["token"],"closed":closed,"gone":[]}}),
    )
}

#[test]
fn history_world_page_commits_respect_confirmations_and_gap_epochs() {
    let e2 = entry(2, TOP, 1, true, false);
    let mut wrong = one_chat(2, vec![2, 4, 6], true, 10, store(&[5], &[(1, TOP)], None));
    let mut page = page_record(99, e2.clone(), &[4, 6], 0, 0);
    page["cands"] = json!([5]);
    wrong["answered"] = json!([page]);
    let mut partial = wrong.clone();
    partial["stores"][0][1]["holes"] = json!([[6, TOP]]);
    partial["answered"][0]["token"]["n"] = json!(96);
    let mut whole = partial.clone();
    whole["answered"][0]["cands"] = json!([]);
    let mut stale = one_chat(
        1,
        vec![1, 3, 5, 8],
        false,
        10,
        store(&[5, 8], &[(1, 4)], None),
    );
    stale["gaps"] = json!(1);
    stale["answered"] = json!([page_record(
        98,
        entry(1, 4, 1, false, false),
        &[2, 3],
        10,
        8
    )]);
    let mut stale_top = stale.clone();
    stale_top["stores"][0][1] = store(&[], &[(1, TOP)], None);
    stale_top["answered"] = json!([page_record(
        97,
        entry(1, TOP, 1, false, false),
        &[5, 8],
        10,
        8
    )]);
    let mut deleted = stale_top.clone();
    deleted["gaps"] = json!(0);
    deleted["chats"][0]["server"] = json!([1, 3]);
    deleted["deleted"] = json!([[1, 5], [1, 8]]);
    let mut newest_deleted = deleted.clone();
    newest_deleted["chats"][0]["server"] = json!([1, 3, 5]);
    newest_deleted["deleted"] = json!([[1, 8]]);
    let mut channel_top = deleted.clone();
    channel_top["deleted"] = json!([]);
    channel_top["chats"][0]["server"] = json!([1, 3, 5, 8]);
    let mut confirming = stale.clone();
    confirming["chats"][0]["reconciles"] = json!(true);
    let mut valid = one_chat(
        1,
        vec![1, 3, 5, 8],
        false,
        10,
        store(&[1, 3, 5, 8], &[(1, 1)], None),
    );
    valid["stores"][0][1]["unverified"] = json!([1, 3, 5]);
    valid["viewing"] = json!([[1, main_space()]]);
    let mut answer = page_record(96, entry(1, 5, 2, true, true), &[3, 5], 10, 0);
    answer["gone"] = json!([]);
    answer["found"] = json!([3, 5]);
    valid["answered"] = json!([answer]);
    let mut raced_validation = valid.clone();
    raced_validation["gaps"] = json!(1);
    let answer_with =
        |w: &Value, token, range| history(w.clone(), vec![commit(token, &w["answered"][0], range)]);
    let rows = probe(&[
        history(wrong.clone(), vec![]),
        answer_with(&wrong, 100, [4, TOP]),
        answer_with(&partial, 105, [6, TOP]),
        answer_with(&whole, 106, [4, TOP]),
        history(stale.clone(), vec![]),
        answer_with(&stale, 101, [2, 4]),
        answer_with(&stale_top, 102, [5, TOP]),
        answer_with(&deleted, 104, [5, TOP]),
        answer_with(&newest_deleted, 105, [5, TOP]),
        answer_with(&channel_top, 106, [5, TOP]),
        answer_with(&channel_top, 107, [6, TOP]),
        answer_with(&stale, 108, [3, 4]),
        answer_with(&confirming, 103, [2, 4]),
        answer_with(&valid, 104, [3, 5]),
        answer_with(&raced_validation, 105, [3, 5]),
    ]);
    for i in [0, 1, 4, 5] {
        assert!(agrees(&rows[i]), "commit case {i}");
    }
    fields(
        chat_store(&rows[1], 2),
        &json!({"holes":[[1,TOP]],"stored":[5]}),
    );
    assert_eq!(chat_store(&rows[2], 2)["holes"], json!([[4, 5]]));
    assert_eq!(chat_store(&rows[3], 2)["holes"], json!([]));
    fields(
        chat_store(&rows[5], 1),
        &json!({"holes":[[1,1]],"stored":[5,8,2,3],"unverified":[2,3]}),
    );
    assert_eq!(chat_store(&rows[6], 1)["holes"], json!([[1, TOP]]));
    assert!(chat_store(&rows[7], 1)["synced"].is_null());
    assert_eq!(chat_store(&rows[8], 1)["synced"], 5);
    fields(
        chat_store(&rows[13], 1),
        &json!({"unverified":[1],"holes":[[1,1]]}),
    );
    for (i, token, result) in [
        (2, 105, "applied"),
        (3, 106, "applied"),
        (5, 101, "applied"),
        (6, 102, "raced"),
        (7, 104, "applied"),
        (9, 106, "applied"),
        (10, 107, "guarded"),
        (11, 108, "raced"),
        (12, 103, "raced"),
        (13, 104, "applied"),
        (14, 105, "raced"),
    ] {
        assert_eq!(
            rows[i]["inbox"],
            json!([["committed", token, result]]),
            "commit case {i}"
        );
    }
    assert_ne!(
        chat_store(&rows[2], 2)["holes"],
        chat_store(&rows[3], 2)["holes"],
        "a remaining unconfirmed candidate must change the holes"
    );
}

#[test]
fn history_world_revalidation_selects_only_eligible_messages_in_each_space() {
    let mut unverified = initial();
    unverified["stores"] = json!([[1,{"stored":[1,3,5,8],"holes":[[1,1]],"unverified":[1,3,5]}]]);
    unverified["viewing"] = json!([[1, main_space()]]);
    let mut per_space = unverified.clone();
    per_space["stores"][0][1]["spaceHoles"] = json!([[tag(1024), []], [thread(7), []]]);
    per_space["spaces"] = json!([[5,{"tags":[1024]}],[3,{"thread":7}]]);
    per_space["viewing"] = json!([[1, tag(1024)], [1, thread(7)]]);
    let validation = |world, spaces| {
        op(
            "validation",
            json!({"input":{"world":complete_world(world),"peer":1,"spaces":spaces}}),
        )
    };
    let rows = probe(&[
        validation(unverified, vec![main_space()]),
        validation(per_space, vec![main_space(), tag(1024), thread(7)]),
        op(
            "validated",
            json!({"spaces":[main_space(),tag(1024),thread(7),[7,4],tag(2),[7,1],tag(64),[7,64]]}),
        ),
    ]);
    assert_eq!(
        rows[0]["mainEntry"]["direction"],
        json!({"range":{"start":5,"finish":2}})
    );
    assert_eq!(rows[0]["mainEntry"]["shape"]["validates"], true);
    assert_eq!(rows[1]["ids"], json!([[3, 5], [5], [3]]));
    assert_eq!(rows[1]["ids"][0], rows[1]["mainIds"]);
    assert_eq!(rows[1]["entries"][0], rows[1]["mainEntry"]);
    assert_eq!(rows[1]["entries"][1]["key"]["space"], 1024);
    assert_eq!(
        rows[1]["entries"][1]["direction"],
        json!({"range":{"start":5,"finish":4}})
    );
    assert_eq!(rows[1]["entries"][2]["key"]["thread"], 7);
    assert_eq!(
        rows[1]["entries"][2]["direction"],
        json!({"range":{"start":3,"finish":2}})
    );
    assert_eq!(
        rows[2],
        json!([true, true, true, true, true, true, false, false])
    );
}

#[test]
fn history_index_dialogs_and_delivery_keep_holes_at_or_below_the_anchor() {
    let dialog = |reconciles, new_state, top| {
        op(
            "dialog",
            json!({"reconciles":reconciles,"newState":new_state,"top":top}),
        )
    };
    let deliver = |ids: &[u64]| op("inOrder", json!({"ids":ids}));
    let above = store(
        &[1, 2, 3, 4, 5, 6, 7, 8, 9, 14],
        &[(10, 11), (14, 14)],
        Some(13),
    );
    let around = store(
        &[1, 2, 3, 4, 5, 6, 7, 8, 9],
        &[(10, 11), (14, TOP)],
        Some(13),
    );
    let ghosts = store(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10], &[(1, TOP)], Some(10));
    let anchored = |ids: &[u64], anchor| {
        let mut s = store(ids, &[], anchor);
        s["spaceHoles"] = json!([[tag(1), []]]);
        s
    };
    let empty = store(&[], &[(1, TOP)], None);
    let job = |s, moves| index(s, moves, json!([]), &[]);
    let page: Vec<_> = (30..=40).collect();
    let rows = probe(&[
        job(above.clone(), vec![deliver(&[10])]),
        job(above, vec![dialog(false, false, 10)]),
        job(around, vec![deliver(&[10, 11, 15])]),
        job(empty.clone(), vec![deliver(&[14, 15, 16])]),
        job(
            ghosts,
            vec![
                dialog(false, true, 5),
                json!("raise"),
                op("deliver", json!({"ids":[11]})),
                json!("raise"),
            ],
        ),
        index(
            anchored(&[1, 2, 3, 4], Some(4)),
            vec![dialog(false, true, 9), json!("raise")],
            json!([[7, [tag(1)]]]),
            &[tag(1)],
        ),
        job(
            anchored(&[1, 2, 3, 4], Some(4)),
            vec![dialog(false, false, 9)],
        ),
        job(empty.clone(), vec![dialog(false, false, 9)]),
        job(empty.clone(), vec![dialog(false, true, 9)]),
        job(empty, vec![dialog(true, false, 9)]),
        job(store(&[12], &[(1, TOP)], None), vec![dialog(true, true, 9)]),
        index(
            store(&[1, 2, 3, 4, 5, 42, 43], &[(6, 41)], Some(43)),
            vec![op(
                "commitIn",
                json!({"sp":main_space(),"channel":true,"ids":page,"gone":[],"page":page,"closed":[6,TOP],"newest":5}),
            )],
            json!([]),
            &[tag(1)],
        ),
    ]);
    let s = |i: usize| &rows[i]["store"];
    assert_holes(&s(0)["holes"], &[11, 14], &[]);
    assert_holes(&s(1)["holes"], &[14], &[]);
    fields(s(2), &json!({"holes":[[10,11]],"synced":15}));
    fields(s(3), &json!({"holes":[[1,15]],"synced":16}));
    assert_holes(&s(4)["holes"], &[6, 7, 8, 9, 10], &[]);
    assert_eq!(s(5)["synced"], 9);
    assert_holes(&s(5)["holes"], &[5, 6, 7, 8], &[1, 4, 9]);
    assert_holes(&rows[5]["ranges"][0], &[5, 8], &[3]);
    assert_eq!(s(6)["synced"], 4);
    assert!(s(7)["synced"].is_null());
    assert_eq!(s(8)["synced"], 9);
    assert_eq!(s(9)["synced"], 9);
    assert!(s(10)["synced"].is_null());
    assert_holes(&rows[11]["ranges"][0], &[41], &[42]);
}

#[test]
fn history_world_retag_clear_and_sent_in_place() {
    let mut pin = initial();
    pin["launched"] = json!(false);
    pin["chats"][1] = json!({"peer":2,"server":[4],"reconciles":false});
    pin["stores"] =
        json!([[1,{"stored":[1,2,3,8],"holes":[[4,7]],"synced":3,"spaceHoles":[[tag(1),[]]]}]]);
    pin["spaces"] = json!([[5,{"tags":[1]}]]);
    let retag = |peer, id, tags: &[u64]| {
        step(
            "retag",
            json!({"peer":peer,"id":id,"e":{"tags":tags,"custom":[]}}),
        )
    };
    let clear_to = |top| step("clearedTo", json!({"peer":1,"top":top}));
    let clear = |th: Option<u64>| step("clear", json!({"peer":1,"th":th}));
    let deleted = |ids: &[u64]| {
        ids.iter()
            .map(|id| message("delete", 1, *id))
            .collect::<Vec<_>>()
    };
    let start = one_chat(1, vec![4, 6], false, 7, store(&[6], &[(1, 5)], None));
    let start_at = |id| step("historyStart", json!({"peer":1,"th":null,"id":id}));
    let mut sent = one_chat(1, vec![1, 2, 3], false, 4, store(&[1, 2, 3], &[], Some(3)));
    sent["chats"].as_array_mut().unwrap().extend([
        json!({"peer":2,"server":[],"reconciles":false}),
        json!({"peer":3,"server":[],"reconciles":true}),
    ]);
    let replaced = |mut moves: Vec<_>, next| {
        moves.push(next);
        moves
    };
    let rows = probe(&[
        history(pin.clone(), vec![]),
        history(pin.clone(), vec![retag(1, 8, &[1])]),
        history(pin.clone(), vec![retag(1, 8, &[1]), retag(1, 8, &[])]),
        history(pin.clone(), vec![retag(1, 5, &[]), retag(2, 8, &[1])]),
        history(pin.clone(), vec![clear_to(8)]),
        history(pin.clone(), replaced(deleted(&[1, 2, 3, 5]), clear_to(7))),
        history(
            pin.clone(),
            replaced(deleted(&[1, 2, 3, 5, 8]), clear_to(8)),
        ),
        history(pin.clone(), vec![clear(None)]),
        history(pin.clone(), replaced(deleted(&[1, 2, 3, 8]), clear(None))),
        history(pin, vec![clear(Some(0))]),
        history(start.clone(), vec![]),
        history(start.clone(), vec![start_at(4)]),
        history(start, vec![start_at(5)]),
        history(sent.clone(), vec![]),
        history(sent.clone(), vec![peer_move("sentInPlace", 1)]),
        history(
            sent.clone(),
            vec![peer_move("missed", 1), peer_move("sentInPlace", 1)],
        ),
        history(sent.clone(), vec![peer_move("sentInPlace", 2)]),
        history(sent, vec![peer_move("sentInPlace", 3)]),
    ]);
    let s = |i| chat_store(&rows[i], 1);
    for i in [0, 1, 2, 6, 8, 10, 11, 13, 14, 17] {
        accepted(&rows[i]);
        assert!(agrees(&rows[i]), "retag/clear/send case {i}");
    }
    let full = json!([[1, TOP]]);
    assert_holes(space_holes(s(1), &tag(1), &full), &[5], &[]);
    assert_eq!(
        space_holes(s(1), &tag(1), &full),
        space_holes(s(2), &tag(1), &full)
    );
    assert_eq!(rows[3]["accepted"], json!([false, false]));
    assert_eq!(rows[4]["accepted"], json!([false]));
    assert_eq!(rows[5]["accepted"], json!([true, true, true, true, false]));
    assert_eq!(s(6)["synced"], 8);
    assert!(arr(&s(6)["holes"])
        .iter()
        .all(|h| nat(&h[0]) > 8 || nat(&h[1]) < nat(&h[0])));
    assert_eq!(rows[7]["accepted"], json!([false]));
    assert_eq!(s(8)["synced"], 3);
    assert_eq!(rows[9]["accepted"], json!([false]));
    assert_eq!(s(11)["holes"], json!([[4, 5]]));
    assert_eq!(rows[12]["accepted"], json!([false]));
    fields(s(14), &json!({"stored":[1,2,3,4],"holes":[],"synced":4}));
    assert_eq!(server_ids(&rows[14], 1), &json!([1, 2, 3, 4]));
    assert_eq!(rows[15]["accepted"], json!([true, false]));
    assert_eq!(rows[16]["accepted"], json!([false]));
    fields(
        chat_store(&rows[17], 3),
        &json!({"stored":[4],"holes":[[1,TOP]]}),
    );
}

#[test]
fn history_world_dialog_and_batch_writes_respect_existing_anchors() {
    let world = initial();
    let dialog = |peer, new_state| step("dialogTop", json!({"peer":peer,"newState":new_state}));
    let with = |prefix: &[Value], suffix: Vec<Value>| {
        prefix.iter().cloned().chain(suffix).collect::<Vec<_>>()
    };
    let empty = |reconciles| {
        let mut w = one_chat(1, vec![], reconciles, 1, json!({}));
        w["launched"] = json!(true);
        w
    };
    let empty_moves = vec![
        peer_move("newMessage", 1),
        peer_move("newMessage", 1),
        peer_move("newMessage", 1),
        peer_move("missed", 1),
        peer_move("missed", 1),
        dialog(1, true),
    ];
    let anchor_above = vec![
        peer_move("missed", 1),
        peer_move("missed", 1),
        peer_move("missed", 1),
        dialog(1, true),
        message("delete", 1, 12),
    ];
    let reset = reset(1, op("atAnswer", json!({"top":8})));
    let prefill = |missed: usize| {
        let mut moves = vec![peer_move("missed", 1); missed];
        moves.extend([
            view("viewOn", 1),
            view("want", 1),
            indexed("deliver", 0),
            indexed("perform", 0),
            indexed("answer", 0),
            indexed("deliver", 0),
            indexed("perform", 0),
            view("viewOff", 1),
        ]);
        moves
    };
    let after_top = with(
        &prefill(4),
        vec![message("delete", 1, 12), message("delete", 1, 13)],
    );
    let below = with(
        &prefill(5),
        vec![
            message("delete", 1, 13),
            message("delete", 1, 14),
            owed(1, 1),
        ],
    );
    let passed = with(&after_top, vec![owed(1, 0)]);
    let other_write = vec![
        peer_move("newMessage", 1),
        peer_move("missed", 1),
        message("foreignWrite", 1, 15),
    ];
    let after_pass = with(&passed, other_write);
    let kept_below = vec![
        view("viewOn", 1),
        view("want", 1),
        indexed("deliver", 0),
        indexed("perform", 0),
        indexed("answer", 0),
        peer_move("missed", 1),
        peer_move("missed", 1),
        message("foreignWrite", 1, 11),
        indexed("deliver", 0),
        indexed("perform", 0),
    ];
    let mut drained = kept_below.clone();
    settle(&mut drained, &[1], 600);
    let rows = probe(&[
        history(empty(false), empty_moves.clone()),
        history(empty(true), empty_moves),
        history(
            world.clone(),
            vec![message("foreignWrite", 1, 3), dialog(1, true)],
        ),
        history(
            world.clone(),
            with(
                &opened(2),
                vec![
                    view("viewOff", 2),
                    gap(2, 5, 6, &[6]),
                    step("tooLong", json!({"peer":2,"drop":[]})),
                ],
            ),
        ),
        history(world.clone(), anchor_above.clone()),
        history(world.clone(), with(&anchor_above, vec![reset.clone()])),
        history(
            world.clone(),
            with(&anchor_above, vec![reset, message("foreignWrite", 1, 11)]),
        ),
        history(
            world.clone(),
            vec![
                peer_move("newMessage", 2),
                peer_move("missed", 2),
                peer_move("missed", 2),
                dialog(2, false),
                gap(2, 12, 12, &[12]),
                peer_move("newMessage", 2),
            ],
        ),
        history(world.clone(), kept_below),
        history(world.clone(), drained),
        history(world.clone(), passed),
        history(world.clone(), after_pass.clone()),
        history(world.clone(), with(&after_pass, vec![owed(1, 0)])),
        history(
            world.clone(),
            with(&after_top, vec![peer_move("newMessage", 1), owed(1, 4)]),
        ),
        history(world.clone(), below.clone()),
        history(
            world.clone(),
            with(
                &below,
                vec![
                    peer_move("newMessage", 1),
                    peer_move("missed", 1),
                    message("foreignWrite", 1, 16),
                ],
            ),
        ),
        history(
            world,
            with(
                &opened(1),
                vec![step("newMessages", json!({"peer":1,"more":2}))],
            ),
        ),
    ]);
    let s = |i| chat_store(&rows[i], 1);
    let contains = |s: &Value, id| arr(&s["stored"]).contains(&json!(id));
    for i in [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16] {
        assert!(agrees(&rows[i]), "dialog and batch case {i}: {}", rows[i]);
    }
    for i in [0, 1] {
        assert_holes(&s(i)["holes"], &[4], &[]);
        assert!(contains(s(i), 5));
    }
    assert_eq!(s(2)["synced"], 8);
    assert_holes(&s(2)["holes"], &[5, 7], &[]);
    assert_eq!(chat_store(&rows[3], 2)["synced"], 4);
    assert!(!contains(chat_store(&rows[3], 2), 6));
    fields(s(4), &json!({"synced":12,"behind":[10,11,12]}));
    assert_eq!(s(5)["synced"], 8);
    assert_holes(&s(5)["holes"], &[], &[10]);
    assert_holes(&s(6)["holes"], &[10], &[]);
    let gap_then_push = chat_store(&rows[7], 2);
    assert_holes(&gap_then_push["holes"], &[12], &[]);
    assert!(contains(gap_then_push, 12) && contains(gap_then_push, 13));
    assert_holes(&s(8)["holes"], &[10], &[]);
    assert!(arr(&s(9)["holes"])
        .iter()
        .all(|h| nat(&h[1]) < 10 || nat(&h[0]) > 11));
    assert_eq!(s(10)["synced"], 13);
    assert!(contains(s(10), 10) && !contains(s(10), 11));
    assert_holes(&s(10)["holes"], &[11], &[]);
    assert!([10, 11, 15].into_iter().all(|id| contains(s(12), id)));
    assert_eq!(s(13)["synced"], 14);
    assert!([10, 11, 14].into_iter().all(|id| contains(s(13), id)));
    assert_holes(&s(13)["holes"], &[11], &[]);
    assert_eq!(s(14)["synced"], 14);
    assert!(contains(s(14), 10) && contains(s(14), 11));
    assert_holes(&s(14)["holes"], &[12], &[]);
    assert_holes(&s(15)["holes"], &[12], &[]);
    assert_eq!(s(16)["synced"], 12);
    assert!([10, 11, 12].into_iter().all(|id| contains(s(16), id)));
}

fn shown_history_agrees(w: &Value) -> bool {
    arr(&w["shown"]).iter().all(|row| {
        let peer = nat(&row[0][0]);
        let space = &row[0][1];
        let shown = arr(&row[1]);
        let mut ids = shown.iter().map(nat);
        let Some(first) = ids.next() else { return true };
        let (lo, hi) = ids.fold((first, first), |(lo, hi), id| (lo.min(id), hi.max(id)));
        let stored = arr(&chat_store(w, peer)["stored"]);
        shown
            .iter()
            .all(|id| stored.contains(id) && memberships(w, nat(id)).contains(space))
            && arr(server_ids(w, peer)).iter().all(|id| {
                nat(id) <= lo
                    || nat(id) >= hi
                    || !memberships(w, nat(id)).contains(space)
                    || shown.contains(id)
            })
    })
}

#[test]
fn history_open_view_holds_back_ids_across_missing_messages() {
    let mut w = initial();
    w["observeViews"] = json!(true);
    let with = |prefix: &[Value], suffix: Vec<Value>| {
        prefix.iter().cloned().chain(suffix).collect::<Vec<_>>()
    };
    let mut opened = opened(1);
    opened.push(json!("beginViews"));
    let incident = with(
        &opened,
        vec![
            peer_move("newMessage", 1),
            peer_move("missed", 1),
            peer_move("missed", 1),
            message("foreignWrite", 1, 12),
        ],
    );
    let held_below = vec![
        view("viewOn", 1),
        json!("beginViews"),
        peer_move("newMessage", 1),
        peer_move("newMessage", 1),
        message("foreignWrite", 1, 5),
    ];
    let kept = with(&opened, vec![peer_move("newMessage", 1), gap(1, 2, 6, &[])]);
    let reopen = || vec![view("viewOff", 1), view("viewOn", 1)];
    let rows = probe(&[
        history(w.clone(), incident.clone()),
        history(w.clone(), with(&incident, reopen())),
        history(w.clone(), held_below),
        history(w.clone(), kept.clone()),
        history(w, with(&kept, reopen())),
    ]);
    for (i, expected) in [
        vec![1, 2, 3, 5, 8, 10],
        vec![12],
        vec![10, 11],
        vec![1, 2, 3, 5, 8, 10],
        vec![8, 10],
    ]
    .iter()
    .enumerate()
    {
        assert_eq!(rows[i]["shown"], json!([[[1, main_space()], expected]]));
    }
    assert!(shown_history_agrees(&rows[0]));
    assert!(shown_history_agrees(&rows[2]));
    assert!(arr(&chat_store(&rows[2], 1)["stored"]).contains(&json!(5)));
    assert_holes(&chat_store(&rows[3], 1)["holes"], &[3], &[]);
    let mut incorrect = rows[0].clone();
    incorrect["shown"][0][1]
        .as_array_mut()
        .unwrap()
        .push(json!(12));
    assert!(
        !shown_history_agrees(&incorrect),
        "showing 12 would omit the server's 11 between shown IDs"
    );
}
