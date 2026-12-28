use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-state_typing", &[input])
        .pop()
        .unwrap()
}
fn manager(steps: Value) -> Value {
    run(json!({"mode": "manager", "steps": steps}))
}
fn chat(rows: Value) -> Value {
    json!(["chat", rows])
}
fn all(spaces: Value) -> Value {
    json!(["all", spaces])
}
fn one(rows: Value) -> Value {
    json!([[100, "global", rows]])
}

#[test]
fn activities_are_published_per_chat_and_globally_with_update_ids() {
    let space = json!([100, "global"]);
    let missing = json!([999, "global"]);
    let typing = json!(["typing"]);
    let trace = manager(json!([
        ["watch", "chat", space],
        ["watchAll", "all"],
        ["add", space, 7, typing],
        ["add", space, 7, typing],
        ["sleep", 1.5],
        ["add", space, 7, typing],
        ["add", space, 7, ["file", 10]],
        ["add", space, 8, ["photo", 5]],
        ["add", space, 8, ["photo", 50]],
        ["remove", space, 7, typing],
        ["remove", space, 7, ["voice"]],
        ["remove", missing, 7, typing],
        ["removeAll", space, 9],
        ["removeAll", space, 8],
        ["removeAll", missing, 7],
        ["dispose", "chat"],
        ["remove", space, 7, ["file", 0]],
        ["dispose", "all"],
        ["add", space, 7, typing],
        ["watchAll", "again"],
        ["watchAll", "second"],
        ["dispose", "again"],
        ["watch", "idle", [101, 5]],
        ["dispose", "idle"],
        ["removeAll", space, 7]
    ]));
    let typed = |id: u32| json!([[7, ["typing"], id]]);
    let published =
        |rows: Value| json!([chat(rows.clone()), all(one(rows.clone())), all(one(rows))]);
    let with_photo = json!([[7, ["typing"], 1], [8, ["photo", 5], 3]]);
    let with_upload = json!([[7, ["typing"], 1], [8, ["photo", 50], 4]]);
    let file_first = json!([[7, ["file", 10], 2], [8, ["photo", 50], 4]]);
    let file_only = json!([[7, ["file", 10], 2]]);
    let re_added = json!([[100, "global", [[7, ["typing"], 5]]]]);
    assert_eq!(
        trace,
        json!([
            [chat(json!([]))],
            [all(one(json!([])))],
            published(typed(0)),
            [all(one(typed(0)))],
            [],
            published(typed(1)),
            published(typed(1)),
            published(with_photo),
            published(with_upload),
            published(file_first.clone()),
            [all(one(file_first))],
            [],
            [all(one(json!([
                [7, ["file", 10], 2],
                [8, ["photo", 50], 4]
            ])))],
            published(file_only),
            [],
            [],
            [all(json!([])), all(json!([]))],
            [],
            [],
            [["again", re_added]],
            [["second", re_added]],
            [],
            [["idle", []]],
            [],
            [["second", []], ["second", []]]
        ])
    );
}

#[test]
fn the_chat_list_of_activities_is_capped_at_ten_authors_and_a_sticker_choice_replaces_typing() {
    let space = json!([100, "voice"]);
    let thread = json!([100, 12]);
    let mut steps: Vec<Value> = (1..=11)
        .map(|author| json!(["add", space, author, ["typing"]]))
        .collect();
    steps.extend([
        json!(["watch", "chat", space]),
        json!(["removeAll", space, 1]),
        json!(["watch", "topic", thread]),
        json!(["add", thread, 7, ["typing"], 3]),
        json!(["add", thread, 7, ["typing"]]),
        json!(["add", thread, 7, ["sticker"]]),
        json!(["remove", thread, 7, ["typing"], 3]),
        json!(["remove", thread, 7, ["sticker"]]),
    ]);
    let trace = manager(json!(steps));
    let typed = |from: u32| -> Value {
        json!((from..from + 10)
            .map(|author| json!([author, ["typing"], author - 1]))
            .collect::<Vec<_>>())
    };
    let mut expected: Vec<Value> = (1..=11).map(|_| json!([])).collect();
    expected.extend([
        json!([["chat", typed(1)]]),
        json!([["chat", typed(2)]]),
        json!([["topic", []]]),
        json!([["topic", [[7, ["typing"], 11]]]]),
        json!([["topic", [[7, ["typing"], 11]]]]),
        json!([
            ["topic", [[7, ["typing"], 11]]],
            ["topic", [[7, ["typing"], 11]]]
        ]),
        json!([["topic", [[7, ["sticker"], 13]]]]),
        json!([["topic", []]]),
    ]);
    assert_eq!(trace, json!(expected));
}

