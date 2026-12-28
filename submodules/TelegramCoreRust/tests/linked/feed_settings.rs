use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const CHANNEL: [i64; 2] = [2, 70];
const GET_SETTINGS: &str = "feed.getSettings";
const SET_TAB: &str = "feed.setSelectedTab";
const SET_FOR_YOU: &str = "feed.setForYouSettings";
const GET_FEED: &str = "feed.getFeed";
const CATEGORIES: &str = "feed.getInterestCategories";
const SET_CATEGORIES: &str = "feed.setInterestCategories";
const LIKE: &str = "feed.likePost";
const DISLIKE: &str = "feed.dislikePost";
const HIDDEN: &str = "feed.getHiddenChannels";
const HIDE: &str = "feed.setChannelHidden";
const TRANSLATE: &str = "feed.translatePosts";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Bytes {
    let mut data = if s.len() < 254 {
        vec![s.len() as u8]
    } else {
        let n = s.len().to_le_bytes();
        vec![254, n[0], n[1], n[2]]
    };
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    words(&[&[VECTOR, values.len() as u32], values].concat())
}

fn settings(flags: u32, filters: &[u32], language: Option<&str>, skip: Option<&[&str]>) -> Bytes {
    let mut data = [words(&[0x721251fe, flags]), ints(filters)].concat();
    if let Some(language) = language {
        data.extend(text(language));
    }
    if let Some(skip) = skip {
        data.extend(vector(&skip.iter().map(|x| text(x)).collect::<Vec<_>>()));
    }
    data
}

fn channel(id: u32, title: &str, count: Option<u32>) -> Bytes {
    let flags = (1 << 5) | (1 << 13) | if count.is_some() { 1 << 17 } else { 0 };
    let mut data = words(&[0x7ad15240, flags, 0, id, 0, id + 2000, 0]);
    data.extend(text(title));
    data.extend(words(&[0x37c1011c, 100]));
    if let Some(count) = count {
        data.extend(words(&[count]));
    }
    data
}

fn input_channel_peer(id: u32) -> Bytes {
    words(&[0x27bcbbfc, id, 0, id + 2000, 0])
}

fn channels() -> Value {
    json!([{"peer": CHANNEL, "hash": 2070}])
}

