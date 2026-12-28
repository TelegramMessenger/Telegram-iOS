use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEARCH: &str = "messages.searchStickers";
const GET: &str = "messages.getStickers";
const WEBP: &str = "image/webp";
const WEBM: &str = "video/webm";
const TGS: &str = "application/x-tgsticker";
const INSTALLED: i32 = 1;
const BOTH: i32 = 3;
const HEART: &str = "❤";
const RED_HEART: &str = "❤️";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn document(id: i64, mime: &str, premium: bool, emoji: bool) -> Bytes {
    let mut data = [
        words(&[0x8fd4c4d8, if premium { 2 } else { 0 }]),
        long(id),
        long(id + 1000),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text(mime),
        long(150),
    ]
    .concat();
    if premium {
        data.extend(vector(vec![[
            words(&[0xde33b094, 0]),
            text("f"),
            words(&[32, 32, 6144]),
        ]
        .concat()]));
    }
    data.extend(words(&[2]));
    let attribute = [
        words(&[if emoji { 0xfd149899 } else { 0x6319d612 }, 0]),
        text("🙂"),
        words(&[0xffb62b95]),
    ]
    .concat();
    let name = [words(&[0x15590068]), text("fixture")].concat();
    data.extend(vector(vec![attribute, name]));
    data
}
fn sticker(id: i64) -> Bytes {
    document(id, WEBP, false, false)
}
fn webm(id: i64) -> Bytes {
    document(id, WEBM, false, false)
}
fn starred(id: i64) -> Bytes {
    document(id, WEBP, true, false)
}
fn emoji_document(id: i64) -> Bytes {
    document(id, WEBP, false, true)
}
fn missing(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}
fn found(files: Vec<Bytes>, hash: i64, next: Option<u32>) -> Bytes {
    [
        words(&[0x82c9e290, next.is_some() as u32]),
        words(next.as_slice()),
        long(hash),
        vector(files),
    ]
    .concat()
}
fn stickers(files: Vec<Bytes>, hash: i64) -> Bytes {
    [words(&[0x30a6ec7e]), long(hash), vector(files)].concat()
}
fn not_modified() -> Bytes {
    words(&[0xf1749a22])
}
fn query(q: &str, icon: &str, hash: i64, emoji: bool, language: &str, offset: u32) -> Bytes {
    [
        words(&[0x29b1c66a, emoji as u32]),
        text(q),
        text(icon),
        vector(vec![text(language)]),
        words(&[offset, 128]),
        long(hash),
    ]
    .concat()
}
fn get(icon: &str, hash: i64) -> Bytes {
    [words(&[0xd5a5d3a1]), text(icon), long(hash)].concat()
}
fn spec(id: i64, mime: &str, premium: bool, emoji: bool, alt: &str) -> Value {
    json!([id, mime, premium, emoji, alt, 5])
}
fn file(id: i64) -> Value {
    spec(id, WEBP, false, false, "🙂")
}
fn video(id: i64) -> Value {
    spec(id, WEBM, false, false, "🙂")
}
fn animated(id: i64) -> Value {
    spec(id, TGS, false, false, "🙂")
}
fn premium(id: i64) -> Value {
    spec(id, WEBP, true, false, "🙂")
}
fn emoji(id: i64) -> Value {
    spec(id, WEBP, false, true, "🙂")
}
fn said(id: i64, alt: &str) -> Value {
    spec(id, WEBP, false, false, alt)
}
fn pack(id: i64, title: &str, short: &str, items: Vec<(i32, Value, Vec<&str>)>) -> Value {
    let items: Vec<_> = items
        .into_iter()
        .map(|(index, file, keys)| json!([index, file, keys]))
        .collect();
    json!([id, title, short, items])
}
fn installed(namespace: i32, items: Vec<(Value, Vec<&str>)>) -> Value {
    let rows = items
        .into_iter()
        .enumerate()
        .map(|(index, (file, keys))| (index as i32, file, keys))
        .collect();
    json!([
        "install",
        namespace,
        [pack(80, "Fixture Set", "fixture_set", rows)]
    ])
}
fn sticker_pack(items: Vec<(Value, Vec<&str>)>) -> Value {
    installed(0, items)
}
fn emoji_pack(items: Vec<(Value, Vec<&str>)>) -> Value {
    installed(8, items)
}
fn saved(items: Vec<(Value, Vec<&str>)>) -> Value {
    let rows: Vec<_> = items
        .into_iter()
        .enumerate()
        .map(|(i, (file, strings))| json!([format!("saved-{i}"), "saved", file, strings]))
        .collect();
    json!(["list", "saved", rows])
}
fn media_rows(files: Vec<Value>) -> Value {
    json!(files
        .into_iter()
        .enumerate()
        .map(|(i, file)| json!([format!("sticker-{i}"), "media", file]))
        .collect::<Vec<_>>())
}
fn recent(files: Vec<Value>) -> Value {
    json!(["list", "recent", media_rows(files)])
}
fn configure(premium: bool, batch: i32, limit: i32, timeout: i32) -> Value {
    json!(["configure", 1000, premium, {
        "stickers_emoji_cache_time": timeout,
        "stickers_normal_by_emoji_per_premium_num": batch,
        "stickers_premium_by_emoji_num ": limit
    }, 1])
}
fn seed(emoji: bool, key: &str, files: Vec<Value>, hash: i64, age: i32) -> Value {
    json!(["seed", emoji, key, files, hash, age])
}
fn cache(emoji: bool, key: &str) -> Value {
    json!(["cache", emoji, key])
}
fn by_text(q: &str, icons: &[&str], language: &str, scope: i32) -> Value {
    json!(["stickers", q, icons, language, scope])
}
fn by_icon(icons: &[&str], scope: i32) -> Value {
    json!(["stickers", null, icons, "en", scope])
}
fn emoji_search(q: Option<&str>, icons: &[&str], language: &str, scope: i32) -> Value {
    json!(["emoji", q, icons, language, scope])
}
fn rows(items: &[(i64, &[&str])]) -> Value {
    json!(items
        .iter()
        .map(|(id, strings)| json!([id, strings]))
        .collect::<Vec<_>>())
}
fn last(items: Value) -> Value {
    json!([true, [[true, items]]])
}
fn twice(first: Value, second: Value) -> Value {
    json!([true, [[false, first], [true, second]]])
}
fn case(replies: Value, actions: Vec<Value>, trace: Value, wire: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"wire":wire}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-sticker_queries", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn offline(actions: Vec<Value>, trace: Value) -> (Value, Value) {
    case(json!({}), actions, trace, json!({}))
}

