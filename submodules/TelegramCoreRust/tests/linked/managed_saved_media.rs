use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const SAVE_GIF: &str = "messages.saveGif";
const GIFS: &str = "messages.getSavedGifs";
const FAVE: &str = "messages.faveSticker";
const FAVED: &str = "messages.getFavedStickers";
const SAVE_RECENT: &str = "messages.saveRecentSticker";
const CLEAR_RECENT: &str = "messages.clearRecentStickers";
const RECENT: &str = "messages.getRecentStickers";
const SEEN: &str = "messages.readFeaturedStickers";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn bytes(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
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
fn document(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1000),
        bytes(reference),
        words(&[7200]),
        bytes(b"image/webp"),
        long(150),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn gifs_reply(files: &[Bytes]) -> Bytes {
    [words(&[0x84a02a0d]), long(1), vector(files)].concat()
}
fn faved_reply(files: &[Bytes]) -> Bytes {
    [words(&[0x2cb51097]), long(1), vector(&[]), vector(files)].concat()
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
fn sticker_set(name: &str, files: &[Bytes]) -> Bytes {
    [
        words(&[0x6e153f16, 0x2dd14edc, 0]),
        long(9),
        long(10),
        bytes(b"Set"),
        bytes(name.as_bytes()),
        words(&[1, 5]),
        vector(&[]),
        vector(&[]),
        vector(files),
    ]
    .concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn input_document(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x1abfb575]),
        long(id),
        long(id + 1000),
        bytes(reference),
    ]
    .concat()
}
fn save_gif(id: i64, reference: &[u8], unsave: bool) -> Bytes {
    [
        words(&[0x327a30cb]),
        input_document(id, reference),
        if unsave { yes() } else { no() },
    ]
    .concat()
}
fn fave(id: i64, reference: &[u8], unfave: bool) -> Bytes {
    [
        words(&[0xb9ffc55b]),
        input_document(id, reference),
        if unfave { yes() } else { no() },
    ]
    .concat()
}
fn save_recent(id: i64, reference: &[u8], unsave: bool) -> Bytes {
    [
        words(&[0x392718f8, 0]),
        input_document(id, reference),
        if unsave { yes() } else { no() },
    ]
    .concat()
}
fn get_gifs(value: i64) -> Bytes {
    [words(&[0x5cf09635]), long(value)].concat()
}
fn get_faved(value: i64) -> Bytes {
    [words(&[0x04f1aaa9]), long(value)].concat()
}
fn get_recent(value: i64) -> Bytes {
    [words(&[0x9da9403b, 0]), long(value)].concat()
}
fn clear_recent() -> Bytes {
    words(&[0x8999602d, 0])
}
fn get_set(name: &str) -> Bytes {
    [
        words(&[0xc8a0ec74, 0x861cc8a0]),
        bytes(name.as_bytes()),
        words(&[0]),
    ]
    .concat()
}
fn seen(ids: &[i64]) -> Bytes {
    let ids: Vec<_> = ids.iter().map(|id| long(*id)).collect();
    [words(&[0x5b118126]), vector(&ids)].concat()
}

