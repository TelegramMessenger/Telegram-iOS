use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const TAGS: &str = "messages.getSavedReactionTags";
const TITLE: &str = "messages.updateSavedReactionTag";
const FAVE: &str = "messages.faveSticker";
const CLEAR: &str = "messages.clearRecentReactions";
const QUICK: &str = "messages.setDefaultReaction";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_engine", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn document(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 2),
        text(""),
        words(&[7]),
        text("image/webp"),
        long(10),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn packs(namespace: i32, ids: &[i64]) -> Value {
    json!(ids
        .iter()
        .map(|id| [namespace as i64, *id])
        .collect::<Vec<_>>())
}
fn pack_rows(rows: &[(i64, i64)]) -> Value {
    json!(rows
        .iter()
        .map(|(id, item)| json!([id, [item]]))
        .collect::<Vec<_>>())
}

#[test]
fn reordering_keeps_unlisted_packs_first_and_queues_a_sync() {
    let output = run(
        json!({}),
        vec![
            json!({"op":"install","namespace":0,"ids":packs(0, &[1,2,3,4])}),
            json!({"op":"reorder","namespace":0,"ids":packs(0, &[3,1,9])}),
            json!({"op":"packs","namespace":0}),
            json!({"op":"operation","kind":0}),
        ],
    );
    let expected = vec![
        json!(true),
        pack_rows(&[(2, 20), (4, 40), (3, 30), (1, 10)]),
        json!([[1, 2, 3, 4], [], false]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn adding_and_removing_packs_updates_each_kind_and_its_operation() {
    let add = |namespace: i64, id: i64, items: &[i64], position: Value| json!({"op":"add","id":[namespace, id],"items":items,"position":position});
    let list = |namespace: i64| json!({"op":"packs","namespace":namespace});
    let operation = |kind: i64| json!({"op":"operation","kind":kind});
    let output = run(
        json!({}),
        vec![
            json!({"op":"install","namespace":1,"ids":packs(1, &[1,2])}),
            add(1, 3, &[31], json!(1)),
            list(1),
            operation(1),
            add(1, 2, &[99], Value::Null),
            list(1),
            add(1, 4, &[41, 42], json!(10)),
            list(1),
            add(8, 5, &[], Value::Null),
            list(8),
            operation(2),
            add(3, 6, &[61], Value::Null),
            list(3),
            json!({"op":"remove","id":[1, 2],"archive":true}),
            operation(1),
            list(1),
            json!({"op":"remove","ids":[[8, 5]],"archive":false}),
            operation(2),
            json!({"op":"remove","id":[8, 77],"archive":false}),
            json!({"op":"remove","id":[3, 6],"archive":false}),
            json!({"op":"remove","ids":[],"archive":false}),
        ],
    );
    let expected = vec![
        json!(true),
        json!([[1, [10]], [3, [31]], [2, [20]]]),
        json!([[1, 2], [], false]),
        json!(true),
        json!([[2, [20]], [1, [10]], [3, [31]]]),
        json!(true),
        json!([[4, [41, 42]], [2, [20]], [1, [10]], [3, [31]]]),
        json!(true),
        json!([[5, []]]),
        json!([[], [], false]),
        json!(true),
        json!([]),
        json!([1, [20]]),
        json!([[1, 2], [2], false]),
        json!([[4, [41, 42]], [1, [10]], [3, [31]]]),
        json!([0, []]),
        json!([[], [], false]),
        Value::Null,
        Value::Null,
        Value::Null,
    ];
    assert_eq!(output, expected);
}

#[test]
fn marking_featured_packs_seen_queues_only_the_unread_ones() {
    let output = run(
        json!({}),
        vec![
            json!({"op":"featured","items":[[1,true],[2,false],[3,true],[4,true]]}),
            json!({"op":"seen","ids":[[0,2]]}),
            json!({"op":"seen","ids":[[0,1],[0,2],[0,3],[0,9]]}),
            json!({"op":"seen","ids":[[0,4]]}),
        ],
    );
    let expected = vec![
        json!([[[1, true], [2, false], [3, true], [4, true]], []]),
        json!([[[1, false], [2, false], [3, false], [4, true]], [[1, 3]]]),
        json!([
            [[1, false], [2, false], [3, false], [4, false]],
            [[1, 3, 4]]
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn inline_stickers_are_fetched_only_when_missing_and_in_hundreds() {
    let one = vector(&[document(3)]);
    let many: Vec<i64> = (100..201).collect();
    let replies = json!({(DOCUMENTS):[one, "BAD", vector(&[document(100)]), vector(&[])]});
    let resolve = |ids: &[i64]| json!({"op":"resolve","ids":ids,"local":false});
    let output = run(
        replies,
        vec![
            resolve(&[]),
            json!({"op":"resolve","ids":[],"local":true}),
            json!({"op":"storeMedia","ids":[1,2]}),
            resolve(&[1, 2]),
            resolve(&[1, 3]),
            json!({"op":"storedMedia","ids":[3]}),
            resolve(&[2, 4]),
            json!({"op":"resolve","ids":[1,3,5],"local":true}),
            json!({"op":"requests","method":DOCUMENTS}),
            resolve(&many),
            json!({"op":"requests","method":DOCUMENTS,"sizes":true}),
        ],
    );
    let ask = |id: i64| [words(&[0xd9ab0f54]), vector(&[long(id)])].concat();
    let expected = vec![
        json!([]),
        json!([]),
        json!([1, 2]),
        json!([1, 3]),
        json!([true]),
        json!([2]),
        json!([1, 3]),
        json!([ask(3), ask(4)]),
        json!([100]),
        json!([20, 20, 20, 812]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn saved_message_tags_are_read_with_their_files_and_refreshed_once_per_chat() {
    let replies = json!({
        (TAGS):[words(&[0x889b59ef]), words(&[0x889b59ef]), words(&[0x889b59ef])],
        (TITLE):[yes(), "TITLE_REFUSED"]
    });
    let output = run(
        replies,
        vec![
            json!({"op":"readTags"}),
            json!({"op":"storeMedia","ids":[70]}),
            json!({"op":"tags","tags":[[{"emoji":"👍"},"Good",2],[{"custom":70},null,1],[{"custom":71},"Gone",4]]}),
            json!({"op":"readTags"}),
            json!({"op":"refreshTags"}),
            json!({"op":"refreshTags"}),
            json!({"op":"refreshTags","subPeer":61}),
            json!({"op":"users","ids":[62]}),
            json!({"op":"refreshTags","subPeer":62}),
            json!({"op":"requests","method":TAGS}),
            json!({"op":"tagTitle","reaction":{"emoji":"👍"},"title":"New"}),
            json!({"op":"tagTitle","reaction":{"custom":70},"title":null}),
            json!({"op":"requests","method":TITLE}),
            json!({"op":"readTags"}),
        ],
    );
    let tags = json!([["👍", "Good", 2], [70, null, 1], [71, "Gone", 4]]);
    assert_eq!(output[0], json!([null, [], []]));
    assert_eq!(output[1], json!([[5, tags.clone()], tags, [70]]));
    assert_eq!(
        output[2..6],
        [json!(true), json!(true), json!(true), json!(true)]
    );
    let first = [words(&[0x3637e05b, 0]), long(0)].concat();
    let peer = [
        words(&[0x3637e05b, 1, 0xdde8a54c]),
        long(62),
        long(1062),
        long(0),
    ]
    .concat();
    assert_eq!(output[6], json!([first, peer]));
    assert_eq!(output[7..9], [json!(true), json!(true)]);
    let reaction = |emoji: &str| [words(&[0x1b2286b8]), text(emoji)].concat();
    let renamed = [words(&[0x60297dec, 1]), reaction("👍"), text("New")].concat();
    let cleared = [words(&[0x60297dec, 0, 0x8935fc73]), long(70)].concat();
    assert_eq!(output[9], json!([renamed, cleared]));
    assert_eq!(output.len(), 11);
}

#[test]
fn saving_a_sticker_reports_the_limit_and_queues_the_change() {
    let save = |id: i64, saved: Value| json!({"op":"save","id":id,"saved":saved});
    let output = run(
        json!({(FAVE):[yes()]}),
        vec![
            json!({"op":"isSaved","id":1}),
            json!({"op":"save","id":2,"plain":true}),
            json!({"op":"isSaved","id":2}),
            save(1, Value::Null),
            json!({"op":"isSaved","id":1}),
            save(1, json!(false)),
            json!({"op":"isSaved","id":1}),
            json!({"op":"savedSeed","ids":[11,12,13,14,15]}),
            save(16, json!(true)),
            save(12, Value::Null),
            json!({"op":"isSaved","id":15}),
            json!({"op":"isSaved","id":11}),
            json!({"op":"gifSeed","id":30}),
            json!({"op":"isSaved","id":30}),
            json!({"op":"savedLog"}),
        ],
    );
    let expected = vec![
        json!([false, false]),
        json!([[["generic", false]], true]),
        json!([false, false]),
        json!([[["generic", true]], true]),
        json!([true, false]),
        json!([["generic"], true]),
        json!([false, false]),
        json!([[[5, 5]], true]),
        json!([[[[5, 5], true]], true]),
        json!([false, false]),
        json!([true, false]),
        json!([false, true]),
        json!([
            [
                ["add", 1, 3],
                "sync",
                ["remove", 1, 3],
                "sync",
                ["add", 16, 18],
                "sync",
                ["add", 12, 14],
                "sync"
            ],
            []
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn recently_used_lists_are_edited_and_cleared() {
    let recent = |id: i64, add: bool| json!({"op":"recent","id":id,"add":add});
    let list = |count: i64| json!({"op":"recentList","count":count});
    let output = run(
        json!({(CLEAR):[yes(), "CLEAR_REFUSED"]}),
        vec![
            recent(1, true),
            list(1),
            recent(2, true),
            list(2),
            recent(1, false),
            list(1),
            json!({"op":"seedEmojiRecent"}),
            json!({"op":"listCounts"}),
            json!({"op":"clear","kind":"emoji"}),
            json!({"op":"listCounts"}),
            json!({"op":"clear","kind":"stickers"}),
            json!({"op":"listCounts"}),
            json!({"op":"clear","kind":"reactions"}),
            json!({"op":"clear","kind":"reactions"}),
            json!({"op":"listCounts"}),
            json!({"op":"requests","method":CLEAR}),
            json!({"op":"savedLog"}),
        ],
    );
    let expected = vec![
        json!([1]),
        json!([2, 1]),
        json!([2]),
        json!([1, 1, 1]),
        json!(true),
        json!([1, 0, 1]),
        json!(true),
        json!([0, 0, 1]),
        json!(true),
        json!(true),
        json!([0, 0, 0]),
        json!([words(&[0x9dfeefb4]), words(&[0x9dfeefb4])]),
        json!([
            [],
            [
                ["add", 1, 3],
                "sync",
                ["add", 2, 4],
                "sync",
                ["remove", 1, 3],
                "sync",
                "clear",
                "sync"
            ]
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_quick_reaction_is_stored_and_sent_and_empty_catalogs_read_as_absent() {
    let output = run(
        json!({(QUICK):[yes()]}),
        vec![
            json!({"op":"catalogs"}),
            json!({"op":"quickReaction","reaction":{"emoji":"🔥"}}),
            json!({"op":"requests","method":QUICK}),
        ],
    );
    let sent = [words(&[0x4f47a016, 0x1b2286b8]), text("🔥")].concat();
    let expected = vec![
        json!([true, true, true]),
        json!(true),
        json!("🔥"),
        json!([sent]),
    ];
    assert_eq!(output, expected);
}