#[test]
fn a_sticker_choice_is_lost_when_typing_was_the_only_activity_and_only_the_global_list_is_watched()
{
    let space = json!([100, "global"]);
    let trace = manager(json!([
        ["watchAll", "all"],
        ["add", space, 7, ["typing"]],
        ["add", space, 7, ["sticker"]],
        ["watch", "chat", space],
        ["remove", space, 7, ["sticker"]]
    ]));
    let typed = one(json!([[7, ["typing"], 0]]));
    assert_eq!(
        trace,
        json!([
            [all(json!([]))],
            [all(typed.clone()), all(typed)],
            [all(json!([])), all(json!([])), all(json!([]))],
            [chat(json!([]))],
            [all(one(json!([])))]
        ])
    );
}

#[test]
fn each_kind_of_activity_expires_after_its_own_timeout_and_acquired_ones_repeat() {
    let space = json!([100, "global"]);
    let emoji = json!(["emoji", "a", 100, 4]);
    let emoji_row = json!([7, ["emoji", "a", 100, 4, null], 0]);
    let speaking_row = json!([8, ["speaking", 5], 1]);
    let typing_row = json!([9, ["typing"], 2]);
    let seeing_row = json!([10, ["seeing", "b"], 3]);
    let trace = manager(json!([
        ["watch", "chat", space],
        ["add", space, 7, emoji],
        ["add", space, 8, ["speaking", 5]],
        ["add", space, 9, ["typing"]],
        ["sleep", 0.5],
        ["add", space, 10, ["seeing", "b"]],
        ["add", space, 7, emoji],
        ["until", 4],
        ["acquire", "speak", space, 11, ["speaking", 1]],
        ["until", 1],
        ["dispose", "speak"],
        ["acquire", "type", space, 11, ["typing"]],
        ["dispose", "type"]
    ]));
    assert_eq!(
        trace,
        json!([
            [chat(json!([]))],
            [chat(json!([emoji_row]))],
            [chat(json!([emoji_row, speaking_row]))],
            [chat(json!([emoji_row, speaking_row, typing_row]))],
            [],
            [chat(json!([
                emoji_row,
                speaking_row,
                typing_row,
                seeing_row
            ]))],
            [],
            [
                chat(json!([speaking_row, typing_row, seeing_row])),
                chat(json!([typing_row, seeing_row])),
                chat(json!([typing_row])),
                chat(json!([]))
            ],
            [chat(json!([[11, ["speaking", 1], 4]]))],
            [chat(json!([[11, ["speaking", 1], 5]]))],
            [chat(json!([]))],
            [chat(json!([[11, ["typing"], 6]]))],
            [chat(json!([]))]
        ])
    );
}

