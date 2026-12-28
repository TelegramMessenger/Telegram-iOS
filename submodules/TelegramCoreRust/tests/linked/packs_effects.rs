use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const EFFECTS: &str = "messages.getAvailableEffects";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_effects", &inputs);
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
        long(1),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn effect(premium: bool, id: i64, emoticon: &str, files: [Option<i64>; 3]) -> Bytes {
    let [icon, sticker, animation] = files;
    let mut flags = 0;
    if icon.is_some() {
        flags |= 1;
    }
    if animation.is_some() {
        flags |= 2;
    }
    if premium {
        flags |= 4;
    }
    let mut data = [words(&[0x93c3e27e, flags]), long(id), text(emoticon)].concat();
    data.extend(icon.map(long).unwrap_or_default());
    data.extend(long(sticker.unwrap()));
    data.extend(animation.map(long).unwrap_or_default());
    data
}
fn available(hash: u32, effects: &[Bytes], documents: &[i64]) -> Bytes {
    let documents: Vec<Bytes> = documents.iter().map(|id| document(*id)).collect();
    [
        words(&[0xbddb616e, hash]),
        vector(effects),
        vector(&documents),
    ]
    .concat()
}
fn not_modified() -> Bytes {
    words(&[0xd1ed9a5b])
}
fn request(hash: u32) -> Bytes {
    words(&[0xdea20a39, hash])
}
fn file(id: Option<i64>) -> Value {
    match id {
        Some(id) => json!([id, "image/webp"]),
        None => Value::Null,
    }
}
fn row(id: i64, emoticon: &str, premium: bool, files: [Option<i64>; 3]) -> Value {
    json!([
        id,
        emoticon,
        premium,
        file(files[0]),
        file(files[1]),
        file(files[2])
    ])
}
fn spec(id: i64, emoticon: &str, premium: bool, files: [Option<i64>; 3]) -> Value {
    json!({
        "id": id, "emoticon": emoticon, "premium": premium,
        "static": files[0], "sticker": files[1], "animation": files[2]
    })
}
fn sync(hash: bool) -> Value {
    json!({"op":"sync","hash":hash})
}
fn cached() -> Value {
    json!({"op":"cached"})
}
fn requests() -> Value {
    json!({"op":"requests","method":EFFECTS})
}

#[test]
fn effects_are_stored_only_when_their_sticker_document_arrived() {
    let list = available(
        12,
        &[
            effect(false, 1, "a", [Some(11), Some(12), Some(13)]),
            effect(true, 2, "b", [None, Some(21), None]),
            effect(false, 3, "c", [Some(31), Some(32), None]),
            effect(false, 4, "d", [Some(98), Some(41), Some(99)]),
        ],
        &[11, 12, 13, 21, 31, 41],
    );
    let output = run(
        json!({(EFFECTS): [list, not_modified()]}),
        vec![
            cached(),
            sync(true),
            cached(),
            sync(false),
            cached(),
            requests(),
        ],
    );
    let stored = json!([
        12,
        [
            row(1, "a", false, [Some(11), Some(12), Some(13)]),
            row(2, "b", true, [None, Some(21), None]),
            row(4, "d", false, [None, Some(41), None])
        ]
    ]);
    let done = json!(["answered(nextMillis: nil)"]);
    let expected = vec![
        Value::Null,
        done.clone(),
        stored.clone(),
        done,
        stored,
        json!([request(0), request(0)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_rejected_effects_refresh_stores_nothing() {
    let output = run(
        json!({(EFFECTS): [
            {"code":400,"text":"HASH_INVALID"},
            {"code":500,"text":"INTERNAL"}
        ]}),
        vec![sync(true), sync(false), cached()],
    );
    let expected = vec![json!(["refused"]), json!(["failed"]), Value::Null];
    assert_eq!(output, expected);
}

#[test]
fn the_background_effects_refresh_asks_for_the_whole_list_at_first() {
    let output = run(json!({}), vec![json!({"op":"managed"}), requests()]);
    assert_eq!(output, vec![json!([request(0)])]);
}

#[test]
fn effects_stored_by_older_versions_are_still_read_and_rewritten() {
    let mut full = spec(5, "f", true, [Some(51), Some(52), Some(53)]);
    full.as_object_mut().unwrap().remove("premium");
    let lone = spec(6, "g", true, [None, Some(61), None]);
    let output = run(
        json!({}),
        vec![
            json!({"op":"legacy","effects":[full, lone]}),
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
            row(5, "f", false, [Some(51), Some(52), Some(53)]),
            row(6, "g", true, [None, Some(61), None])
        ]
    ]);
    assert_eq!(output, vec![stored.clone(), stored.clone(), stored]);
}

#[test]
fn effect_lists_are_equal_only_when_every_field_and_file_matches() {
    let base = spec(1, "a", false, [Some(1), Some(2), Some(3)]);
    let list = |hash: i64, effect: Value| json!({"hash":hash,"effects":[effect]});
    let change = |key: &str, value: Value| {
        let mut other = base.clone();
        other[key] = value;
        list(1, other)
    };
    let values = vec![
        list(1, base.clone()),
        list(1, base.clone()),
        list(2, base.clone()),
        change("id", json!(2)),
        change("premium", json!(true)),
        change("emoticon", json!("b")),
        change("static", json!(9)),
        change("sticker", json!(9)),
        change("animation", Value::Null),
    ];
    let output = run(json!({}), vec![json!({"op":"compare","values":values})]);
    let mut expected = vec![true, true];
    expected.extend([false; 7]);
    assert_eq!(output, vec![json!(expected)]);
}