fn check(cases: Vec<(Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (actions, trace, requests) in cases {
        let mut actions = actions.as_array().unwrap().clone();
        for method in requests.as_object().unwrap().keys() {
            actions.push(json!(["requests", method]));
        }
        inputs.push(json!({"actions": actions}));
        expected.push(json!({"trace": trace, "requests": requests}));
    }
    assert_eq!(
        crate::common::batch("linked-feed_settings", &inputs),
        expected
    );
}

#[test]
fn saved_settings_follow_every_answer_and_keep_the_last_good_value_on_errors() {
    let full = settings(0b1111, &[2, 3], Some("en"), Some(&["de", "fr"]));
    let empty = settings(0, &[], None, None);
    let blank = settings(0b0100, &[9], Some(""), None);
    let paged = [
        words(&[0xb5704d14, 0]),
        settings(0b0010, &[4], None, None),
        ints(&[]),
        ints(&[]),
        ints(&[]),
    ]
    .concat();
    let unchanged = [words(&[0xc7a196e2]), settings(0b0001, &[5, 7], None, None)].concat();
    let first = json!([true, [2, 3], true, "en", ["de", "fr"]]);
    let cleared = json!([false, [], false, null, []]);
    let blanked = json!([false, [9], false, null, []]);
    let picked = json!([true, [5, 7], false, null, []]);
    let page = json!([false, [4], true, null, []]);
    let language = [words(&[0xde270467, 1]), text("es")].concat();
    let off = [words(&[0xde270467, 2]), ints(&[])].concat();
    let skip = [words(&[0xde270467, 2]), vector(&[text("de")])].concat();
    let none = words(&[0xde270467, 0]);
    let save = [
        words(&[0x9be28f71, 16, 0, 0x13e71cbc, 3]),
        ints(&[5, 7]),
        words(&[0, 1, 0, 0]),
    ]
    .concat();
    let keep = words(&[0x9be28f71, 16, 0, 0x13e71cbc, 0, 0, 1, 0, 0]);
    let clear = [
        words(&[0x9be28f71, 16, 0, 0x13e71cbc, 2]),
        ints(&[]),
        words(&[0, 1, 0, 0]),
    ]
    .concat();
    check(vec![(
        json!([
            ["enqueue", GET_SETTINGS, [full, "FIXTURE_REFUSED"]],
            ["enqueue", SET_TAB, [empty, "FIXTURE_REFUSED"]],
            [
                "enqueue",
                SET_FOR_YOU,
                [blank, full, empty, "FIXTURE_REFUSED"]
            ],
            ["enqueue", GET_FEED, [unchanged, paged, "FIXTURE_REFUSED"]],
            ["settings"],
            ["refresh"],
            ["settings"],
            ["refresh"],
            ["settings"],
            ["tab", false],
            ["settings"],
            ["tab", true],
            ["translation", "es", null],
            ["translation", null, []],
            ["translation", "", ["de"]],
            ["translation", null, null],
            ["settings"],
            ["sources", true, [5, 7]],
            ["settings"],
            ["sources", false, null],
            ["settings"],
            ["sources", false, []],
            ["settings"]
        ]),
        json!([
            null,
            [first, "done"],
            first,
            ["error:generic"],
            first,
            [cleared, "done"],
            cleared,
            ["error:generic"],
            [blanked, "done"],
            [first, "done"],
            [cleared, "done"],
            ["error:generic"],
            cleared,
            [picked, "done"],
            picked,
            [page, "done"],
            page,
            ["error:generic"],
            page
        ]),
        json!({
            (GET_SETTINGS): [words(&[0xc840bdc7]), words(&[0xc840bdc7])],
            (SET_TAB): [words(&[0xfc22dbd8, NO]), words(&[0xfc22dbd8, YES])],
            (SET_FOR_YOU): [language, off, skip, none],
            (GET_FEED): [save, keep, clear]
        }),
    )]);
}

#[test]
fn interest_selection_is_optimistic_and_restores_the_server_copy_on_failure() {
    let category = |flags: u32, id: u32, title: &str, emoji: Option<&str>, file: Option<i64>| {
        let mut data = words(&[0x6c4666e3, flags, id]);
        data.extend(text(title));
        if let Some(emoji) = emoji {
            data.extend(text(emoji));
        }
        if let Some(file) = file {
            data.extend(file.to_le_bytes());
        }
        data
    };
    let answer = |selected: &[u32]| {
        [
            words(&[0xecb62fa0]),
            vector(&[
                category(3, 1, "Science", Some("🔬"), Some(9_007_199_254_740_995)),
                category(0, 2, "Sport", None, None),
            ]),
            ints(selected),
        ]
        .concat()
    };
    let categories = json!([
        [1, "Science", "🔬", 9_007_199_254_740_995i64],
        [2, "Sport", null, null]
    ]);
    let with = |selected: Value| json!([categories, selected]);
    let set = |ids: &[u32]| [words(&[0x9f2958dc]), ints(ids)].concat();
    let fetch = words(&[0xba7a1dba, 0, 0]);
    check(vec![(
        json!([
            [
                "enqueue",
                CATEGORIES,
                [
                    "FIXTURE_REFUSED",
                    words(&[0x79cf2195]),
                    answer(&[2]),
                    answer(&[1])
                ]
            ],
            [
                "enqueue",
                SET_CATEGORIES,
                [
                    "FIXTURE_REFUSED",
                    words(&[YES]),
                    "FIXTURE_REFUSED",
                    "CATEGORY_ID_INVALID"
                ]
            ],
            ["interests"],
            ["setInterests", [8]],
            ["interests"],
            ["refreshInterests"],
            ["refreshInterests"],
            ["interests"],
            ["refreshInterests"],
            ["interests"],
            ["setInterests", [2, 1]],
            ["interests"],
            ["setInterests", [1]],
            ["interests"],
            ["setInterests", [44]],
            ["interests"]
        ]),
        json!([
            null,
            ["error:generic"],
            null,
            ["done"],
            ["done"],
            null,
            ["done"],
            with(json!([2])),
            ["done"],
            with(json!([2, 1])),
            ["error:generic"],
            with(json!([2, 1])),
            ["error:generic"],
            with(json!([1]))
        ]),
        json!({
            (CATEGORIES): [fetch, fetch, fetch, fetch],
            (SET_CATEGORIES): [set(&[8]), set(&[2, 1]), set(&[1]), set(&[44])]
        }),
    )]);
}

#[test]
fn a_refused_selection_does_not_undo_a_newer_one() {
    let answer = [words(&[0xecb62fa0]), vector(&[]), ints(&[2])].concat();
    let set = |ids: &[u32]| [words(&[0x9f2958dc]), ints(ids)].concat();
    check(vec![(
        json!([
            ["enqueue", CATEGORIES, [answer]],
            [
                "enqueue",
                SET_CATEGORIES,
                ["FIXTURE_REFUSED", words(&[YES])]
            ],
            ["refreshInterests"],
            ["setInterestsLater", [1]],
            ["setInterests", [3]],
            ["outcome"],
            ["interests"]
        ]),
        json!([["done"], ["done"], ["error:generic"], [[], [3]]]),
        json!({
            (CATEGORIES): [words(&[0xba7a1dba, 0, 0])],
            (SET_CATEGORIES): [set(&[1]), set(&[3])]
        }),
    )]);
}

#[test]
fn votes_need_a_stored_peer_and_report_only_transport_success() {
    check(vec![(
        json!([
            ["like", CHANNEL, 5],
            ["dislike", CHANNEL, 5],
            ["channels", channels()],
            ["enqueue", LIKE, [words(&[YES]), "FIXTURE_REFUSED"]],
            ["enqueue", DISLIKE, [words(&[NO]), "FIXTURE_REFUSED"]],
            ["like", CHANNEL, 5],
            ["like", CHANNEL, 6],
            ["dislike", CHANNEL, 7],
            ["dislike", CHANNEL, 8]
        ]),
        json!([false, false, true, false, true, false]),
        json!({
            (LIKE): [
                ([words(&[0x1b4b627e]), input_channel_peer(70), words(&[5])].concat()),
                ([words(&[0x1b4b627e]), input_channel_peer(70), words(&[6])].concat())
            ],
            (DISLIKE): [
                ([words(&[0x4d70175c]), input_channel_peer(70), words(&[7])].concat()),
                ([words(&[0x4d70175c]), input_channel_peer(70), words(&[8])].concat())
            ]
        }),
    )]);
}

#[test]
fn hidden_channels_keep_server_order_counts_and_limit_errors() {
    let peer = |id: u32| words(&[0xa2a5371e, id, 0]);
    let item = |id: u32, at: u32| [words(&[0xb1e5b0c4]), peer(id), words(&[at])].concat();
    let page = |count: u32, items: &[Bytes], chats: &[Bytes], next: &str| {
        [
            words(&[0x0a5c48fa, count]),
            vector(items),
            vector(chats),
            ints(&[]),
            text(next),
        ]
        .concat()
    };
    let first = page(
        9,
        &[item(81, 300), item(99, 200), item(80, 100)],
        &[channel(80, "Old", None), channel(81, "New", Some(1234))],
        "next",
    );
    let last = page(1, &[item(80, 100)], &[], "");
    let request = |flags: u32, query: Option<&str>, offset: &str, limit: u32| {
        let mut data = words(&[0xed7bf82b, flags]);
        if let Some(query) = query {
            data.extend(text(query));
        }
        data.extend(text(offset));
        data.extend(words(&[limit]));
        data
    };
    let hide = |id: u32, value: u32| words(&[0x1e9646f1, 0xf35aec28, id, 0, id + 2000, 0, value]);
    check(vec![(
        json!([
            ["enqueue", HIDDEN, [first, last, "FIXTURE_REFUSED"]],
            [
                "enqueue",
                HIDE,
                [words(&[YES]), "HIDDEN_CHANNELS_LIMIT", "FIXTURE_REFUSED"]
            ],
            ["hidden", null, "", 500],
            ["hidden", "ne", "next", 0],
            ["hidden", "", "", 7],
            ["hide", [2, 999], true],
            ["hide", [2, 80], true],
            ["hide", [2, 81], true],
            ["hide", [2, 81], false]
        ]),
        json!([
            [9, [[81, 300, 1234], [80, 100, null]], "next"],
            [1, [[80, 100, null]], null],
            null,
            ["error:generic"],
            ["done"],
            ["error:hiddenChannelsLimit"],
            ["error:generic"]
        ]),
        json!({
            (HIDDEN): [
                request(0, None, "", 100),
                request(1, Some("ne"), "next", 1),
                request(1, Some(""), "", 7)
            ],
            (HIDE): [hide(80, YES), hide(81, YES), hide(81, NO)]
        }),
    )]);
}

fn translated(items: &[(&str, bool)]) -> Bytes {
    let values: Vec<_> = items
        .iter()
        .map(|(body, bold)| {
            let entities = if *bold {
                vec![words(&[0xbd610bc9, 0, 2])]
            } else {
                vec![]
            };
            [words(&[0x751f3146]), text(body), vector(&entities)].concat()
        })
        .collect();
    [words(&[0x33db32f8]), vector(&values)].concat()
}

fn posts(ids: &[u32], language: &str) -> Bytes {
    let values: Vec<_> = ids
        .iter()
        .map(|id| [words(&[0x86083459]), input_channel_peer(70), words(&[*id])].concat())
        .collect();
    [words(&[0xe6d7795e]), vector(&values), text(language)].concat()
}

#[test]
fn translation_batches_twenty_posts_skips_current_ones_and_continues_after_a_failed_batch() {
    let mut actions = vec![
        json!(["channels", channels()]),
        json!(["message", CHANNEL, 1, "one", null, true]),
        json!(["message", CHANNEL, 2, "two", "fr", false]),
        json!(["message", CHANNEL, 30, "", null, false]),
        json!(["message", CHANNEL, 31, "current", "en", false]),
        json!(["message", [2, 71], 32, "no peer", null, false]),
    ];
    let mut ids = vec![json!([CHANNEL, 1]), json!([CHANNEL, 2])];
    for id in 3..=21 {
        actions.push(json!([
            "message",
            CHANNEL,
            id,
            format!("m{id}"),
            null,
            false
        ]));
        ids.push(json!([CHANNEL, id]));
    }
    ids.extend([
        json!([CHANNEL, 30]),
        json!([CHANNEL, 31]),
        json!([[2, 71], 32]),
        json!([CHANNEL, 404]),
    ]);
    actions.extend([
        json!([
            "enqueue",
            TRANSLATE,
            [
                translated(&[("uno", true), ("", false), ("tres", false)]),
                "FIXTURE_REFUSED"
            ]
        ]),
        json!(["translate", ids, "en"]),
        json!(["translated", CHANNEL, 1]),
        json!(["translated", CHANNEL, 2]),
        json!(["translated", CHANNEL, 3]),
        json!(["translated", CHANNEL, 4]),
        json!(["translated", CHANNEL, 21]),
        json!(["translated", CHANNEL, 31]),
    ]);
    let batch: Vec<u32> = (1..=20).collect();
    check(vec![(
        json!(actions),
        json!([
            ["done"],
            [3, "Sign", [["uno", "en", [[0, 2]]]]],
            [3, null, [["Old", "fr", []]]],
            [2, null, [["tres", "en", []]]],
            [2, null, []],
            [3, null, []],
            [7, null, [["Old", "en", []]]]
        ]),
        json!({(TRANSLATE): [posts(&batch, "en"), posts(&[21], "en")]}),
    )]);
}

#[test]
fn translation_batches_by_utf16_length_and_ignores_surplus_results() {
    let wide = "😀".repeat(8000);
    let long = "b".repeat(16001);
    check(vec![(
        json!([
            ["channels", channels()],
            ["message", CHANNEL, 1, wide, null, false],
            ["message", CHANNEL, 2, long, null, false],
            ["message", CHANNEL, 3, "c", null, false],
            [
                "enqueue",
                TRANSLATE,
                [
                    "FIXTURE_REFUSED",
                    translated(&[("B", false), ("C", false), ("surplus", false)])
                ]
            ],
            [
                "translate",
                [[CHANNEL, 1], [CHANNEL, 2], [CHANNEL, 3]],
                "de"
            ],
            ["translated", CHANNEL, 1],
            ["translated", CHANNEL, 2],
            ["translated", CHANNEL, 3]
        ]),
        json!([
            ["done"],
            [8000, null, []],
            [16001, null, [["B", "de", []]]],
            [1, null, [["C", "de", []]]]
        ]),
        json!({(TRANSLATE): [posts(&[1], "de"), posts(&[2, 3], "de")]}),
    )]);
}

#[test]
fn channel_counts_apply_archive_pin_exclusion_mute_and_category_rules() {
    let a: [i64; 2] = [2, 1];
    let b: [i64; 2] = [2, 2];
    let c: [i64; 2] = [2, 3];
    let group: [i64; 2] = [2, 4];
    let muted: [i64; 2] = [2, 5];
    let unlisted: [i64; 2] = [2, 6];
    let filter = |id: u32,
                  title: &str,
                  categories: u32,
                  flags: [bool; 3],
                  include: Value,
                  pinned: Value,
                  exclude: Value| {
        json!({"id": id, "title": title, "categories": categories, "excludeMuted": flags[0], "excludeRead": flags[1], "excludeArchived": flags[2], "include": include, "pinned": pinned, "exclude": exclude})
    };
    check(vec![(
        json!([
            ["counts"],
            [
                "channels",
                [
                    {"peer": a},
                    {"peer": b},
                    {"peer": c, "inNews": true},
                    {"peer": group, "group": true},
                    {"peer": muted},
                    {"peer": unlisted}
                ]
            ],
            ["list", a, 0, 100],
            ["list", b, 1, 90],
            ["list", c, 1, 80],
            ["list", group, 0, 70],
            ["list", muted, 0, 60],
            ["mute", muted],
            [
                "filters",
                [
                    filter(2, "Live", 8, [false, false, true], json!([]), json!([]), json!([])),
                    filter(3, "Picked", 0, [false, false, false], json!([a, b, unlisted]), json!([]), json!([])),
                    filter(4, "Quiet", 8, [true, true, false], json!([]), json!([]), json!([a])),
                    filter(5, "Muted", 0, [true, false, true], json!([muted, b]), json!([]), json!([])),
                    filter(6, "Pinned", 4, [true, false, true], json!([]), json!([b, muted]), json!([b])),
                    filter(7, "Groups", 4, [false, false, false], json!([]), json!([]), json!([]))
                ]
            ],
            ["counts"]
        ]),
        json!([
            [0, []],
            [
                1,
                [
                    [2, "Live", 2, false],
                    [3, "Picked", 2, false],
                    [4, "Quiet", 2, true],
                    [5, "Muted", 1, false],
                    [6, "Pinned", 2, false],
                    [7, "Groups", 0, false]
                ]
            ]
        ]),
        json!({}),
    )]);
}
