use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "messages.getStickerSet";
const VECTOR: u32 = 0x1cb5c415;

fn run(replies: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":{(GET):replies},"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_cached", &inputs);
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
fn document(id: i64, attributes: &[Bytes]) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 2),
        text(""),
        words(&[7]),
        text("image/webp"),
        long(10),
        words(&[2]),
        vector(attributes),
    ]
    .concat()
}
struct Pack {
    id: i64,
    name: &'static str,
    flags: u32,
    hash: u32,
    files: &'static [i64],
}
fn set_bytes(pack: &Pack) -> Bytes {
    [
        words(&[0x2dd14edc, pack.flags]),
        long(pack.id),
        long(pack.id + 1000),
        text(&format!("{} title", pack.name)),
        text(pack.name),
        words(&[pack.files.len() as u32, pack.hash]),
    ]
    .concat()
}
fn full(set: Bytes, packs: &[Bytes], keywords: &[Bytes], documents: &[Bytes]) -> Bytes {
    [
        words(&[0x6e153f16]),
        set,
        vector(packs),
        vector(keywords),
        vector(documents),
    ]
    .concat()
}
fn answer(pack: &Pack) -> Bytes {
    let documents = pack
        .files
        .iter()
        .map(|id| document(*id, &[]))
        .collect::<Vec<_>>();
    full(set_bytes(pack), &[], &[], &documents)
}
fn result(pack: &Pack, namespace: i32, installed: bool) -> Value {
    let flags = (pack.flags & (1 << 3) != 0) as u32;
    let emoji = (pack.flags & (1 << 7) != 0) as u32;
    let files = pack
        .files
        .iter()
        .map(|id| json!([id, []]))
        .collect::<Vec<_>>();
    json!([
        [
            namespace,
            pack.id,
            pack.id + 1000,
            format!("{} title", pack.name),
            pack.name,
            pack.hash,
            flags | (emoji << 4),
            pack.files.len(),
            null,
            null,
            null
        ],
        files,
        installed
    ])
}
fn name_hash(value: &str) -> i64 {
    let data = value.as_bytes();
    let mix = |word: u32| {
        word.wrapping_mul(0xcc9e2d51)
            .rotate_left(15)
            .wrapping_mul(0x1b873593)
    };
    let mut hash = (-137723950i32) as u32;
    let mut chunks = data.chunks_exact(4);
    for chunk in &mut chunks {
        hash ^= mix(u32::from_le_bytes(chunk.try_into().unwrap()));
        hash = hash
            .rotate_left(13)
            .wrapping_mul(5)
            .wrapping_add(0xe6546b64);
    }
    let tail = chunks.remainder();
    if !tail.is_empty() {
        let mut word = [0u8; 4];
        word[..tail.len()].copy_from_slice(tail);
        hash ^= mix(u32::from_le_bytes(word));
    }
    hash ^= data.len() as u32;
    hash ^= hash >> 16;
    hash = hash.wrapping_mul(0x85ebca6b);
    hash ^= hash >> 13;
    hash = hash.wrapping_mul(0xc2b2ae35);
    (hash ^ (hash >> 16)) as i32 as i64
}
fn request(input: Bytes) -> Value {
    json!([words(&[0xc8a0ec74]), input, words(&[0])].concat())
}
fn input_id(id: i64, hash: i64) -> Bytes {
    [words(&[0x9de7a269]), long(id), long(hash)].concat()
}
fn input_name(name: &str) -> Bytes {
    [words(&[0x861cc8a0]), text(name)].concat()
}
fn step(op: &str, reference: &Value, extra: Value) -> Value {
    let mut result = json!({ "op": op });
    for source in [reference, &extra] {
        for (key, value) in source.as_object().unwrap() {
            result[key] = value.clone();
        }
    }
    result
}
struct Special {
    reference: &'static str,
    namespace: i32,
    constructor: u32,
}
fn specials() -> [Special; 9] {
    let special = |reference, namespace, constructor| Special {
        reference,
        namespace,
        constructor,
    };
    [
        special("animatedEmoji", 3, 0x028703c8),
        special("dice", 4, 0xe67f520e),
        special("animatedEmojiAnimations", 5, 0x0cde3739),
        special("premiumGifts", 7, 0xc88b3b02),
        special("emojiGenericAnimations", 9, 0x04c4d4ce),
        special("iconStatusEmoji", 10, 0x29d0f5ee),
        special("iconChannelStatusEmoji", 12, 0x49748553),
        special("iconTopicEmoji", 11, 0x44c1f8e9),
        special("tonGifts", 13, 0x1cf671a0),
    ]
}