#[test]
fn server_typing_actions_map_to_activities_and_the_rest_are_ignored() {
    let interaction = join(&[
        words(&[0x7d748d04]),
        text("{\"v\":1,\"a\":[{\"i\":0,\"t\":0.5}]}"),
    ]);
    let tap = join(&[words(&[0x25972bcb]), text("a"), words(&[31]), interaction]);
    let progress = |id: u32, value: u32| words(&[id, value]);
    let html = join(&[words(&[0xdacb836a, 0]), text("<p>")]);
    let blocks = words(&[0x1cb5c415, 0]);
    let actions = vec![
        words(&[0xfd5ec8f5]),
        words(&[0x628cbc6f]),
        words(&[0x176f8ba1]),
        words(&[0xa187d66f]),
        words(&[0xdd6a8f48]),
        words(&[0xd52f73f7]),
        progress(0xf351d7ab, 1),
        words(&[0x16bf744e]),
        progress(0xaa0cd9e4, 30),
        progress(0xd1d34a26, 40),
        progress(0xe9763aec, 50),
        words(&[0x88f27fbc]),
        progress(0x243e1c66, 60),
        words(&[0xd92c2285]),
        words(&[0xb05ac6b1]),
        progress(0xdbda9246, 70),
        tap.clone(),
        join(&[words(&[0xb665902e]), text("b")]),
        join(&[
            words(&[0x3630b85a, 1]),
            long(9),
            words(&[0x751f3146]),
            text("x"),
            blocks.clone(),
        ]),
        join(&[
            words(&[0x52564893, 0]),
            long(9),
            words(&[0xbaf39d8b, 0]),
            blocks.clone(),
            blocks.clone(),
            blocks,
        ]),
        join(&[words(&[0xa937c7be, 0]), long(9), html]),
        join(&[words(&[0xfbf902b0]), long(9)]),
    ];
    let mapped = run(json!({"mode": "actions", "peer": 100, "actions": actions}));
    assert_eq!(
        mapped["sorted"],
        json!([0, 1, 2, 3, 3, 4, 5, 6, 7, 8, 9, 10, 11])
    );
    assert_eq!(
        mapped["mapped"],
        json!([
            null,
            null,
            null,
            null,
            [["game"], 8],
            [["voice"], 3],
            [["voice"], 3],
            [["typing"], 0],
            [["file", 30], 2],
            [["photo", 40], 4],
            [["video", 50], 5],
            [["round"], 6],
            [["uploadRound", 60], 7],
            [["speaking", 77], 1],
            [["sticker"], 9],
            null,
            [["emoji", "a", 100, 31, [[0, 0.5]]], 10],
            [["seeing", "b"], 11],
            null,
            null,
            null,
            null
        ])
    );
    let unaddressed = run(json!({"mode": "actions", "peer": null, "actions": [tap]}));
    assert_eq!(unaddressed, json!({"mapped": [null], "sorted": []}));
}

#[test]
fn emoji_interaction_json_keeps_well_formed_taps_and_rounds_times_to_hundredths() {
    let built = run(json!({"mode": "taps", "taps": [[4, 0.375], [1, 2]]}));
    assert_eq!(
        built,
        json!({"v": 1, "a": [{"i": 4, "t": 0.38}, {"i": 1, "t": 2}]})
    );
    let parsed = run(json!({"mode": "json", "strings": [
        "{\"v\":1,\"a\":[{\"i\":0,\"t\":0.25},{\"i\":2,\"t\":1.125},{\"i\":\"x\",\"t\":1},7,{\"t\":1},{\"i\":3,\"t\":3}]}",
        "{\"v\":1,\"a\":[]}",
        "{\"v\":2,\"a\":[]}",
        "{\"a\":[]}",
        "{\"v\":1}",
        "[1]",
        "not json"
    ]}));
    assert_eq!(
        parsed,
        json!([
            [
                [[0, 0.25], [2, 1.125], [3, 3]],
                {"v": 1, "a": [{"i": 0, "t": 0.25}, {"i": 2, "t": 1.13}, {"i": 3, "t": 3}]}
            ],
            [[], {"v": 1, "a": []}],
            null,
            null,
            null,
            null,
            null
        ])
    );
}

