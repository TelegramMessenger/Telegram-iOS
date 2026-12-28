use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const AVAILABLE: &str = "messages.getAvailableReactions";
const STARS: i64 = 52_343_278_047_832_960;

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_reactions", &inputs);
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
    if id == 0 {
        return [words(&[0x36f8c871]), long(0)].concat();
    }
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 2),
        text(""),
        words(&[7]),
        text("image/webp"),
        long(1),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn reaction(flags: u32, emoji: &str, title: &str, ids: &[i64]) -> Bytes {
    let documents: Vec<Bytes> = ids.iter().map(|id| document(*id)).collect();
    [
        words(&[0xc077ec01, flags]),
        text(emoji),
        text(title),
        documents.concat(),
    ]
    .concat()
}
fn available(hash: u32, reactions: &[Bytes]) -> Bytes {
    [words(&[0x768e3aad, hash]), vector(reactions)].concat()
}
fn not_modified() -> Bytes {
    words(&[0x9f071957])
}
fn request(hash: u32) -> Bytes {
    words(&[0x18dea0ac, hash])
}
fn file(id: i64) -> Value {
    if id == 0 {
        Value::Null
    } else {
        json!([id, "image/webp", null])
    }
}
fn row(value: Value, title: &str, enabled: bool, premium: bool, ids: [i64; 7]) -> Value {
    let files: Vec<Value> = ids.iter().map(|id| file(*id)).collect();
    json!([value, title, enabled, premium, files])
}
fn stars() -> Value {
    let files: Vec<Value> = (0..7)
        .map(|kind| json!([STARS + kind, "application/x-tgsticker", "sticker.tgs"]))
        .collect();
    json!(["stars", "Star", false, false, files])
}
fn spec(value: Value, title: &str, enabled: bool, premium: bool, ids: [i64; 7]) -> Value {
    let id = |index: usize| {
        if ids[index] == 0 {
            Value::Null
        } else {
            json!(ids[index])
        }
    };
    json!({
        "value": value, "title": title, "enabled": enabled, "premium": premium,
        "static": id(0), "appear": id(1), "select": id(2), "activate": id(3),
        "effect": id(4), "around": id(5), "center": id(6)
    })
}
fn sync(hash: bool, complete: bool) -> Value {
    json!({"op":"sync","hash":hash,"complete":complete})
}
fn cached() -> Value {
    json!({"op":"cached"})
}
fn requests() -> Value {
    json!({"op":"requests","method":AVAILABLE})
}

#[test]
fn a_fetched_reaction_list_is_stored_with_usable_reactions_and_the_stars_reaction_last() {
    let full = reaction(2, "a", "All", &[1, 2, 3, 4, 5, 6, 7]);
    let premium = reaction(1 | 4, "b", "Off", &[8, 9, 10, 11, 12]);
    let broken: Vec<Bytes> = (0..5)
        .map(|missing| {
            let mut ids = [21, 22, 23, 24, 25];
            ids[missing] = 0;
            reaction(0, "x", "Broken", &ids)
        })
        .collect();
    let hollow = reaction(2, "c", "Hollow", &[13, 14, 15, 16, 17, 0, 0]);
    let mut reactions = vec![full, premium];
    reactions.extend(broken);
    reactions.push(hollow);
    let output = run(
        json!({(AVAILABLE): [available(77, &reactions), not_modified(), not_modified()]}),
        vec![
            cached(),
            sync(true, false),
            cached(),
            sync(true, false),
            sync(false, false),
            cached(),
            requests(),
        ],
    );
    let stored = json!([
        77,
        [
            row(json!("a"), "All", true, false, [1, 2, 3, 4, 5, 6, 7]),
            row(json!("b"), "Off", false, true, [8, 9, 10, 11, 12, 0, 0]),
            row(
                json!("c"),
                "Hollow",
                true,
                false,
                [13, 14, 15, 16, 17, 0, 0]
            ),
            stars()
        ]
    ]);
    let expected = vec![
        Value::Null,
        json!("answered(nextMillis: nil)"),
        stored.clone(),
        json!("answered(nextMillis: nil)"),
    ];
    assert_eq!(output[..4], expected[..]);
    assert_eq!(output[5], stored);
    assert_eq!(output[6], json!([request(0), request(77), request(0)]));
}

#[test]
fn a_refresh_completes_once_every_animation_of_every_reaction_is_on_disk() {
    let list = available(5, &[reaction(2, "a", "All", &[1, 2, 3, 4, 5, 6, 7])]);
    let stars: Vec<i64> = (0..7).map(|kind| STARS + kind).collect();
    let output = run(
        json!({(AVAILABLE): [list, not_modified()]}),
        vec![
            json!({"op":"store","documents":[1, 2, 3, 4, 5, 6, 7],"local":stars}),
            sync(true, true),
            sync(true, true),
            requests(),
        ],
    );
    let done = json!(["answered(nextMillis: nil)"]);
    let expected = vec![done.clone(), done, json!([request(0), request(5)])];
    assert_eq!(output, expected);
}