#[test]
fn every_named_set_is_fetched_cached_refreshed_when_stale_and_read_when_installed() {
    let pack = Pack {
        id: 500,
        name: "Shared",
        flags: 0,
        hash: 11,
        files: &[1, 2],
    };
    let newer = Pack {
        id: 500,
        name: "Shared",
        flags: 0,
        hash: 12,
        files: &[3],
    };
    let mut replies = Vec::new();
    let mut steps = Vec::new();
    let mut expected = Vec::new();
    let mut requests = Vec::new();
    for special in specials() {
        let dice = special.reference == "dice";
        let reference = json!({"ref":special.reference,"emoji":"🎲"});
        let key_id = if dice { name_hash("🎲") } else { 0 };
        let mut key = json!({"namespace":special.namespace,"id":key_id});
        if dice {
            key = json!({"namespace":special.namespace,"emoji":"🎲"});
        }
        let input = if dice {
            [words(&[special.constructor]), text("🎲")].concat()
        } else {
            words(&[special.constructor])
        };
        replies.push(json!(answer(&pack)));
        replies.push(json!(answer(&newer)));
        replies.push(json!(answer(&newer)));
        steps.push(step("cached", &reference, json!({})));
        steps.push(step("entry", &key, json!({})));
        steps.push(step("cached", &reference, json!({})));
        steps.push(step(
            "seedStale",
            &key,
            json!({"pack":answer(&pack),"hash":99}),
        ));
        steps.push(step("cached", &reference, json!({})));
        steps.push(step(
            "seedStale",
            &key,
            json!({"pack":answer(&newer),"hash":12}),
        ));
        steps.push(step("cached", &reference, json!({"force":true})));
        let mut install = json!({"pack":answer(&pack),"namespace":special.namespace,"id":key_id});
        if dice {
            install = json!({"pack":answer(&pack),"namespace":special.namespace,"emoji":"🎲"});
        }
        steps.push(step("install", &json!({}), install.clone()));
        steps.push(step("cached", &reference, json!({})));
        let mut emptied = install.clone();
        emptied["empty"] = json!(true);
        steps.push(step("install", &json!({}), emptied));
        steps.push(step("cached", &reference, json!({})));
        expected.push(json!(["fetching", result(&pack, 0, false)]));
        expected.push(json!([11, "Shared", [1, 2]]));
        expected.push(json!([result(&pack, 0, false)]));
        expected.push(json!([result(&pack, 0, false), result(&newer, 0, false)]));
        expected.push(json!([result(&newer, 0, false)]));
        let mut installed = result(&pack, special.namespace, true);
        installed[0][1] = json!(key_id);
        expected.push(json!([installed]));
        expected.push(json!([result(&newer, 0, false)]));
        requests.extend([
            request(input.clone()),
            request(input.clone()),
            request(input),
        ]);
    }
    steps.push(json!({"op":"requests"}));
    expected.push(json!(requests));
    assert_eq!(run(replies, steps), expected);
}

