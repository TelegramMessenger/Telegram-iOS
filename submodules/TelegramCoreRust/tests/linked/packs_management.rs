use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const FEATURED: &str = "messages.getFeaturedStickers";
const FEATURED_EMOJI: &str = "messages.getFeaturedEmojiStickers";
const OLD: &str = "messages.getOldFeaturedStickers";
const SET: &str = "messages.getStickerSet";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_management", &inputs);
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
fn documents(ids: &[i64]) -> Bytes {
    vector(&ids.iter().map(|id| document(*id)).collect::<Vec<_>>())
}
fn set(id: i64, hash: u32) -> Bytes {
    [
        words(&[0x2dd14edc, 0]),
        long(id),
        long(id + 1000),
        text(&format!("t{id}")),
        text(&format!("s{id}")),
        words(&[8, hash]),
    ]
    .concat()
}
fn bare(id: i64, hash: u32) -> Bytes {
    [words(&[0x77b15d1c]), set(id, hash)].concat()
}
fn covered(id: i64, hash: u32, cover: i64) -> Bytes {
    [words(&[0x6410a5d2]), set(id, hash), document(cover)].concat()
}
fn multi(id: i64, hash: u32, covers: &[i64]) -> Bytes {
    [words(&[0x3407e51b]), set(id, hash), documents(covers)].concat()
}
fn emoticon(value: &str, ids: &[i64]) -> Bytes {
    let ids: Vec<Bytes> = ids.iter().map(|id| long(*id)).collect();
    [words(&[0x12b299d4]), text(value), vector(&ids)].concat()
}
fn keyword(id: i64, values: &[&str]) -> Bytes {
    let values: Vec<Bytes> = values.iter().map(|v| text(v)).collect();
    [words(&[0xfcfeb29c]), long(id), vector(&values)].concat()
}
fn full(id: i64, hash: u32, ids: &[i64]) -> Bytes {
    [
        words(&[0x40d13c0e]),
        set(id, hash),
        vector(&[]),
        vector(&[]),
        documents(ids),
    ]
    .concat()
}
fn loaded(id: i64, hash: u32, ids: &[i64]) -> Bytes {
    [
        words(&[0x6e153f16]),
        set(id, hash),
        vector(&[]),
        vector(&[]),
        documents(ids),
    ]
    .concat()
}
fn featured(premium: bool, sets: &[Bytes], unread: &[i64]) -> Bytes {
    let unread: Vec<Bytes> = unread.iter().map(|id| long(*id)).collect();
    [
        words(&[0xbe382906, u32::from(premium)]),
        long(0),
        words(&[sets.len() as u32]),
        vector(sets),
        vector(&unread),
    ]
    .concat()
}
fn unchanged() -> Bytes {
    words(&[0xc6dc0c66, 4])
}
fn list_hash(ids: &[i64], unread: &[i64]) -> i64 {
    let mut acc = 0u64;
    let mut combine = |value: u64| {
        acc ^= acc >> 21;
        acc ^= acc << 35;
        acc ^= acc >> 4;
        acc = acc.wrapping_add(value);
    };
    for id in ids {
        combine(*id as u64);
        if unread.contains(id) {
            combine(1);
        }
    }
    acc as i64
}
fn request(constructor: u32, hash: i64) -> Bytes {
    [words(&[constructor]), long(hash)].concat()
}
fn set_request(id: i64) -> Bytes {
    [
        words(&[0xc8a0ec74, 0x9de7a269]),
        long(id),
        long(id + 1000),
        words(&[0]),
    ]
    .concat()
}
fn item(id: i64, keys: &[&str]) -> Value {
    json!([id, keys])
}
fn items(ids: &[i64]) -> Value {
    json!(ids.iter().map(|id| item(*id, &[])).collect::<Vec<_>>())
}
fn requests(method: &str) -> Value {
    json!({"op":"requests","method":method})
}