#[test]
fn text_search_interleaves_premium_batches_and_keeps_the_cache_on_zero_hash() {
    let search = by_text("phrase", &["smile"], "pt-BR", BOTH);
    let actions = vec![
        configure(true, 1, 0, 86400),
        saved(vec![(file(51), vec!["smileSaved"])]),
        recent(vec![said(52, "smileRecent")]),
        sticker_pack(vec![
            (premium(53), vec!["smile"]),
            (video(54), vec!["smile"]),
        ]),
        seed(
            false,
            "phrase",
            vec![file(51), premium(61), video(62), file(63)],
            190,
            0,
        ),
        search.clone(),
        cache(false, "phrase"),
        search,
    ];
    let fresh = found(
        vec![
            sticker(51),
            starred(71),
            webm(72),
            sticker(73),
            sticker(74),
            missing(99),
        ],
        0,
        None,
    );
    let replies = json!({(SEARCH):[fresh, "SEARCH_INVALID"]});
    let cached = rows(&[
        (51, &["smileSaved"]),
        (53, &["smile"]),
        (52, &["smile"]),
        (61, &[]),
        (54, &["smile"]),
        (62, &[]),
        (63, &[]),
        (62, &[]),
        (63, &[]),
    ]);
    let merged = rows(&[
        (51, &["smileSaved"]),
        (53, &["smile"]),
        (52, &["smile"]),
        (71, &[]),
        (54, &["smile"]),
        (72, &[]),
        (73, &[]),
        (74, &[]),
    ]);
    let trace = json!([
        twice(cached.clone(), merged),
        [190, [51, 61, 62, 63]],
        twice(cached.clone(), cached)
    ]);
    let request = query("phrase", "smile", 190, false, "pt-BR", 0);
    check(vec![case(
        replies,
        actions,
        trace,
        json!({(SEARCH):[request.clone(), request]}),
    )]);
}