#[test]
fn a_set_by_id_or_name_is_found_in_every_installed_kind_and_in_the_cache() {
    let stickers = Pack {
        id: 600,
        name: "Plain",
        flags: 0,
        hash: 1,
        files: &[4],
    };
    let masks = Pack {
        id: 601,
        name: "Masks",
        flags: 1 << 3,
        hash: 2,
        files: &[5],
    };
    let emoji = Pack {
        id: 602,
        name: "Emoji",
        flags: 1 << 7,
        hash: 3,
        files: &[6],
    };
    let by_id = |id: i64| json!({"ref":"id","id":id,"hash":id + 1000});
    let by_name = |name: &str| json!({"ref":"name","name":name});
    let output = run(
        vec![
            json!(answer(&stickers)),
            json!(answer(&emoji)),
            json!(answer(&emoji)),
            json!(answer(&masks)),
            json!(answer(&stickers)),
            json!(answer(&stickers)),
        ],
        vec![
            step("cached", &by_id(600), json!({})),
            step("cached", &by_id(600), json!({})),
            step("entry", &json!({"namespace":0,"id":600}), json!({})),
            step("entry", &json!({"name":"plain"}), json!({})),
            step("cached", &by_name("PLAIN"), json!({})),
            step("cached", &by_name("emoji"), json!({})),
            step("cached", &by_name("emoji"), json!({})),
            step("cached", &by_id(602), json!({})),
            json!({"op":"seedStale","pack":answer(&masks),"hash":2,"namespace":1,"id":601}),
            step("cached", &by_id(601), json!({})),
            json!({"op":"seedStale","pack":answer(&stickers),"hash":9,"namespace":0,"id":600}),
            step("cached", &by_id(600), json!({})),
            json!({"op":"seedStale","pack":answer(&stickers),"hash":9,"name":"plain","namespace":0}),
            step("cached", &by_name("plain"), json!({})),
            json!({"op":"seed","pack":answer(&masks)}),
            step("entry", &json!({"name":"masks"}), json!({})),
            json!({"op":"install","pack":answer(&masks)}),
            step("cached", &by_id(601), json!({})),
            step("cached", &by_name("MASKS"), json!({})),
            json!({"op":"install","pack":answer(&emoji)}),
            step("cached", &by_id(602), json!({})),
            step("cached", &by_name("Emoji"), json!({})),
            json!({"op":"install","pack":answer(&stickers),"empty":true}),
            step("cached", &by_name("plain"), json!({})),
            step("cached", &by_id(600), json!({})),
            json!({"op":"requests"}),
        ],
    );
    let expected = vec![
        json!(["fetching", result(&stickers, 0, false)]),
        json!([result(&stickers, 0, false)]),
        json!([1, "Plain", [4]]),
        json!([1, "Plain", [4]]),
        json!([result(&stickers, 0, false)]),
        json!(["fetching", result(&emoji, 8, false)]),
        json!([result(&emoji, 8, false)]),
        json!(["fetching", result(&emoji, 8, false)]),
        json!(["fetching", result(&masks, 1, false)]),
        json!([result(&stickers, 0, false), result(&stickers, 0, false)]),
        json!([result(&stickers, 0, false), result(&stickers, 0, false)]),
        json!([2, "Masks", [5]]),
        json!([result(&masks, 1, false)]),
        json!([result(&masks, 1, true)]),
        json!([result(&emoji, 8, true)]),
        json!([result(&emoji, 8, true)]),
        json!([result(&stickers, 0, false)]),
        json!([result(&stickers, 0, false)]),
        json!([
            request(input_id(600, 1600)),
            request(input_name("emoji")),
            request(input_id(602, 1602)),
            request(input_id(601, 1601)),
            request(input_id(600, 1600)),
            request(input_name("plain"))
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn caching_under_a_reference_writes_the_matching_extra_key() {
    let plain = Pack {
        id: 610,
        name: "Extra",
        flags: 0,
        hash: 4,
        files: &[7],
    };
    let emoji = Pack {
        id: 611,
        name: "Emotes",
        flags: 1 << 7,
        hash: 5,
        files: &[8],
    };
    let mut steps = Vec::new();
    let mut expected = Vec::new();
    for special in specials() {
        let dice = special.reference == "dice";
        steps.push(json!({"op":"seed","pack":answer(&plain),"reference":{"ref":special.reference,"emoji":"🎯"}}));
        let mut key = json!({"namespace":special.namespace,"id":0});
        if dice {
            key = json!({"namespace":special.namespace,"emoji":"🎯"});
        }
        steps.push(step("entry", &key, json!({})));
        expected.push(json!([4, "Extra", [7]]));
    }
    for (pack, namespace, reference) in [
        (&plain, 0, json!({"ref":"id","id":612,"hash":1})),
        (&emoji, 8, json!({"ref":"id","id":613,"hash":1})),
        (&emoji, 8, json!({"ref":"name","name":"ignored"})),
    ] {
        steps.push(json!({"op":"seed","pack":answer(pack),"reference":reference}));
        let id = reference["id"].as_i64().unwrap_or(pack.id);
        steps.push(step(
            "entry",
            &json!({"namespace":namespace,"id":id}),
            json!({}),
        ));
        expected.push(json!([pack.hash, pack.name, pack.files]));
    }
    assert_eq!(run(vec![], steps), expected);
}

#[test]
fn a_forced_refresh_ends_without_a_second_value_when_nothing_changed() {
    let pack = Pack {
        id: 620,
        name: "Forced",
        flags: 0,
        hash: 7,
        files: &[9],
    };
    let changed = Pack {
        id: 620,
        name: "Forced",
        flags: 0,
        hash: 8,
        files: &[10, 11],
    };
    let reference = json!({"ref":"id","id":620,"hash":1620});
    let output = run(
        vec![
            json!("STICKERSET_INVALID"),
            json!(words(&[0xd3f924eb])),
            json!(answer(&pack)),
            json!(answer(&pack)),
            json!(answer(&changed)),
            json!("STICKERSET_INVALID"),
        ],
        vec![
            step("cached", &reference, json!({})),
            step("cached", &reference, json!({})),
            step("loaded", &reference, json!({})),
            step("loaded", &reference, json!({"force":true})),
            json!({"op":"install","pack":answer(&pack)}),
            step("loaded", &reference, json!({"force":true})),
            step("loaded", &reference, json!({"ignore":true})),
            step("uncached", &reference, json!({"force":true})),
            json!({"op":"installedItems","namespace":0,"id":620}),
            step("uncached", &reference, json!({"force":true})),
            step("uncached", &reference, json!({"force":false})),
            json!({"op":"requests"}),
        ],
    );
    let wanted = request(input_id(620, 1620));
    let expected = vec![
        json!(["fetching", "none"]),
        json!(["fetching"]),
        json!(["fetching", result(&pack, 0, false)]),
        json!([result(&pack, 0, false)]),
        json!([result(&pack, 0, true)]),
        json!([result(&pack, 0, true)]),
        json!([result(&pack, 0, false), result(&changed, 0, true)]),
        json!([[10, []], [11, []]]),
        json!([result(&changed, 0, false), "none"]),
        json!([result(&changed, 0, false)]),
        json!(vec![wanted; 6]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_parsed_set_keeps_thumbnails_flags_and_search_keys() {
    let thumbs = vector(&[
        [words(&[0xe0b0bc2e]), text("i"), text("x")].concat(),
        [words(&[0x0e17e23c]), text("z")].concat(),
        [words(&[0xd8214d41]), text("j"), text("path")].concat(),
        [
            words(&[0xfa3efb95]),
            text("a"),
            words(&[100, 101]),
            vector(&[words(&[5]), words(&[9])]),
        ]
        .concat(),
    ]);
    let flags: u32 = 1 | 1 << 2 | 1 << 4 | 1 << 7 | 1 << 8 | 1 << 9 | 1 << 10 | 1 << 11;
    let set = |thumbs: &Bytes, id: i64| {
        [
            words(&[0x2dd14edc, flags, 1234]),
            long(id),
            long(id + 1000),
            text("Rich title"),
            text("Rich"),
            thumbs.clone(),
            words(&[4, 3]),
            long(77),
            words(&[2, 13]),
        ]
        .concat()
    };
    let keys = [
        [
            words(&[0x12b299d4]),
            text("🙂"),
            vector(&[long(1), long(2)]),
        ]
        .concat(),
        [words(&[0x12b299d4]), text("🙃"), vector(&[long(1)])].concat(),
    ];
    let keywords = [
        [words(&[0xfcfeb29c]), long(1), vector(&[text("smile")])].concat(),
        [
            words(&[0xfcfeb29c]),
            long(3),
            vector(&[text("wink"), text("eye")]),
        ]
        .concat(),
    ];
    let documents = [
        document(1, &[]),
        document(2, &[]),
        document(3, &[]),
        [words(&[0x36f8c871]), long(4)].concat(),
    ];
    let pack = full(set(&thumbs, 630), &keys, &keywords, &documents);
    let kinds = [
        (0x21e1ad6u32, "s", 0),
        (0x75c78e60, "v", 2),
        (0x75c78e60, "q", 0),
    ];
    let mut replies = vec![json!(pack)];
    let mut steps = vec![step(
        "cached",
        &json!({"ref":"id","id":630,"hash":1630}),
        json!({}),
    )];
    for (index, (constructor, kind, _)) in kinds.iter().enumerate() {
        let id = 631 + index as i64;
        let mut size = [words(&[*constructor]), text(kind), words(&[30, 31])].concat();
        if *constructor == 0x75c78e60 {
            size.extend(words(&[99]));
        } else {
            size.extend(text("b"));
        }
        replies.push(json!(full(set(&vector(&[size]), id), &[], &[], &[])));
        steps.push(step(
            "cached",
            &json!({"ref":"id","id":id,"hash":id + 1000}),
            json!({}),
        ));
    }
    let output = run(replies, steps);
    let items = json!([
        [1, ["🙂", "🙃", "smile"]],
        [2, ["🙂"]],
        [3, ["wink", "eye"]]
    ]);
    assert_eq!(
        output[0],
        json!([
            "fetching",
            [
                [
                    8,
                    630,
                    1630,
                    "Rich title",
                    "Rich",
                    13,
                    242,
                    2,
                    [100, 101, [5, 9], 1],
                    77,
                    [112, 97, 116, 104]
                ],
                items,
                false
            ]
        ])
    );
    for (index, (_, _, hint)) in kinds.iter().enumerate() {
        let id = 631 + index as i64;
        assert_eq!(
            output[index + 1][1][0],
            json!([
                8,
                id,
                id + 1000,
                "Rich title",
                "Rich",
                13,
                242,
                2,
                [30, 31, [], hint],
                77,
                null
            ])
        );
    }
}

#[test]
fn a_custom_emoji_resolves_to_its_pack_or_nothing() {
    let pack = Pack {
        id: 640,
        name: "Faces",
        flags: 1 << 7,
        hash: 2,
        files: &[12],
    };
    let custom = |set: Bytes| document(50, &[[words(&[0xfd149899, 0]), text("🙂"), set].concat()]);
    let output = run(
        vec![json!(answer(&pack)), json!("STICKERSET_INVALID")],
        vec![
            json!({"op":"customEmoji","document":document(50, &[])}),
            json!({"op":"customEmoji","document":custom(words(&[0xffb62b95]))}),
            json!({"op":"customEmoji","document":custom(input_name("faces"))}),
            json!({"op":"customEmoji","document":custom(input_name("gone"))}),
            json!({"op":"requests"}),
        ],
    );
    let expected = vec![
        json!([null]),
        json!([null]),
        json!([result(&pack, 8, false)]),
        json!([null]),
        json!([request(input_name("faces")), request(input_name("gone"))]),
    ];
    assert_eq!(output, expected);
}