fn file(via: &str, id: i64, reference: Option<&[u8]>) -> Value {
    json!({"via":via,"id":id,"ref":reference})
}
fn add_op(id: i64, via: &str, reference: &[u8]) -> Value {
    json!(["add", id, id + 1000, [via, id, reference]])
}
fn remove_op(id: i64) -> Value {
    json!(["remove", id, id + 1000])
}
fn sync_op() -> Value {
    json!(["sync"])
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
    let actual = crate::common::batch("linked-managed_saved_media", &inputs);
    for (mut actual, case) in actual.into_iter().zip(cases) {
        if let Some(payloads) = actual["requests"].get_mut(SEEN) {
            for payload in payloads.as_array_mut().unwrap() {
                let data: Bytes = serde_json::from_value(payload.clone()).unwrap();
                let mut ids: Vec<i64> = data[12..]
                    .chunks(8)
                    .map(|chunk| i64::from_le_bytes(chunk.try_into().unwrap()))
                    .collect();
                ids.sort();
                *payload = json!(seen(&ids));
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
fn saved_gif_changes_are_sent_in_log_order_and_each_is_followed_by_a_list_pull() {
    let first: &[u8] = &[1, 2, 3];
    let second: &[u8] = &[4];
    check(vec![Case {
        replies: json!({
            (SAVE_GIF):[yes(), "MEDIA_INVALID", "GIF_ID_INVALID"],
            (GIFS):[gifs_reply(&[document(2, second), document(1, first)]), words(&[0xe8025ca2]), words(&[0xe8025ca2])],
        }),
        actions: json!([
            ["addGif", file("savedGif", 1, Some(first))],
            ["addGif", {"via":"savedGif","id":7,"ref":null,"local":true}],
            ["addGif", file("standalone", 2, Some(second))],
            ["log", "gif"],
            ["items", "gif"],
            ["isSaved", 1],
            ["isSaved", 7],
            ["run", "gif", false],
            ["items", "gif"],
            ["removeGif", 7],
            ["log", "gif"],
            ["removeGif", 1],
            ["log", "gif"],
            ["items", "gif"],
            ["run", "gif", false],
        ]),
        trace: json!([
            [
                add_op(1, "savedGif", first),
                sync_op(),
                add_op(2, "standalone", second),
                sync_op()
            ],
            [[2, second], [1, first]],
            [true, false],
            [false, false],
            [],
            [[2, second], [1, first]],
            [],
            [remove_op(1), sync_op()],
            [[2, second]],
            []
        ]),
        requests: vec![
            (
                SAVE_GIF,
                vec![
                    save_gif(1, first, false),
                    save_gif(2, second, false),
                    save_gif(1, &[], true),
                ],
            ),
            (
                GIFS,
                vec![
                    get_gifs(hash(&[2, 1])),
                    get_gifs(hash(&[2, 1])),
                    get_gifs(hash(&[2])),
                ],
            ),
        ],
    }]);
}

#[test]
fn saved_gif_with_an_expired_or_missing_reference_is_revalidated_against_the_saved_list() {
    let old: &[u8] = &[9];
    let fresh: &[u8] = &[3, 7];
    let listed = |id| gifs_reply(&[document(id, fresh)]);
    let case = |reference: Option<&[u8]>, errors: Vec<&str>, saves: Vec<Bytes>, id: i64| {
        let mut replies: Vec<Value> = errors.iter().map(|x| json!(x)).collect();
        replies.push(json!(yes()));
        Case {
            replies: json!({
                (SAVE_GIF):replies,
                (GIFS):[listed(id), words(&[0xe8025ca2])],
            }),
            actions: json!([
                ["addGif", file("savedGif", 1, reference)],
                ["run", "gif", false],
                ["items", "gif"],
            ]),
            trace: json!([[], [[id, fresh]]]),
            requests: vec![
                (SAVE_GIF, saves),
                (GIFS, vec![get_gifs(0), get_gifs(hash(&[id]))]),
            ],
        }
    };
    check(vec![
        case(
            Some(old),
            vec!["FILE_REFERENCE_EXPIRED"],
            vec![save_gif(1, old, false), save_gif(1, fresh, false)],
            1,
        ),
        case(
            Some(old),
            vec!["FILEREF_INVALID"],
            vec![save_gif(1, old, false), save_gif(1, fresh, false)],
            1,
        ),
        case(None, vec![], vec![save_gif(1, fresh, false)], 1),
        case(
            Some(old),
            vec!["FILE_REFERENCE_EXPIRED"],
            vec![save_gif(1, old, false)],
            2,
        ),
    ]);
}

#[test]
fn saved_sticker_changes_are_sent_with_their_reference_and_followed_by_a_reversed_hash_pull() {
    let first: &[u8] = &[1];
    let second: &[u8] = &[2];
    check(vec![Case {
        replies: json!({
            (FAVE):[yes(), "STICKER_ID_INVALID", "STICKER_ID_INVALID"],
            (FAVED):[words(&[0x9e8fa6d3]), words(&[0x9e8fa6d3]), faved_reply(&[document(1, second)])],
        }),
        actions: json!([
            ["addSticker", file("standalone", 1, Some(first)), ["a"]],
            [
                "addSticker",
                file("standalone", 2, Some(second)),
                ["b", "c"]
            ],
            ["log", "sticker"],
            ["items", "sticker"],
            ["isSaved", 2],
            ["run", "sticker", false],
            ["removeSticker", 2],
            ["removeSticker", 8],
            ["log", "sticker"],
            ["items", "sticker"],
            ["isSaved", 2],
            ["run", "sticker", false],
            ["items", "sticker"],
        ]),
        trace: json!([
            [
                add_op(1, "standalone", first),
                sync_op(),
                add_op(2, "standalone", second),
                sync_op()
            ],
            [[2, second, ["b", "c"]], [1, first, ["a"]]],
            [false, true],
            [],
            [remove_op(2), sync_op()],
            [[1, first, ["a"]]],
            [false, false],
            [],
            [[1, second, []]]
        ]),
        requests: vec![
            (
                FAVE,
                vec![
                    fave(1, first, false),
                    fave(2, second, false),
                    fave(2, &[], true),
                ],
            ),
            (
                FAVED,
                vec![
                    get_faved(hash(&[1, 2])),
                    get_faved(hash(&[1, 2])),
                    get_faved(hash(&[1])),
                ],
            ),
        ],
    }]);
}

#[test]
fn saved_sticker_revalidation_uses_the_sticker_set_and_gives_up_without_one() {
    let old: &[u8] = &[9];
    let fresh: &[u8] = &[3, 7];
    let sticker = json!({"via":"standalone","id":1,"ref":old,"pack":"set"});
    check(vec![
        Case {
            replies: json!({
                (FAVE):["FILE_REFERENCE_EXPIRED", yes()],
                ("messages.getStickerSet"):[sticker_set("set", &[document(1, fresh)])],
                (FAVED):[words(&[0x9e8fa6d3])],
            }),
            actions: json!([["addSticker", sticker, []], ["run", "sticker", false],]),
            trace: json!([[]]),
            requests: vec![
                (FAVE, vec![fave(1, old, false), fave(1, fresh, false)]),
                ("messages.getStickerSet", vec![get_set("set")]),
                (FAVED, vec![get_faved(hash(&[1]))]),
            ],
        },
        Case {
            replies: json!({
                (FAVE):["FILE_REFERENCE_EXPIRED"],
                (FAVED):[words(&[0x9e8fa6d3])],
            }),
            actions: json!([
                ["addSticker", file("standalone", 1, Some(old)), []],
                ["run", "sticker", false],
            ]),
            trace: json!([[]]),
            requests: vec![
                (FAVE, vec![fave(1, old, false)]),
                (FAVED, vec![get_faved(hash(&[1]))]),
            ],
        },
    ]);
}

#[test]
fn a_sticker_or_recent_without_a_reference_is_revalidated_before_it_is_sent() {
    let fresh: &[u8] = &[3, 7];
    check(vec![
        Case {
            replies: json!({
                (FAVE):[yes()],
                ("messages.getStickerSet"):[sticker_set("set", &[document(1, fresh)])],
                (FAVED):[words(&[0x9e8fa6d3])],
            }),
            actions: json!([
                ["addSticker", {"via":"standalone","id":1,"ref":null,"pack":"set"}, []],
                ["run", "sticker", false],
            ]),
            trace: json!([[]]),
            requests: vec![
                (FAVE, vec![fave(1, fresh, false)]),
                ("messages.getStickerSet", vec![get_set("set")]),
                (FAVED, vec![get_faved(hash(&[1]))]),
            ],
        },
        Case {
            replies: json!({
                (SAVE_RECENT):[yes()],
                (RECENT):[recent_reply(&[document(1, fresh)]), words(&[0x0b17f890])],
            }),
            actions: json!([
                ["addRecent", file("recentSticker", 1, None)],
                ["run", "recent", false],
            ]),
            trace: json!([[]]),
            requests: vec![
                (SAVE_RECENT, vec![save_recent(1, fresh, false)]),
                (RECENT, vec![get_recent(0), get_recent(hash(&[1]))]),
            ],
        },
    ]);
}

#[test]
fn saved_sticker_list_keeps_five_items_and_skips_files_without_a_cloud_resource() {
    let add = |id: i64| json!(["addSticker", file("standalone", id, Some(&[id as u8])), []]);
    check(vec![Case {
        replies: json!({}),
        actions: json!([
            add(1),
            add(2),
            add(3),
            add(4),
            add(5),
            add(6),
            add(3),
            ["addSticker", {"via":"standalone","id":7,"ref":null,"local":true}, []],
            ["items", "sticker"],
        ]),
        trace: json!([[
            [3, [3], []],
            [6, [6], []],
            [5, [5], []],
            [4, [4], []],
            [2, [2], []]
        ]]),
        requests: vec![],
    }]);
}

#[test]
fn recently_used_stickers_send_add_remove_and_clear_then_pull_the_list() {
    let first: &[u8] = &[1];
    let second: &[u8] = &[2];
    let unchanged = words(&[0x0b17f890]);
    check(vec![Case {
        replies: json!({
            (SAVE_RECENT):[yes(), "STICKER_ID_INVALID", "STICKER_ID_INVALID"],
            (CLEAR_RECENT):["CHAT_INVALID"],
            (RECENT):[unchanged, unchanged, unchanged, unchanged],
        }),
        actions: json!([
            ["addRecent", file("recentSticker", 1, Some(first))],
            ["addRecent", file("recentSticker", 2, Some(second))],
            ["addRecent", {"via":"standalone","id":7,"ref":null,"local":true}],
            ["log", "recent"],
            ["items", "recent"],
            ["run", "recent", false],
            ["removeRecent", file("recentSticker", 1, Some(first))],
            ["removeRecent", {"via":"standalone","id":7,"ref":null,"local":true}],
            ["log", "recent"],
            ["items", "recent"],
            ["run", "recent", false],
            ["clearRecent"],
            ["log", "recent"],
            ["items", "recent"],
            ["run", "recent", false],
            ["emojiList", [4, 5]],
        ]),
        trace: json!([
            [
                add_op(1, "recentSticker", first),
                sync_op(),
                add_op(2, "recentSticker", second),
                sync_op()
            ],
            [[2, second], [1, first]],
            [],
            [remove_op(1), sync_op()],
            [[2, second]],
            [],
            [["clear"], sync_op()],
            [],
            [],
            [2, 0]
        ]),
        requests: vec![
            (
                SAVE_RECENT,
                vec![
                    save_recent(1, first, false),
                    save_recent(2, second, false),
                    save_recent(1, &[], true),
                ],
            ),
            (CLEAR_RECENT, vec![clear_recent()]),
            (
                RECENT,
                vec![
                    get_recent(hash(&[2, 1])),
                    get_recent(hash(&[2, 1])),
                    get_recent(hash(&[2])),
                    get_recent(0),
                ],
            ),
        ],
    }]);
}

#[test]
fn recently_used_sticker_revalidation_reads_the_recent_list() {
    let old: &[u8] = &[9];
    let fresh: &[u8] = &[3, 7];
    let case = |error: &str, listed: i64, saves: Vec<Bytes>| Case {
        replies: json!({
            (SAVE_RECENT):[error, yes()],
            (RECENT):[recent_reply(&[document(listed, fresh)]), words(&[0x0b17f890])],
        }),
        actions: json!([
            ["addRecent", file("recentSticker", 1, Some(old))],
            ["run", "recent", false],
        ]),
        trace: json!([[]]),
        requests: vec![
            (SAVE_RECENT, saves),
            (RECENT, vec![get_recent(0), get_recent(hash(&[listed]))]),
        ],
    };
    check(vec![
        case(
            "FILE_REFERENCE_EXPIRED",
            1,
            vec![save_recent(1, old, false), save_recent(1, fresh, false)],
        ),
        case("FILEREF_INVALID", 2, vec![save_recent(1, old, false)]),
    ]);
}

#[test]
fn featured_sticker_packs_seen_ids_accumulate_into_one_entry_and_are_sent_once() {
    let case = |reply: Value| Case {
        replies: json!({(SEEN):[reply]}),
        actions: json!([
            ["seen", [11]],
            ["seen", [12, 11]],
            ["log", "featured"],
            ["run", "featured", false],
        ]),
        trace: json!([[["seen", [11, 12]]], []]),
        requests: vec![(SEEN, vec![seen(&[11, 12])])],
    };
    check(vec![case(json!(yes())), case(json!("PACK_INVALID"))]);
}

#[test]
fn core_path_sends_each_stored_change_once_and_ends_it_on_a_definite_answer() {
    let first: &[u8] = &[1];
    let unchanged = |code: u32| words(&[code]);
    check(vec![
        Case {
            replies: json!({
                ("updates.getDifference"):[words(&[0x5d75a138, 1, 1])],
                (SAVE_GIF):["MEDIA_INVALID"],
                (GIFS):[unchanged(0xe8025ca2)],
            }),
            actions: json!([
                ["addGif", file("savedGif", 1, Some(first))],
                ["run", "gif", true],
            ]),
            trace: json!([[]]),
            requests: vec![
                (SAVE_GIF, vec![save_gif(1, first, false)]),
                (GIFS, vec![get_gifs(hash(&[1]))]),
            ],
        },
        Case {
            replies: json!({
                ("updates.getDifference"):[words(&[0x5d75a138, 1, 1])],
                (FAVE):[yes()],
                (FAVED):[unchanged(0x9e8fa6d3)],
            }),
            actions: json!([
                ["addSticker", file("standalone", 1, Some(first)), []],
                ["run", "sticker", true],
            ]),
            trace: json!([[]]),
            requests: vec![
                (FAVE, vec![fave(1, first, false)]),
                (FAVED, vec![get_faved(hash(&[1]))]),
            ],
        },
        Case {
            replies: json!({
                ("updates.getDifference"):[words(&[0x5d75a138, 1, 1])],
                (SAVE_RECENT):[yes()],
                (RECENT):[unchanged(0x0b17f890)],
            }),
            actions: json!([
                ["addRecent", file("recentSticker", 1, Some(first))],
                ["run", "recent", true],
            ]),
            trace: json!([[]]),
            requests: vec![
                (SAVE_RECENT, vec![save_recent(1, first, false)]),
                (RECENT, vec![get_recent(hash(&[1]))]),
            ],
        },
        Case {
            replies: json!({
                ("updates.getDifference"):[words(&[0x5d75a138, 1, 1])],
                (SEEN):[yes()],
            }),
            actions: json!([["seen", [11]], ["run", "featured", true]]),
            trace: json!([[]]),
            requests: vec![(SEEN, vec![seen(&[11])])],
        },
    ]);
}

#[test]
fn toggling_a_gif_reports_the_limit_after_adding_and_unsaving_only_touches_saved_stickers() {
    let toggle =
        |id: i64, saved: bool| json!(["toggleGif", file("savedGif", id, Some(&[id as u8])), saved]);
    let limits = json!({"saved_gifs_limit_default":1,"saved_gifs_limit_premium":2});
    check(vec![
        Case {
            replies: json!({}),
            actions: json!([
                ["account", false, limits],
                toggle(1, true),
                toggle(2, true),
                ["items", "gif"],
                ["addSticker", file("standalone", 2, Some(&[2])), []],
                toggle(2, false),
                ["items", "gif"],
                ["items", "sticker"],
            ]),
            trace: json!([
                ["generic"],
                ["limit", 1, 2],
                [[2, [2]]],
                ["generic"],
                [[2, [2]]],
                []
            ]),
            requests: vec![],
        },
        Case {
            replies: json!({}),
            actions: json!([
                ["account", true, limits],
                toggle(1, true),
                toggle(2, true),
                toggle(3, true),
                ["items", "gif"],
            ]),
            trace: json!([
                ["generic"],
                ["generic"],
                ["limit", 2, 2],
                [[3, [3]], [2, [2]]]
            ]),
            requests: vec![],
        },
    ]);
}

#[test]
fn favoriting_a_sticker_takes_its_emoticons_from_the_installed_pack_or_asks_the_set() {
    let packs = |emoticon: &str, ids: &[i64]| {
        let ids: Vec<_> = ids.iter().map(|id| long(*id)).collect();
        [
            words(&[0x12b299d4]),
            bytes(emoticon.as_bytes()),
            vector(&ids),
        ]
        .concat()
    };
    let set = |emoticons: &[Bytes]| {
        [
            words(&[0x6e153f16, 0x2dd14edc, 0]),
            long(9),
            long(10),
            bytes(b"Set"),
            bytes(b"set"),
            words(&[1, 5]),
            vector(emoticons),
            vector(&[]),
            vector(&[]),
        ]
        .concat()
    };
    let set_by_id = [
        words(&[0xc8a0ec74, 0x9de7a269]),
        long(30),
        long(10),
        words(&[0]),
    ]
    .concat();
    let sticker = |id: i64| file("standalone", id, Some(&[id as u8]));
    let installed = json!({"via":"standalone","id":1,"ref":[1]});
    check(vec![Case {
        replies: json!({
            ("messages.getStickerSet"):[
                set(&[packs("x", &[2, 3]), packs("y", &[2])]),
                set(&[packs("x", &[9])]),
                words(&[0xd3f924eb]),
                "STICKERSET_INVALID",
                set(&[packs("z", &[6])]),
            ],
        }),
        actions: json!([
            ["installPack", 20, [[installed, ["k1", "k2"]]]],
            ["fave", sticker(1), ["id", 20]],
            ["items", "sticker"],
            ["fave", sticker(2), ["name", "set"]],
            ["fave", sticker(3), ["name", "set"]],
            ["fave", sticker(4), ["name", "set"]],
            ["fave", sticker(5), ["name", "set"]],
            ["fave", sticker(6), ["id", 30]],
            ["fave", sticker(7), ["none"]],
            ["fave", sticker(8), ["dice"]],
            ["fave", sticker(9), null],
            ["fave", {"via":"standalone","id":11,"ref":null,"local":true}, ["none"]],
            ["faveSimple", sticker(12)],
            ["items", "sticker"],
        ]),
        trace: json!([
            "applied",
            [[1, [1], ["k1", "k2"]]],
            "applied",
            "notFound",
            "notFound",
            "generic",
            "applied",
            "applied",
            "skipped",
            "skipped",
            "skipped",
            true,
            [
                [12, [12], []],
                [7, [7], []],
                [6, [6], ["z"]],
                [2, [2], ["x", "y"]],
                [1, [1], ["k1", "k2"]]
            ]
        ]),
        requests: vec![(
            "messages.getStickerSet",
            vec![
                get_set("set"),
                get_set("set"),
                get_set("set"),
                get_set("set"),
                set_by_id,
            ],
        )],
    }]);
}

#[test]
fn a_new_change_drops_one_leading_pull_for_saved_lists_and_every_one_for_recents() {
    let unchanged = [
        ("gif", GIFS, 0xe8025ca2u32),
        ("sticker", FAVED, 0x9e8fa6d3),
        ("recent", RECENT, 0x0b17f890),
    ];
    check(
        unchanged
            .into_iter()
            .map(|(kind, method, code)| {
                let request = match kind {
                    "gif" => get_gifs(0),
                    "sticker" => get_faved(0),
                    _ => get_recent(0),
                };
                let mut log = vec![sync_op(), json!(["add", 1, 1001, null]), sync_op()];
                let mut pulls = vec![request.clone(), request];
                if kind == "recent" {
                    log.remove(0);
                    pulls.pop();
                }
                Case {
                    replies: json!({(method):[words(&[code]), words(&[code])]}),
                    actions: json!([
                        ["raw", kind, "sync"],
                        ["raw", kind, "add"],
                        ["log", kind],
                        ["run", kind, false],
                    ]),
                    trace: json!([log, []]),
                    requests: vec![(method, pulls)],
                }
            })
            .collect(),
    );
}

#[test]
fn removing_the_running_entry_cancels_it_and_starts_the_next_one() {
    let first: &[u8] = &[1];
    let kinds = [
        ("gif", SAVE_GIF, GIFS, "addGif", "savedGif"),
        ("sticker", FAVE, FAVED, "addSticker", "standalone"),
        ("recent", SAVE_RECENT, RECENT, "addRecent", "recentSticker"),
    ];
    let mut cases: Vec<Case> = kinds
        .into_iter()
        .map(|(kind, send_method, pull_method, add, via)| {
            let action = |id: i64| {
                if add == "addSticker" {
                    json!([add, file(via, id, Some(first)), []])
                } else {
                    json!([add, file(via, id, Some(first))])
                }
            };
            let (send, pull) = match kind {
                "gif" => (save_gif(1, first, false), get_gifs(hash(&[2, 1]))),
                "sticker" => (fave(1, first, false), get_faved(hash(&[1, 2]))),
                _ => (save_recent(1, first, false), get_recent(hash(&[2, 1]))),
            };
            Case {
                replies: json!({}),
                actions: json!([
                    action(1),
                    action(2),
                    ["hang", kind, send_method, pull_method, 1],
                ]),
                trace: json!([[sync_op(), add_op(2, via, first), sync_op()]]),
                requests: vec![(send_method, vec![send]), (pull_method, vec![pull])],
            }
        })
        .collect();
    cases.push(Case {
        replies: json!({}),
        actions: json!([["seen", [11]], ["hang", "featured", SEEN, SEEN, 1]]),
        trace: json!([[]]),
        requests: vec![(SEEN, vec![seen(&[11])])],
    });
    check(cases);
}
