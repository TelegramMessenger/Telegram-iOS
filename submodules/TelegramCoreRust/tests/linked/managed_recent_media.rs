use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const RECENT: &str = "messages.getRecentStickers";
const GIFS: &str = "messages.getSavedGifs";
const FAVED: &str = "messages.getFavedStickers";
const STICKERS: &str = "messages.getStickers";
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const RECENT_STATUS: &str = "account.getRecentEmojiStatuses";
const DEFAULT_STATUS: &str = "account.getDefaultEmojiStatuses";
const CHANNEL_STATUS: &str = "account.getChannelDefaultEmojiStatuses";
const COLLECTIBLE: &str = "account.getCollectibleEmojiStatuses";
const PROFILE_PHOTO: &str = "account.getDefaultProfilePhotoEmojis";
const GROUP_PHOTO: &str = "account.getDefaultGroupPhotoEmojis";
const BACKGROUND: &str = "account.getDefaultBackgroundEmojis";
const RESTRICTED: &str = "account.getChannelRestrictedStatusEmojis";
const RECENT_REACTIONS: &str = "messages.getRecentReactions";
const TOP_REACTIONS: &str = "messages.getTopReactions";
const TAG_REACTIONS: &str = "messages.getDefaultTagReactions";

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
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn longs(ids: &[i64]) -> Bytes {
    vector(&ids.iter().map(|id| long(*id)).collect::<Vec<_>>())
}
fn hash(ids: &[i64]) -> i64 {
    let mut acc: u64 = 0;
    for id in ids {
        acc ^= acc >> 21;
        acc ^= acc << 35;
        acc ^= acc >> 4;
        acc = acc.wrapping_add(*id as u64);
    }
    acc as i64
}
fn document(id: i64, mime: &str) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1000),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text(mime),
        long(150),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn empty_document(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}
fn documents(ids: &[i64]) -> Bytes {
    vector(
        &ids.iter()
            .map(|id| document(*id, "image/webp"))
            .collect::<Vec<_>>(),
    )
}
fn pack(emoticon: &str, ids: &[i64]) -> Bytes {
    [words(&[0x12b299d4]), text(emoticon), longs(ids)].concat()
}
fn recent_reply(files: &[Bytes]) -> Bytes {
    [
        words(&[0x88d37c56]),
        long(1),
        vector(&[]),
        vector(files),
        vector(&[]),
    ]
    .concat()
}
fn gifs_reply(files: &[Bytes]) -> Bytes {
    [words(&[0x84a02a0d]), long(1), vector(files)].concat()
}
fn faved_reply(packs: &[Bytes], files: &[Bytes]) -> Bytes {
    [words(&[0x2cb51097]), long(1), vector(packs), vector(files)].concat()
}
fn stickers_reply(files: &[Bytes]) -> Bytes {
    [words(&[0x30a6ec7e]), long(1), vector(files)].concat()
}
fn status(file: i64, until: Option<u32>) -> Bytes {
    let mut data = [words(&[0xe7ff068a, until.is_some() as u32]), long(file)].concat();
    data.extend(words(until.as_slice()));
    data
}
fn empty_status() -> Bytes {
    words(&[0x2de11aae])
}
fn collectible(id: i64, file: i64, slug: &str, pattern: i64) -> Bytes {
    [
        words(&[0x7184603b, 0]),
        long(id),
        long(file),
        text("Gift"),
        text(slug),
        long(pattern),
        words(&[11, 12, 13, 14]),
    ]
    .concat()
}
fn statuses_reply(statuses: &[Bytes]) -> Bytes {
    [words(&[0x90c467d1]), long(1), vector(statuses)].concat()
}
fn emoji_list(ids: &[i64]) -> Bytes {
    [words(&[0x7a1e11d1]), long(1), longs(ids)].concat()
}
fn emoji_reaction(value: &str) -> Bytes {
    [words(&[0x1b2286b8]), text(value)].concat()
}
fn custom_reaction(id: i64) -> Bytes {
    [words(&[0x8935fc73]), long(id)].concat()
}
fn reactions_reply(reactions: &[Bytes]) -> Bytes {
    [words(&[0xeafdf716]), long(1), vector(reactions)].concat()
}