#[test]
fn text_search_premium_layouts_and_empty_fallback_without_cache() {
    let search = by_text("phrase", &["smile"], "en", BOTH);
    let request = |hash| query("phrase", "smile", hash, false, "en", 0);
    let unbatched = {
        let actions = vec![
            configure(true, 0, 0, 86400),
            saved(vec![(premium(11), vec!["smile"])]),
            sticker_pack(vec![(file(12), vec!["smile"])]),
            seed(
                false,
                "phrase",
                vec![premium(21), file(22), video(23), premium(11)],
                6,
                0,
            ),
            search.clone(),
        ];
        let items = rows(&[
            (11, &["smile"]),
            (21, &[]),
            (12, &["smile"]),
            (23, &[]),
            (22, &[]),
            (23, &[]),
            (22, &[]),
        ]);
        let trace = json!([twice(items.clone(), items)]);
        case(
            json!({(SEARCH):["SEARCH_INVALID"]}),
            actions,
            trace,
            json!({(SEARCH):[request(6)]}),
        )
    };
    let fresh_unbatched = {
        let actions = vec![
            configure(true, 0, 0, 86400),
            saved(vec![
                (premium(11), vec!["smile"]),
                (file(12), vec!["smile"]),
            ]),
            search.clone(),
        ];
        let fresh = found(vec![sticker(33), starred(31)], 8, None);
        let trace = json!([twice(
            json!([]),
            rows(&[(11, &["smile"]), (31, &[]), (12, &["smile"]), (33, &[])])
        )]);
        case(
            json!({(SEARCH):[fresh]}),
            actions,
            trace,
            json!({(SEARCH):[request(0)]}),
        )
    };
    let ordinary = {
        let actions = vec![
            configure(true, 2, 0, 86400),
            sticker_pack(vec![(file(12), vec!["smile"])]),
            seed(false, "phrase", vec![file(22)], 6, 0),
            search.clone(),
            cache(false, "phrase"),
        ];
        let fresh = found(vec![sticker(31), webm(32)], 5, None);
        let trace = json!([
            twice(
                rows(&[(12, &["smile"]), (22, &[]), (22, &[])]),
                rows(&[(12, &["smile"]), (32, &[]), (31, &[])])
            ),
            [5, [31, 32]]
        ]);
        case(
            json!({(SEARCH):[fresh]}),
            actions,
            trace,
            json!({(SEARCH):[request(6)]}),
        )
    };
    let mostly_premium = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            saved(vec![
                (premium(11), vec!["smile"]),
                (premium(13), vec!["smile"]),
            ]),
            sticker_pack(vec![(file(12), vec!["smile"])]),
            seed(false, "phrase", vec![premium(21)], 6, 0),
            search.clone(),
        ];
        let items = rows(&[
            (12, &["smile"]),
            (11, &["smile"]),
            (13, &["smile"]),
            (21, &[]),
        ]);
        let trace = json!([twice(items.clone(), items)]);
        case(
            json!({(SEARCH):["SEARCH_INVALID"]}),
            actions,
            trace,
            json!({(SEARCH):[request(6)]}),
        )
    };
    let expired_visitor = {
        let actions = vec![
            configure(false, 2, 1, 60),
            saved(vec![
                (premium(11), vec!["smile"]),
                (file(12), vec!["smile"]),
            ]),
            seed(false, "phrase", vec![file(22)], 6, 120),
            search.clone(),
            by_text("phrase", &["smile"], "en", INSTALLED),
        ];
        let fresh = found(vec![starred(31), sticker(33), starred(34)], 0, None);
        let trace = json!([
            twice(
                json!([]),
                rows(&[(12, &["smile"]), (33, &[]), (11, &["smile"])])
            ),
            last(rows(&[(11, &["smile"]), (12, &["smile"])]))
        ]);
        case(
            json!({(SEARCH):[fresh]}),
            actions,
            trace,
            json!({(SEARCH):[request(0)]}),
        )
    };
    let cached_visitor = {
        let actions = vec![
            configure(false, 2, 1, 86400),
            saved(vec![
                (premium(11), vec!["smile"]),
                (file(12), vec!["smile"]),
            ]),
            seed(false, "phrase", vec![premium(21), premium(22)], 6, 0),
            search.clone(),
        ];
        let items = rows(&[(12, &["smile"]), (11, &["smile"])]);
        let trace = json!([twice(items.clone(), items)]);
        case(
            json!({(SEARCH):["SEARCH_INVALID"]}),
            actions,
            trace,
            json!({(SEARCH):[request(6)]}),
        )
    };
    let lost = {
        let actions = vec![saved(vec![(file(12), vec!["smile"])]), search.clone()];
        let trace = json!([twice(json!([]), json!([]))]);
        case(
            json!({(SEARCH):["SEARCH_INVALID"]}),
            actions,
            trace,
            json!({(SEARCH):[request(0)]}),
        )
    };
    check(vec![
        unbatched,
        fresh_unbatched,
        ordinary,
        mostly_premium,
        expired_visitor,
        cached_visitor,
        lost,
    ]);
}