#[test]
fn starting_sticker_management_queues_library_syncs_and_piles_up_media_ones() {
    let output = run(
        json!({}),
        vec![json!({"op":"manage"}), json!({"op":"manage"})],
    );
    let operation = json!([[], [], false]);
    let installed = json!([operation, operation, operation]);
    let expected = vec![
        json!([
            installed,
            [
                ["gifs sync", "gifs sync"],
                ["saved sync", "saved sync"],
                ["recent sync", "recent sync"]
            ]
        ]),
        json!([
            installed,
            [
                ["gifs sync", "gifs sync", "gifs sync"],
                ["saved sync", "saved sync", "saved sync"],
                ["recent sync", "recent sync"]
            ]
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn featured_sticker_packs_keep_known_previews_and_send_a_hash_of_what_is_shown() {
    let refresh = json!({"op":"featured","category":"stickers"});
    let list = json!({"op":"list","category":"stickers"});
    let detailed = [
        words(&[0x40d13c0e]),
        set(4, 40),
        vector(&[emoticon("a", &[41, 42]), emoticon("b", &[41])]),
        vector(&[keyword(41, &["cat", "pet"]), keyword(43, &["dog"])]),
        documents(&[41, 42, 43, 44, 45, 46, 47]),
    ]
    .concat();
    let first = featured(
        true,
        &[
            bare(1, 10),
            covered(2, 20, 21),
            multi(3, 30, &[31, 32]),
            detailed,
        ],
        &[2, 4],
    );
    let second = featured(
        false,
        &[
            full(4, 40, &[99]),
            bare(3, 30),
            covered(2, 21, 22),
            full(1, 11, &[11, 12, 13, 14, 15, 16]),
        ],
        &[1],
    );
    let output = run(
        json!({
            (FEATURED): [first, second, unchanged(), "FEATURED_DOWN"],
            (SET): [
                loaded(1, 10, &[11, 12]),
                "SET_GONE",
                words(&[0xd3f924eb]),
            ],
        }),
        vec![
            refresh.clone(),
            list.clone(),
            refresh.clone(),
            list.clone(),
            refresh.clone(),
            list.clone(),
            refresh,
            list,
            requests(FEATURED),
            requests(SET),
        ],
    );
    let full_preview = json!([
        item(41, &["a", "b", "cat", "pet"]),
        item(42, &["a"]),
        item(43, &["dog"]),
        item(44, &[]),
        item(45, &[]),
        item(46, &[]),
        item(47, &[])
    ]);
    let first_rows = json!([
        [
            [1, 10, false, items(&[11, 12])],
            [2, 20, true, items(&[21])],
            [3, 30, false, items(&[31, 32])],
            [4, 40, true, full_preview]
        ],
        true
    ]);
    let second_rows = json!([
        [
            [4, 40, false, full_preview],
            [3, 30, false, items(&[31, 32])],
            [2, 21, false, items(&[22])],
            [1, 11, true, items(&[11, 12, 13, 14, 15])]
        ],
        false
    ]);
    let second_hash = list_hash(&[1, 2, 3, 4], &[2, 4]);
    let third_hash = list_hash(&[4, 3, 2, 1], &[1]);
    let expected = vec![
        json!(true),
        first_rows,
        json!(true),
        second_rows.clone(),
        json!(true),
        second_rows.clone(),
        json!(true),
        second_rows,
        json!([
            request(0x64780b14, 0),
            request(0x64780b14, second_hash),
            request(0x64780b14, third_hash),
            request(0x64780b14, third_hash)
        ]),
        json!([set_request(1), set_request(2), set_request(2)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn featured_emoji_packs_skip_reloading_any_pack_with_an_unchanged_hash() {
    let refresh = json!({"op":"featured","category":"emoji"});
    let list = json!({"op":"list","category":"emoji"});
    let first = featured(
        false,
        &[
            full(5, 50, &[51]),
            covered(6, 60, 61),
            bare(8, 80),
            bare(9, 90),
        ],
        &[5],
    );
    let second = featured(
        true,
        &[covered(5, 50, 52), covered(6, 61, 62), full(7, 70, &[71])],
        &[],
    );
    let output = run(
        json!({
            (FEATURED_EMOJI): [first, second, unchanged(), "FEATURED_DOWN"],
            (SET): [
                loaded(6, 60, &[63, 64]),
                "SET_GONE",
                words(&[0xd3f924eb]),
                loaded(6, 61, &[65]),
            ],
        }),
        vec![
            refresh.clone(),
            list.clone(),
            refresh.clone(),
            list.clone(),
            refresh.clone(),
            refresh,
            list,
            requests(FEATURED_EMOJI),
            requests(SET),
        ],
    );
    let second_rows = json!([
        [
            [5, 50, false, items(&[51])],
            [6, 61, false, items(&[65])],
            [7, 70, false, items(&[71])]
        ],
        true
    ]);
    let third_hash = list_hash(&[5, 6, 7], &[]);
    let expected = vec![
        json!(true),
        json!([
            [
                [5, 50, true, items(&[51])],
                [6, 60, false, items(&[63, 64])],
                [8, 80, false, []],
                [9, 90, false, []]
            ],
            false
        ]),
        json!(true),
        second_rows.clone(),
        json!(true),
        json!(true),
        second_rows,
        json!([
            request(0x0ecf6736, 0),
            request(0x0ecf6736, list_hash(&[5, 6, 8, 9], &[5])),
            request(0x0ecf6736, third_hash),
            request(0x0ecf6736, third_hash)
        ]),
        json!([
            set_request(6),
            set_request(8),
            set_request(9),
            set_request(6)
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn older_featured_packs_are_paged_and_retried_without_being_stored() {
    let page = featured(false, &[covered(8, 80, 81), full(9, 90, &[91, 92])], &[9]);
    let output = run(
        json!({(OLD): ["INTERNAL", page, unchanged()]}),
        vec![
            json!({"op":"old","offset":20,"limit":10}),
            json!({"op":"old","offset":30,"limit":5}),
            json!({"op":"list","category":"stickers"}),
            requests(OLD),
        ],
    );
    let old = |offset: u32, limit: u32| [words(&[0x7ed094a1, offset, limit]), long(0)].concat();
    let expected = vec![
        json!([
            [8, 80, false, items(&[81])],
            [9, 90, true, items(&[91, 92])]
        ]),
        json!([]),
        json!([[], null]),
        json!([old(20, 10), old(20, 10), old(30, 5)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn preloading_a_featured_pack_fills_at_most_five_previews_when_some_are_missing() {
    let list = json!({"op":"list","category":"stickers"});
    let preload = |id: i64| json!({"op":"preload","id":id});
    let shown = featured(
        false,
        &[
            multi(1, 10, &[11, 12]),
            multi(2, 20, &[21, 22, 23, 24, 25]),
            multi(3, 30, &[31, 32, 33, 34, 35, 36, 37, 38]),
            multi(4, 40, &[41]),
            multi(5, 50, &[51]),
        ],
        &[1],
    );
    let output = run(
        json!({
            (FEATURED): [shown],
            (SET): [loaded(1, 10, &[11, 12, 13, 14, 15, 16, 17]), "SET_GONE"],
        }),
        vec![
            json!({"op":"featured","category":"stickers"}),
            json!({"op":"install","id":4,"items":[42, 43, 44, 45, 46, 47]}),
            preload(1),
            preload(2),
            preload(3),
            preload(4),
            preload(5),
            preload(9),
            list,
            requests(SET),
        ],
    );
    let expected = vec![
        json!(true),
        json!(true),
        json!(true),
        json!(true),
        json!(true),
        json!(true),
        json!(true),
        json!([
            [
                [1, 10, true, items(&[11, 12, 13, 14, 15])],
                [2, 20, false, items(&[21, 22, 23, 24, 25])],
                [3, 30, false, items(&[31, 32, 33, 34, 35, 36, 37, 38])],
                [4, 40, false, items(&[42, 43, 44, 45, 46])],
                [5, 50, false, items(&[51])]
            ],
            false
        ]),
        json!([set_request(1), set_request(5)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn covered_sets_compare_preview_files_by_identity() {
    let sets = json!([
        [1, "a", [10]],
        [1, "a", [10]],
        [1, "b", [10]],
        [1, "a", [11]],
        [2, "a", [10]]
    ]);
    let output = run(
        json!({}),
        vec![
            json!({"op":"covered","sets":sets,"shared":true}),
            json!({"op":"covered","sets":sets,"shared":false}),
        ],
    );
    let expected = vec![
        json!([true, true, false, false, false]),
        json!([true, false, false, false, false]),
    ];
    assert_eq!(output, expected);
}