fn call(method: u32, value: i64) -> Bytes {
    [words(&[method]), long(value)].concat()
}
fn get_stickers(emoticon: &str, value: i64) -> Bytes {
    [words(&[0xd5a5d3a1]), text(emoticon), long(value)].concat()
}
fn get_documents(ids: &[i64]) -> Bytes {
    [words(&[0xd9ab0f54]), longs(ids)].concat()
}

fn stored(ids: &[i64], mime: &str) -> Value {
    json!(ids
        .iter()
        .map(|id| json!([id, id, mime]))
        .collect::<Vec<_>>())
}
fn seeded(ids: &[i64]) -> Vec<Value> {
    ids.iter().map(|id| json!(["media", id])).collect()
}

fn sorted_documents_request(data: &[u8]) -> Bytes {
    let mut ids: Vec<i64> = data[12..]
        .chunks(8)
        .map(|chunk| i64::from_le_bytes(chunk.try_into().unwrap()))
        .collect();
    ids.sort();
    get_documents(&ids)
}

struct Case {
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Vec<(&'static str, Vec<Bytes>)>,
}

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases
        .iter()
        .map(|case| {
            let methods: Vec<_> = case.requests.iter().map(|x| x.0).collect();
            json!({"replies":case.replies,"actions":case.actions,"methods":methods})
        })
        .collect();
    let actual = crate::common::batch("linked-managed_recent_media", &inputs);
    for (mut actual, case) in actual.into_iter().zip(cases) {
        if let Some(payloads) = actual["requests"].get_mut(DOCUMENTS) {
            for payload in payloads.as_array_mut().unwrap() {
                let data: Bytes = serde_json::from_value(payload.clone()).unwrap();
                *payload = json!(sorted_documents_request(&data));
            }
        }
        let requests: Map<String, Value> = case
            .requests
            .iter()
            .map(|(method, payloads)| (method.to_string(), json!(payloads)))
            .collect();
        assert_eq!(
            actual,
            json!({"trace":case.trace,"requests":requests}),
            "{}",
            case.actions
        );
    }
}

#[test]
fn refresh_of_sticker_lists_sends_the_ids_hash_keeps_not_modified_and_maps_errors() {
    let lists = [
        ("greetingStickers", "👋⭐️"),
        ("premiumStickers", "⭐️⭐️"),
        ("allPremiumStickers", "📂⭐️"),
    ];
    check(
        lists
            .into_iter()
            .map(|(list, emoticon)| {
                let reply = stickers_reply(&[
                    document(5, "image/webp"),
                    empty_document(8),
                    document(3, "video/webm"),
                    document(5, "application/x-tgsticker"),
                ]);
                let after = json!([[5, 5, "image/webp"], [3, 3, "video/webm"]]);
                Case {
                    replies: json!({(STICKERS):[reply, words(&[0xf1749a22]), "STICKERS_INVALID", "FLOOD_WAIT_3"]}),
                    actions: json!([
                        ["seed", list, seeded(&[21, 22])],
                        ["once", list, true],
                        ["once", list, false],
                        ["once", list, true],
                        ["once", list, true],
                    ]),
                    trace: json!([
                        ["answered", after],
                        ["answered", after],
                        ["refused", after],
                        ["failed", after],
                    ]),
                    requests: vec![(
                        STICKERS,
                        vec![
                            get_stickers(emoticon, hash(&[21, 22])),
                            get_stickers(emoticon, 0),
                            get_stickers(emoticon, hash(&[5, 3])),
                            get_stickers(emoticon, hash(&[5, 3])),
                        ],
                    )],
                }
            })
            .collect(),
    );
}

#[test]
fn refresh_of_emoji_status_lists_resolves_each_unknown_file_once_and_skips_statuses_without_files()
{
    let lists = [
        ("recentStatusEmoji", RECENT_STATUS, 0x0f578105),
        ("featuredStatusEmoji", DEFAULT_STATUS, 0xd6753386),
        ("featuredChannelStatusEmoji", CHANNEL_STATUS, 0x7727a7d5),
    ];
    check(
        lists
            .into_iter()
            .map(|(list, method, code)| {
                let reply = statuses_reply(&[
                    status(32, Some(9000)),
                    empty_status(),
                    status(31, None),
                    status(33, None),
                    collectible(70, 71, "gift-4", 72),
                ]);
                let after = stored(&[32, 31], "image/webp");
                Case {
                    replies: json!({
                        (method):[reply, reply_again(), words(&[0xd08ce645]), "PERSISTENT_ERROR"],
                        (DOCUMENTS):[documents(&[31, 32])],
                    }),
                    actions: json!([
                        ["once", list, true],
                        ["once", list, true],
                        ["once", list, true],
                        ["once", list, false],
                    ]),
                    trace: json!([
                        ["answered", after],
                        ["answered", stored(&[31], "image/webp")],
                        ["answered", stored(&[31], "image/webp")],
                        ["refused", stored(&[31], "image/webp")],
                    ]),
                    requests: vec![
                        (
                            method,
                            vec![
                                call(code, 0),
                                call(code, hash(&[32, 31])),
                                call(code, hash(&[31])),
                                call(code, 0),
                            ],
                        ),
                        (DOCUMENTS, vec![get_documents(&[31, 32, 33])]),
                    ],
                }
            })
            .collect(),
    );
}