#[test]
fn emoticon_search_normalizes_the_heart_and_caches_a_zero_hash() {
    let search = json!(["stickers", "", [HEART], "en", BOTH]);
    let actions = vec![
        configure(true, 0, 0, 86400),
        sticker_pack(vec![
            (premium(21), vec![RED_HEART]),
            (file(22), vec![RED_HEART]),
        ]),
        seed(false, RED_HEART, vec![premium(31), animated(32)], 630, 0),
        search.clone(),
        cache(false, RED_HEART),
        cache(false, HEART),
        search,
    ];
    let fresh = stickers(
        vec![
            sticker(21),
            sticker(41),
            starred(42),
            document(43, TGS, false, false),
        ],
        0,
    );
    let replies = json!({(GET):[fresh, not_modified()]});
    let heart: &[&str] = &[RED_HEART];
    let merged = rows(&[(21, heart), (42, &[]), (22, heart), (43, &[]), (41, &[])]);
    let again = rows(&[
        (21, heart),
        (42, &[]),
        (22, heart),
        (43, &[]),
        (41, &[]),
        (43, &[]),
        (41, &[]),
    ]);
    let trace = json!([
        twice(
            rows(&[(21, heart), (31, &[]), (22, heart), (32, &[]), (32, &[])]),
            merged
        ),
        [0, [21, 41, 42, 43]],
        null,
        twice(again.clone(), again)
    ]);
    let wire = json!({(GET):[get(RED_HEART, 630), get(RED_HEART, 0)]});
    check(vec![case(replies, actions, trace, wire)]);
}