#[test]
fn stopping_a_draft_reply_updates_both_copies_and_tells_the_bot_once() {
    let user = |id: i64| join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)]);
    let stop = |id: i64| join(&[words(&[0xfbf902b0]), long(id)]);
    let at = |op: &str, peer: i64, thread: Option<i64>| json!([op, peer, thread]);
    let seed = |peer: i64, thread: Option<i64>, spec: Value| json!(["seed", peer, thread, spec]);
    let result = run(json!({
        "mode": "drafts",
        "users": [200],
        "ids": [500, 501, 502, 503],
        "replies": {"messages.setTyping": [words(&[0x997275b5]), "CHAT_WRITE_FORBIDDEN"]},
        "steps": [
            seed(200, Some(7), json!({"id": 500, "text": "Hello", "flags": [true, true], "entities": true, "peerWide": true})),
            at("stop", 200, Some(7)),
            at("stop", 200, Some(7)),
            seed(200, None, json!({"id": 501, "text": "Bye", "flags": [true, false]})),
            at("stop", 200, None),
            at("stop", 200, None),
            seed(200, None, json!({"id": 502, "text": "Plain", "entities": true})),
            at("stop", 200, None),
            ["apply", 200, null, 999],
            ["apply", 200, null, 502],
            seed(200, Some(8), json!({"id": 503, "text": "Late", "flags": [true, true]})),
            ["confirm", 200, 8, 503],
            ["confirm", 200, 8, 503],
            ["confirm", 200, 8, 999],
            seed(300, None, json!({"id": 501, "text": "Far", "flags": [true, true]})),
            at("stop", 300, None)
        ]
    }));
    let group = json!(["g", true, 1, 3]);
    let marker = |id: i64, can: bool, keep: bool, stopped: bool| {
        json!(["draft", id, can, keep, stopped, [group]])
    };
    let bold = json!(["entities", [[0, 2]]]);
    let row = |id: i64, peer: i64, body: &str, attributes: Value, stopped: bool| {
        json!([id, peer, 100, body, attributes, stopped])
    };
    let finished = |ids: [bool; 4]| json!(ids.map(|x| json!([x, false])));
    let none = [false; 4];
    let first = [true, false, false, false];
    let both = [true, true, false, false];
    let three = [true, true, true, false];
    let hello = row(
        500,
        200,
        "Hello",
        json!([bold, marker(500, true, true, false)]),
        false,
    );
    let halted = row(
        500,
        200,
        "Hello",
        json!([bold, marker(500, false, true, true)]),
        true,
    );
    let bye = row(
        501,
        200,
        "Bye",
        json!([marker(501, true, false, false)]),
        false,
    );
    let plain = row(502, 200, "Plain", json!([bold]), false);
    let late = row(
        503,
        200,
        "Late",
        json!([marker(503, true, true, false)]),
        false,
    );
    let parked = row(
        503,
        200,
        "Late",
        json!([marker(503, false, true, true)]),
        true,
    );
    let far = row(
        501,
        300,
        "Far",
        json!([marker(501, true, true, false)]),
        false,
    );
    let shared =
        |value: &Value, ids: [bool; 4]| json!([[value, finished(ids)], [value, finished(ids)]]);
    let split = |thread: &Value, ids: [bool; 4], wide: [bool; 4]| {
        json!([[thread, finished(ids)], [null, finished(wide)]])
    };
    let gone = Value::Null;
    assert_eq!(
        result["trace"],
        json!([
            shared(&hello, none),
            shared(&halted, first),
            shared(&halted, first),
            shared(&bye, first),
            shared(&gone, both),
            shared(&gone, both),
            shared(&plain, both),
            shared(&plain, both),
            shared(&plain, both),
            shared(&gone, three),
            split(&late, none, three),
            split(&parked, [false, false, false, true], [true; 4]),
            split(&parked, [false, false, false, true], [true; 4]),
            split(&parked, [false, false, false, true], [true; 4]),
            shared(&far, none),
            shared(&far, none)
        ])
    );
    assert_eq!(
        result["payloads"],
        json!([
            join(&[words(&[0x58943ee2, 1]), user(200), words(&[7]), stop(500)]),
            join(&[words(&[0x58943ee2, 0]), user(200), stop(501)])
        ])
    );
}