fn reply_again() -> Bytes {
    statuses_reply(&[status(31, None)])
}

#[test]
fn refresh_of_emoji_lists_keeps_server_order_and_drops_files_the_server_did_not_return() {
    let lists = [
        ("profilePhotoEmoji", PROFILE_PHOTO, 0xe2750328),
        ("groupPhotoEmoji", GROUP_PHOTO, 0x915860ae),
        ("backgroundIconEmoji", BACKGROUND, 0xa60ab9ce),
        ("disabledChannelStatusEmoji", RESTRICTED, 0x35a9e0d5),
    ];
    check(
        lists
            .into_iter()
            .map(|(list, method, code)| {
                let after = stored(&[43, 41], "image/webp");
                Case {
                    replies: json!({
                        (method):[emoji_list(&[43, 42, 41]), words(&[0x481eadfa])],
                        (DOCUMENTS):[documents(&[41, 43])],
                    }),
                    actions: json!([
                        ["seed", list, seeded(&[1])],
                        ["once", list, true],
                        ["once", list, true],
                    ]),
                    trace: json!([["answered", after], ["answered", after]]),
                    requests: vec![
                        (
                            method,
                            vec![call(code, hash(&[1])), call(code, hash(&[43, 41]))],
                        ),
                        (DOCUMENTS, vec![get_documents(&[41, 42, 43])]),
                    ],
                }
            })
            .collect(),
    );
}

#[test]
fn refresh_of_reaction_lists_hashes_builtin_and_star_reactions_as_zero() {
    let lists = [
        ("recentReactions", RECENT_REACTIONS, 0x39461db2, Some(100)),
        ("topReactions", TOP_REACTIONS, 0xbb8125ba, Some(32)),
        ("defaultTagReactions", TAG_REACTIONS, 0xbdf93428, None),
    ];
    check(
        lists
            .into_iter()
            .map(
                |(list, method, code, limit): (&str, &'static str, u32, Option<u32>)| {
                    let request = |value: i64| {
                        let mut data = words(&[code]);
                        data.extend(words(limit.as_slice()));
                        data.extend(long(value));
                        data
                    };
                    let reply = reactions_reply(&[
                        emoji_reaction("👍"),
                        custom_reaction(52),
                        words(&[0x523da4eb]),
                        words(&[0x79f5d419]),
                        custom_reaction(53),
                    ]);
                    let after = json!([["builtin", "👍"], ["custom", 52], ["stars"]]);
                    Case {
                        replies: json!({
                            (method):[reply, words(&[0xb06fdbdf])],
                            (DOCUMENTS):[documents(&[52])],
                        }),
                        actions: json!([
                            ["seed", list, [["builtin", "❤"], ["custom", 51], ["stars"]]],
                            ["once", list, true],
                            ["once", list, true],
                        ]),
                        trace: json!([["answered", after], ["answered", after]]),
                        requests: vec![
                            (
                                method,
                                vec![request(hash(&[0, 51, 0])), request(hash(&[0, 52, 0]))],
                            ),
                            (DOCUMENTS, vec![get_documents(&[52, 53])]),
                        ],
                    }
                },
            )
            .collect(),
    );
}

