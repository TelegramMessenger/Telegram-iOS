use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(s: &str) -> Bytes {
    raw(s.as_bytes())
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn call(method: u32, parts: &[Bytes]) -> Bytes {
    [words(&[method]), parts.concat()].concat()
}
fn document(id: i64) -> Bytes {
    call(
        0x8fd4c4d8,
        &[
            words(&[0]),
            long(id),
            long(id + 1),
            raw(&[1]),
            int(100),
            text("image/webp"),
            long(10),
            int(4),
            vector(vec![]),
        ],
    )
}
fn generic(id: i64) -> Bytes {
    call(
        0x313a9547,
        &[words(&[0]), long(id), document(id), long(5), long(4)],
    )
}
fn model(rarity: Bytes) -> Bytes {
    call(0x565251e2, &[words(&[1]), text("m"), document(8), rarity])
}
fn unique() -> Bytes {
    let attributes = vector(vec![
        model(call(0x36437737, &[int(15)])),
        call(0x4e7085ea, &[text("p"), document(9), words(&[0xf08d516b])]),
    ]);
    call(
        0xc6f3afb3,
        &[
            words(&[1]),
            long(100),
            long(101),
            text("Title"),
            text("slug"),
            int(6),
            call(0x59511722, &[long(55)]),
            attributes,
            int(7),
            int(8),
        ],
    )
}

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-pay_gift_codecs", &[json!({"actions":actions})]).remove(0)
}