#[test]
fn a_rejected_refresh_keeps_the_stored_list_and_reports_whether_to_retry() {
    let output = run(
        json!({(AVAILABLE): [
            {"code":400,"text":"HASH_INVALID"},
            {"code":500,"text":"INTERNAL"}
        ]}),
        vec![
            json!({"op":"seed","hash":9,"reactions":[]}),
            sync(true, true),
            sync(true, true),
            cached(),
            requests(),
        ],
    );
    let expected = vec![
        json!(["stars"]),
        json!(["refused"]),
        json!(["failed"]),
        json!([9, [stars()]]),
        json!([request(9), request(9)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn the_background_refresh_asks_with_the_stored_hash() {
    let output = run(
        json!({}),
        vec![
            json!({"op":"seed","hash":31,"reactions":[]}),
            json!({"op":"managed"}),
            requests(),
        ],
    );
    assert_eq!(output, vec![json!(["stars"]), json!([request(31)])]);
}

#[test]
fn a_stored_list_replaces_any_stars_entry_and_custom_reactions_make_it_unreadable() {
    let plain = spec(json!("a"), "A", true, false, [1, 2, 3, 4, 5, 0, 0]);
    let fake = spec(json!("stars"), "Fake", true, true, [1, 2, 3, 4, 5, 0, 0]);
    let custom = spec(json!(900), "Custom", true, false, [1, 2, 3, 4, 5, 6, 7]);
    let output = run(
        json!({}),
        vec![
            json!({"op":"seed","hash":1,"reactions":[fake, plain.clone()]}),
            cached(),
            json!({"op":"seed","hash":2,"reactions":[custom, plain]}),
            cached(),
        ],
    );
    let expected = vec![
        json!(["a", "stars"]),
        json!([
            1,
            [
                row(json!("a"), "A", true, false, [1, 2, 3, 4, 5, 0, 0]),
                stars()
            ]
        ]),
        json!([900, "a", "stars"]),
        Value::Null,
    ];
    assert_eq!(output, expected);
}

#[test]
fn lists_stored_by_older_versions_are_still_read_and_rewritten() {
    let mut old = spec(json!("o"), "Old", false, true, [31, 32, 33, 34, 35, 36, 37]);
    old.as_object_mut().unwrap().remove("premium");
    let bare = spec(json!("p"), "Plain", true, true, [41, 42, 43, 44, 45, 0, 0]);
    let mut star = spec(
        json!("-"),
        "Stored",
        true,
        false,
        [51, 52, 53, 54, 55, 0, 0],
    );
    star["value"] = Value::Null;
    star["stars"] = json!(true);
    let output = run(
        json!({}),
        vec![
            json!({"op":"legacy","reactions":[old, bare, star]}),
            cached(),
            json!({"op":"rewrite"}),
            cached(),
            json!({"op":"rewrite"}),
            cached(),
        ],
    );
    let stored = json!([
        0,
        [
            row(
                json!("o"),
                "Old",
                false,
                false,
                [31, 32, 33, 34, 35, 36, 37]
            ),
            row(json!("p"), "Plain", true, true, [41, 42, 43, 44, 45, 0, 0]),
            stars()
        ]
    ]);
    assert_eq!(output, vec![stored.clone(), stored.clone(), stored]);
}

#[test]
fn reaction_lists_are_equal_only_when_every_field_and_file_matches() {
    let base = spec(json!("a"), "A", true, false, [1, 2, 3, 4, 5, 6, 7]);
    let list = |hash: i64, reaction: Value| json!({"hash":hash,"reactions":[reaction]});
    let change = |key: &str, value: Value| {
        let mut other = base.clone();
        other[key] = value;
        list(1, other)
    };
    let mut values = vec![list(1, base.clone()), list(1, base.clone())];
    values.push(list(2, base.clone()));
    values.push(change("enabled", json!(false)));
    values.push(change("premium", json!(true)));
    values.push(change("value", json!("b")));
    values.push(change("title", json!("B")));
    for key in [
        "static", "appear", "select", "activate", "effect", "around", "center",
    ] {
        values.push(change(key, json!(99)));
    }
    let output = run(json!({}), vec![json!({"op":"compare","values":values})]);
    let mut expected = vec![true, true];
    expected.extend([false; 12]);
    assert_eq!(output, vec![json!(expected)]);
}