#[test]
fn refresh_of_collectible_statuses_stores_gifts_whose_files_and_slug_number_are_known() {
    let gift = |id: i64, number: i32, slug: &str| {
        json!([
            id,
            id,
            0,
            "Gift",
            number,
            slug,
            1000,
            [
                ["model", 61, true],
                ["pattern", 62],
                ["backdrop", 11, 12, 13, 14]
            ]
        ])
    };
    let reply = statuses_reply(&[
        collectible(80, 61, "rare-gift-7", 62),
        status(61, None),
        collectible(81, 61, "nonumber", 62),
        collectible(82, 63, "gift-8", 62),
        collectible(83, 61, "gift-9", 63),
        collectible(84, 61, "gift-10", 62),
    ]);
    let after = json!([gift(80, 7, "rare-gift-7"), gift(84, 10, "gift-10")]);
    check(vec![Case {
        replies: json!({
            (COLLECTIBLE):[reply, words(&[0xd08ce645])],
            (DOCUMENTS):[documents(&[61, 62])],
        }),
        actions: json!([
            ["seed", "uniqueStarGifts", [["gift", 90]]],
            ["once", "uniqueStarGifts", true],
            ["once", "uniqueStarGifts", true],
        ]),
        trace: json!([["answered", after], ["answered", after]]),
        requests: vec![
            (
                COLLECTIBLE,
                vec![
                    call(0x2e7b4543, hash(&[90])),
                    call(0x2e7b4543, hash(&[80, 84])),
                ],
            ),
            (DOCUMENTS, vec![get_documents(&[61, 62, 63])]),
        ],
    }]);
}

#[test]
fn recent_stickers_and_gifs_loops_replace_the_list_and_keep_it_when_not_modified_or_frozen() {
    let request = |value: i64| [words(&[0x9da9403b, 0]), long(value)].concat();
    let files = [
        document(5, "image/webp"),
        empty_document(8),
        document(3, "video/webm"),
        document(5, "application/x-tgsticker"),
    ];
    let after = json!([[5, 5, "image/webp"], [3, 3, "video/webm"]]);
    let cases = [
        (
            "recentStickers",
            RECENT,
            recent_reply(&files),
            words(&[0x0b17f890]),
            true,
        ),
        (
            "recentGifs",
            GIFS,
            gifs_reply(&files),
            words(&[0xe8025ca2]),
            false,
        ),
    ];
    check(
        cases
            .into_iter()
            .map(|(list, method, reply, unchanged, flags)| {
                let wire = |value: i64| {
                    if flags {
                        request(value)
                    } else {
                        call(0x5cf09635, value)
                    }
                };
                Case {
                    replies: json!({(method):["INTERNAL", reply, unchanged, "FROZEN_METHOD_INVALID", reply]}),
                    actions: json!([
                        ["seed", list, seeded(&[21, 22])],
                        ["loop", list, false, {(method):2}, true],
                        ["loop", list, false, {(method):3}, false],
                        ["loop", list, false, {(method):4}, false],
                        ["loop", list, true, {(method):5}, true],
                    ]),
                    trace: json!([after, after, after, after]),
                    requests: vec![(
                        method,
                        vec![
                            wire(hash(&[21, 22])),
                            wire(hash(&[21, 22])),
                            wire(hash(&[5, 3])),
                            wire(hash(&[5, 3])),
                            wire(0),
                        ],
                    )],
                }
            })
            .collect(),
    );
}

#[test]
fn saved_stickers_loop_hashes_ids_in_reverse_and_collects_every_pack_emoticon() {
    let reply = faved_reply(
        &[pack("🔥", &[5, 3]), pack("💧", &[5])],
        &[
            document(5, "image/webp"),
            empty_document(8),
            document(3, "video/webm"),
            document(4, "image/webp"),
        ],
    );
    let after = json!([
        [5, 5, "image/webp", ["🔥", "💧"]],
        [3, 3, "video/webm", ["🔥"]],
        [4, 4, "image/webp", []]
    ]);
    check(vec![Case {
        replies: json!({(FAVED):[reply, words(&[0x9e8fa6d3]), "FROZEN_METHOD_INVALID"]}),
        actions: json!([
            ["seed", "savedStickers", seeded(&[21, 22])],
            ["loop", "savedStickers", false, {(FAVED):1}, true],
            ["loop", "savedStickers", false, {(FAVED):2}, false],
            ["loop", "savedStickers", true, {(FAVED):3}, false],
        ]),
        trace: json!([after, after, after]),
        requests: vec![(
            FAVED,
            vec![
                call(0x04f1aaa9, hash(&[22, 21])),
                call(0x04f1aaa9, hash(&[4, 3, 5])),
                call(0x04f1aaa9, 0),
            ],
        )],
    }]);
}