#[test]
fn stored_gift_json_fills_defaults_and_rejects_unknown_shapes() {
    let out = run(json!([
        ["gift", r#"{"id":5,"file":"@data","price":50}"#],
        [
            "gift",
            r#"{"id":6,"title":"T","file":"@data","price":60,"convertStars":40,"flags":3,"upgradeStars":9,"availability":{"remains":2,"total":10,"resale":0}}"#
        ],
        ["gift", r#"{"id":7,"price":50}"#],
        ["gift", r#"{"id":7,"file":"AAAA","price":50}"#],
        [
            "wrapped",
            r#"{"type":0,"value":{"id":5,"file":"@data","price":50}}"#
        ],
        ["wrapped", r#"{"type":2,"value":{}}"#]
    ]));
    let plain = json!([5, null, 70, 50, 0, 0, null, null]);
    assert_eq!(
        out["results"],
        json!([
            plain,
            [6, "T", 70, 60, 40, 3, 2, 9],
            "error",
            "error",
            [["generic", plain], true],
            "error"
        ])
    );
}

#[test]
fn unique_gift_json_reads_legacy_prices_fees_owners_and_rarities() {
    let base =
        r#""id":1,"giftId":2,"title":"Old","number":3,"availability":{"issued":4,"total":5}"#;
    let json = |extra: &str| format!("{{{base},{extra}}}");
    let attributes = r#""attributes":[
        {"type":0,"name":"m","file":"@file","rarityType":1},
        {"type":1,"name":"p","file":"@file","rarityType":2,"rarity":9},
        {"type":2,"name":"b","innerColor":1,"outerColor":2,"patternColor":3,"textColor":4,"rarityType":3},
        {"type":2,"name":"c","id":8,"innerColor":1,"outerColor":2,"patternColor":3,"textColor":4,"rarityType":4},
        {"type":0,"name":"n","file":"@file","rarity":25,"crafted":true},
        {"type":3,"recipientPeerId":55,"date":12},
        {"type":3,"sendPeerId":1000,"recipientPeerId":55,"date":13,"text":"hi","entities":[]},
        {"type":3,"recipientPeerId":55,"date":14,"text":"yo"}
    ]"#;
    let out = run(json!([
        [
            "unique",
            json(&format!(
                r#"{attributes},"resellStars":70,"resaleFeeBasisPoints":250,"ownerPeerId":55"#
            ))
        ],
        [
            "unique",
            json(
                r#""attributes":[],"slug":"s","ownerAddress":"EQ","feeBps":100,"resaleFeeBasisPoints":250"#
            )
        ],
        [
            "unique",
            json(r#""attributes":[],"ownerName":"Ann","resellAmounts":[]"#)
        ],
        ["unique", json(r#""attributes":[{"type":9}]"#)],
        ["unique", json(r#""slug":"s""#)]
    ]));
    let unique = |slug: &str, owner: Value, attributes: Value, resell: Value, fee: Value| {
        json!([
            1,
            2,
            "Old",
            3,
            slug,
            owner,
            attributes,
            [4, 5],
            resell,
            false,
            null,
            fee,
            null,
            0
        ])
    };
    let listed = json!([
        ["model", "m", 70, [0, false], false],
        ["pattern", "p", 70, [0, false]],
        ["backdrop", "b", 0, [1, 2, 3, 4], [0, false]],
        ["backdrop", "c", 8, [1, 2, 3, 4], [0, false]],
        ["model", "n", 70, [25, true], true],
        ["original", null, 55, 12, null, null],
        ["original", 1000, 55, 13, "hi", 0],
        ["original", null, 55, 14, "yo", null]
    ]);
    let old = unique(
        "",
        json!(["peer", 55, 55]),
        listed,
        json!([[70, "stars"]]),
        json!(250),
    );
    let mut restored = old.clone();
    restored[6][5][5] = json!(0);
    restored[6][7][5] = json!(0);
    let addressed = unique(
        "s",
        json!(["address", "EQ"]),
        json!([]),
        json!([]),
        json!(100),
    );
    let named = unique(
        "",
        json!(["name", "Ann"]),
        json!([]),
        json!([]),
        json!(null),
    );
    assert_eq!(
        out["results"],
        json!([
            [old, restored, true],
            [addressed, addressed, true],
            [named, named, true],
            "error",
            "error"
        ])
    );
}

#[test]
fn postbox_gifts_decode_legacy_layouts() {
    let out = run(json!([
        ["bareGift", generic(3)],
        ["wrappedPostbox", generic(3)],
        ["wrappedPostbox", unique()],
        ["legacyPostbox", {"resellStars":90,"resaleFeeBasisPoints":300,"ownerName":"Bo"}],
        ["legacyPostbox", {"ownerAddress":"UQ","feeBps":5,"resaleFeeBasisPoints":300}],
        ["legacyPostbox", {"ownerPeerId":1000}],
        ["legacyPostbox", {}]
    ]));
    let generic = json!(["generic", [3, null, 3, 5, 4, 0, null, null]]);
    let attributes = json!([
        ["model", "m", 8, [15, true], true],
        ["pattern", "p", 9, [0, false]]
    ]);
    let parsed = json!([
        "unique",
        [
            100,
            101,
            "Title",
            6,
            "slug",
            ["peer", 55, 55],
            attributes,
            [7, 8],
            null,
            false,
            null,
            null,
            null,
            0
        ]
    ]);
    let legacy = |owner: Value, resell: Value, fee: Value| {
        json!([
            1,
            2,
            "Old",
            3,
            "old",
            owner,
            [],
            [4, 5],
            resell,
            false,
            null,
            fee,
            null,
            0
        ])
    };
    assert_eq!(
        out["results"],
        json!([
            generic,
            [generic, true],
            [parsed, true],
            legacy(json!(["name", "Bo"]), json!([[90, "stars"]]), json!(300)),
            legacy(json!(["address", "UQ"]), json!(null), json!(5)),
            legacy(json!(["peer", 1000, 1000]), json!(null), json!(null)),
            legacy(json!(null), json!(null), json!(null))
        ])
    );
}

#[test]
fn unique_gift_copies_change_one_field_and_lists_compare_items_and_hash() {
    let out = run(json!([
        ["withers", unique(), "EQ", 1000, 33],
        ["lists", [generic(3)], 5, [generic(3)], 5],
        ["lists", [generic(3)], 5, [generic(4)], 5],
        ["lists", [generic(3)], 5, [generic(3)], 6],
        ["lists", [], 0, [], 0]
    ]));
    let attributes = json!([
        ["model", "m", 8, [15, true], true],
        ["pattern", "p", 9, [0, false]]
    ]);
    let copy = |owner: Value, host: Value, craft: Value| {
        json!([
            100,
            101,
            "Title",
            6,
            "slug",
            owner,
            attributes,
            [7, 8],
            null,
            false,
            host,
            null,
            craft,
            0
        ])
    };
    let owner = json!(["peer", 55, 55]);
    assert_eq!(
        out["results"],
        json!([
            [
                copy(owner.clone(), json!(null), json!(null)),
                copy(json!(["address", "EQ"]), json!(null), json!(null)),
                copy(owner.clone(), json!(1000), json!(null)),
                copy(owner, json!(null), json!(33)),
                [true, true, true, false, false, false],
                55,
                null
            ],
            [true, true],
            [false, true],
            [false, true],
            [true, true]
        ])
    );
}

#[test]
fn attribute_kinds_and_original_details_without_a_message() {
    let original = call(
        0xe0bff26c,
        &[words(&[0]), call(0x59511722, &[long(1000)]), int(99)],
    );
    let bare = call(
        0xc6f3afb3,
        &[
            words(&[0]),
            long(100),
            long(101),
            text("Title"),
            text("slug"),
            int(6),
            vector(vec![
                model(call(0x36437737, &[int(15)])),
                call(0x4e7085ea, &[text("p"), document(9), words(&[0xf08d516b])]),
                original,
            ]),
            int(7),
            int(8),
        ],
    );
    let out = run(json!([
        ["kinds", bare],
        ["wrappedPostbox", bare],
        [
            "messageReference",
            r#"{"gift":{"type":0,"value":{"id":5,"file":"@data","price":50}},"messageId":"@messageId","date":12,"nameHidden":false,"savedToProfile":true,"canUpgrade":false}"#,
            55,
            77
        ],
        [
            "messageReference",
            r#"{"gift":{"type":0,"value":{"id":5,"file":"@data","price":50}},"reference":{"type":9},"date":12,"nameHidden":false,"savedToProfile":true,"canUpgrade":false}"#,
            55,
            77
        ]
    ]));
    let attributes = json!([
        ["model", "m", 8, [15, true], true],
        ["pattern", "p", 9, [0, false]],
        ["original", null, 1000, 99, null, 0]
    ]);
    assert_eq!(
        out["results"],
        json!([
            ["model", "pattern", "originalInfo"],
            [
                [
                    "unique",
                    [
                        100,
                        101,
                        "Title",
                        6,
                        "slug",
                        null,
                        attributes,
                        [7, 8],
                        null,
                        false,
                        null,
                        null,
                        null,
                        0
                    ]
                ],
                false
            ],
            [55, 77, true, 12, false, false],
            "error"
        ])
    );
}