#[test]
fn emoticon_search_keeps_local_groups_and_lays_out_premium_results() {
    let search = by_icon(&["🙂"], BOTH);
    let visitor = {
        let actions = vec![
            configure(false, 2, 1, 86400),
            saved(vec![
                (premium(11), vec!["🙂favourite"]),
                (file(12), vec!["🙂saved"]),
            ]),
            sticker_pack(vec![
                (premium(13), vec!["🙂"]),
                (video(14), vec!["🙂"]),
                (file(15), vec!["🙂"]),
            ]),
            recent(vec![spec(16, WEBP, true, false, "🙂")]),
            by_icon(&["🙂"], 0),
            search.clone(),
        ];
        let fresh = stickers(vec![sticker(12), sticker(17), webm(18), starred(19)], 5);
        let trace = json!([
            last(json!([])),
            twice(
                json!([]),
                rows(&[
                    (12, &["🙂saved"]),
                    (14, &["🙂"]),
                    (15, &["🙂"]),
                    (18, &[]),
                    (17, &[]),
                    (11, &["🙂favourite"])
                ])
            )
        ]);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 0)]}),
        )
    };
    let batched = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            saved(vec![(premium(11), vec!["🙂"])]),
            sticker_pack(vec![(file(12), vec!["🙂"])]),
            search.clone(),
        ];
        let fresh = stickers(vec![starred(31), sticker(32), webm(33), sticker(34)], 5);
        let trace = json!([twice(
            json!([]),
            rows(&[
                (12, &["🙂"]),
                (11, &["🙂"]),
                (33, &[]),
                (31, &[]),
                (32, &[]),
                (34, &[])
            ])
        )]);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 0)]}),
        )
    };
    let mostly_premium = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            saved(vec![(premium(11), vec!["🙂"]), (premium(13), vec!["🙂"])]),
            sticker_pack(vec![(file(12), vec!["🙂"])]),
            search.clone(),
        ];
        let fresh = stickers(vec![starred(31)], 5);
        let trace = json!([twice(
            json!([]),
            rows(&[(12, &["🙂"]), (11, &["🙂"]), (13, &["🙂"]), (31, &[])])
        )]);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 0)]}),
        )
    };
    let ordinary = {
        let actions = vec![
            configure(true, 2, 0, 86400),
            sticker_pack(vec![(file(12), vec!["🙂"])]),
            search.clone(),
        ];
        let fresh = stickers(vec![sticker(32)], 5);
        let trace = json!([twice(json!([]), rows(&[(12, &["🙂"]), (32, &[])]))]);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 0)]}),
        )
    };
    check(vec![visitor, batched, mostly_premium, ordinary]);
}

#[test]
fn legacy_emoji_uses_installed_charms_cache_and_text_replies() {
    let exact = {
        let actions = vec![
            emoji_pack(vec![
                (emoji(31), vec![RED_HEART, "exact"]),
                (emoji(32), vec![HEART]),
                (emoji(33), vec!["❤️more"]),
                (emoji(34), vec![""]),
            ]),
            sticker_pack(vec![(file(39), vec![RED_HEART])]),
            seed(true, "", vec![emoji(34), emoji(35), emoji(35)], 999, 0),
            emoji_search(None, &[HEART], "en", INSTALLED),
            emoji_search(None, &[""], "en", BOTH),
            emoji_search(Some("unused"), &[RED_HEART], "en", 0),
        ];
        let heart = rows(&[(31, &[RED_HEART, "exact"])]);
        let trace = json!([
            last(heart),
            last(rows(&[(34, &[""]), (35, &[])])),
            last(json!([]))
        ]);
        offline(actions, trace)
    };
    let remote = {
        let search = emoji_search(Some("emoji words"), &[HEART], "fr", BOTH);
        let actions = vec![
            configure(false, 2, 0, 60),
            emoji_pack(vec![(emoji(31), vec![RED_HEART])]),
            seed(true, "emoji words", vec![emoji(39)], 999, 120),
            search.clone(),
            cache(true, "emoji words"),
            search,
        ];
        let fresh = found(
            vec![
                emoji_document(31),
                missing(99),
                emoji_document(32),
                emoji_document(32),
                emoji_document(33),
            ],
            0,
            None,
        );
        let trace = json!([
            twice(
                rows(&[(31, &[RED_HEART])]),
                rows(&[(31, &[RED_HEART]), (32, &[]), (33, &[])])
            ),
            [0, [31, 32, 32, 33]],
            twice(
                rows(&[(31, &[RED_HEART]), (32, &[]), (33, &[])]),
                rows(&[(31, &[RED_HEART]), (32, &[]), (33, &[])])
            )
        ]);
        let request = query("emoji words", RED_HEART, 0, true, "fr", 0);
        case(
            json!({(SEARCH):[fresh, "SEARCH_INVALID"]}),
            actions,
            trace,
            json!({(SEARCH):[request.clone(), request]}),
        )
    };
    check(vec![exact, remote]);
}