#[test]
fn periodic_loops_ask_sticker_lists_with_zero_hash_and_other_lists_with_the_ids_hash() {
    let sticker_loop = |list: &str, emoticon: &str| Case {
        replies: json!({(STICKERS):["INTERNAL", stickers_reply(&[document(6, "image/webp")])]}),
        actions: json!([
            ["seed", list, seeded(&[21])],
            ["loop", list, false, {(STICKERS):2}, true],
        ]),
        trace: json!([stored(&[6], "image/webp")]),
        requests: vec![(
            STICKERS,
            vec![get_stickers(emoticon, 0), get_stickers(emoticon, 0)],
        )],
    };
    let mut cases = vec![
        sticker_loop("greetingStickers", "👋⭐️"),
        sticker_loop("premiumStickers", "⭐️⭐️"),
        sticker_loop("allPremiumStickers", "📂⭐️"),
    ];
    let status_lists = [
        ("recentStatusEmoji", RECENT_STATUS, 0x0f578105u32),
        ("featuredStatusEmoji", DEFAULT_STATUS, 0xd6753386),
        ("featuredChannelStatusEmoji", CHANNEL_STATUS, 0x7727a7d5),
    ];
    for (list, method, code) in status_lists {
        cases.push(Case {
            replies: json!({(method):[reply_again()], (DOCUMENTS):[documents(&[31])]}),
            actions: json!([
                ["seed", list, seeded(&[21])],
                ["loop", list, false, {(method):1}, true],
            ]),
            trace: json!([stored(&[31], "image/webp")]),
            requests: vec![
                (method, vec![call(code, hash(&[21]))]),
                (DOCUMENTS, vec![get_documents(&[31])]),
            ],
        });
    }
    let emoji_lists = [
        ("profilePhotoEmoji", PROFILE_PHOTO, 0xe2750328u32),
        ("groupPhotoEmoji", GROUP_PHOTO, 0x915860ae),
        ("backgroundIconEmoji", BACKGROUND, 0xa60ab9ce),
        ("disabledChannelStatusEmoji", RESTRICTED, 0x35a9e0d5),
    ];
    for (list, method, code) in emoji_lists {
        cases.push(Case {
            replies: json!({(method):[emoji_list(&[])]}),
            actions: json!([
                ["seed", list, seeded(&[21])],
                ["loop", list, false, {(method):1}, true],
            ]),
            trace: json!([[]]),
            requests: vec![(method, vec![call(code, hash(&[21]))])],
        });
    }
    cases.push(Case {
        replies: json!({(COLLECTIBLE):[statuses_reply(&[])]}),
        actions: json!([
            ["seed", "uniqueStarGifts", [["gift", 90]]],
            ["loop", "uniqueStarGifts", false, {(COLLECTIBLE):1}, true],
        ]),
        trace: json!([[]]),
        requests: vec![(COLLECTIBLE, vec![call(0x2e7b4543, hash(&[90]))])],
    });
    let reaction_lists = [
        (
            "recentReactions",
            RECENT_REACTIONS,
            vec![0x39461db2u32, 100],
        ),
        ("topReactions", TOP_REACTIONS, vec![0xbb8125ba, 32]),
        ("defaultTagReactions", TAG_REACTIONS, vec![0xbdf93428]),
    ];
    for (list, method, head) in reaction_lists {
        cases.push(Case {
            replies: json!({(method):[reactions_reply(&[emoji_reaction("🔥")])]}),
            actions: json!([
                ["seed", list, [["custom", 51]]],
                ["loop", list, false, {(method):1}, true],
            ]),
            trace: json!([[["builtin", "🔥"]]]),
            requests: vec![(method, vec![[words(&head), long(hash(&[51]))].concat()])],
        });
    }
    cases.push(Case {
        replies: json!({(TOP_REACTIONS):["FROZEN_METHOD_INVALID"]}),
        actions: json!([
            ["seed", "topReactions", [["stars"]]],
            ["loop", "topReactions", false, {(TOP_REACTIONS):1}, false],
        ]),
        trace: json!([[["stars"]]]),
        requests: vec![(
            TOP_REACTIONS,
            vec![[words(&[0xbb8125ba, 32]), long(hash(&[0]))].concat()],
        )],
    });
    check(cases);
}
