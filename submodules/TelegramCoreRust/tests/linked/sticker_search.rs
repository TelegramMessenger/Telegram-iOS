use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEARCH: &str = "messages.searchStickers";
const RESOLVE: &str = "contacts.resolveUsername";
const INLINE: &str = "messages.getInlineBotResults";
const WEBP: &str = "image/webp";
const WEBM: &str = "video/webm";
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
fn spec(id: i64, mime: &str, premium: bool, emoji: bool, alt: &str) -> Value {
    json!([id, mime, premium, emoji, alt, 5])
}
fn file(id: i64) -> Value {
    spec(id, WEBP, false, false, "🙂")
}
fn video(id: i64) -> Value {
    spec(id, WEBM, false, false, "🙂")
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
fn group(identifiers: &[&str], kind: i32) -> Value {
    json!({"id":1,"title":"Fixture category","identifiers":identifiers,"kind":kind})
}
fn context(emoji: bool, q: Option<&str>, icons: &[&str], scope: i32) -> Value {
    json!(["context", emoji, q, icons, "en", scope])
}
fn states(emoji: bool) -> Value {
    json!(["states", emoji])
}
fn more(emoji: bool) -> Value {
    json!(["more", emoji])
}
fn rows(items: &[(i64, &[&str])]) -> Value {
    json!(items
        .iter()
        .map(|(id, strings)| json!([id, strings]))
        .collect::<Vec<_>>())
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
    let actual = crate::common::batch("linked-sticker_search", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn offline(actions: Vec<Value>, trace: Value) -> (Value, Value) {
    case(json!({}), actions, trace, json!({}))
}
fn catalog() -> [Value; 2] {
    let one = |index, id| (index, file(id), vec!["🙂"]);
    [
        json!([
            "install",
            0,
            [
                pack(12, "Garden Crew", "CaF_Remote", vec![]),
                pack(13, "Decaf Toast", "toast", vec![one(0, 130)]),
                pack(
                    11,
                    "Winter   CaFe Friends",
                    "winter",
                    vec![one(0, 110), one(2, 112)]
                ),
                pack(14, "Café Noon", "cafe_noon", vec![one(0, 140)])
            ]
        ]),
        json!([
            "install",
            8,
            [
                pack(11, "Spark Café", "spark", vec![one(0, 210)]),
                pack(22, "Night Symbols", "night", vec![one(0, 220), one(1, 221)]),
                pack(23, "Weather", "caf_weather", vec![])
            ]
        ]),
    ]
}

#[test]
fn found_items_compare_media_and_ordered_search_terms() {
    let equal = |file: Value, terms: &[&str]| {
        json!(["equal", self::file(11), ["🙂", "smile"], file, terms])
    };
    check(vec![offline(
        vec![
            equal(file(11), &["🙂", "smile"]),
            equal(file(12), &["🙂", "smile"]),
            equal(video(11), &["🙂", "smile"]),
            equal(file(11), &["smile", "🙂"]),
            equal(file(11), &["🙂", "smile", "smile"]),
        ],
        json!([true, false, false, false, false]),
    )]);
}

#[test]
fn installed_set_search_matches_title_words_or_short_name_prefixes_per_namespace() {
    let [stickers_catalog, emoji_catalog] = catalog();
    let entry = |collection: i32, id: i64, index: i32, item: i64| {
        json!([collection, id, index, item, item])
    };
    let mut actions = vec![stickers_catalog, emoji_catalog];
    actions.extend(
        [
            ("sets", "CAF"),
            ("sets", "afe"),
            ("sets", "Fri"),
            ("emojiSets", "cAF"),
            ("emojiSets", "CAFÉ"),
            ("emojiSets", ""),
            ("emojiSets", "winter"),
        ]
        .map(|(op, q)| json!([op, q])),
    );
    actions.push(json!(["merge", "winter", "night"]));
    actions.push(json!(["replace", 0, 11, [[4, file(911), ["🙂"]]]]));
    actions.push(json!(["sets", "winter"]));
    let trace = json!([
        [
            [
                [0, 12, "Garden Crew", null, true],
                [0, 11, "Winter   CaFe Friends", 110, true],
                [0, 14, "Café Noon", 140, true]
            ],
            [
                entry(1, 11, 0, 110),
                entry(1, 11, 2, 112),
                entry(2, 14, 0, 140)
            ]
        ],
        [[], []],
        [
            [[0, 11, "Winter   CaFe Friends", 110, true]],
            [entry(0, 11, 0, 110), entry(0, 11, 2, 112)]
        ],
        [
            [
                [8, 11, "Spark Café", 210, true],
                [8, 23, "Weather", null, true]
            ],
            [entry(0, 11, 0, 210)]
        ],
        [[[8, 11, "Spark Café", 210, true]], [entry(0, 11, 0, 210)]],
        [
            [
                [8, 11, "Spark Café", 210, true],
                [8, 22, "Night Symbols", 220, true],
                [8, 23, "Weather", null, true]
            ],
            [
                entry(0, 11, 0, 210),
                entry(1, 22, 0, 220),
                entry(1, 22, 1, 221)
            ]
        ],
        [[], []],
        [
            [[0, 11], [8, 22]],
            [[0, 0, 110], [0, 0, 112], [0, 8, 220], [0, 8, 221]]
        ],
        [
            [[0, 11, "Winter   CaFe Friends", 911, true]],
            [entry(0, 11, 4, 911)]
        ]
    ]);
    check(vec![offline(actions, trace)]);
}

#[test]
fn sticker_context_publishes_local_cached_and_remote_pages_then_stops_on_page_error() {
    let start = context(false, Some("phrase"), &["smile"], BOTH);
    let premium_user = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            saved(vec![
                (premium(11), vec!["smile1"]),
                (file(12), vec!["smile2", "x"]),
                (file(13), vec!["no"]),
            ]),
            recent(vec![said(14, "smile")]),
            sticker_pack(vec![
                (premium(15), vec!["smile"]),
                (video(16), vec!["smile"]),
                (file(17), vec!["smile"]),
                (file(14), vec!["smile"]),
            ]),
            seed(
                false,
                "phrase",
                vec![premium(21), file(22), video(23), premium(11), file(22)],
                90,
                0,
            ),
            start.clone(),
            states(false),
            more(false),
            states(false),
            more(false),
            states(false),
            cache(false, "phrase"),
        ];
        let first = found(
            vec![starred(31), webm(32), sticker(33), sticker(17), missing(99)],
            44,
            Some(7),
        );
        let local: [(i64, &[&str]); 4] = [
            (12, &["smile2", "x"]),
            (11, &["smile1"]),
            (14, &["smile"]),
            (15, &["smile"]),
        ];
        let temp = rows(&[
            local[0],
            local[1],
            local[2],
            local[3],
            (16, &["smile"]),
            (21, &[]),
            (17, &["smile"]),
            (23, &[]),
            (22, &[]),
        ]);
        let merged = rows(&[
            local[0],
            local[1],
            local[2],
            local[3],
            (16, &["smile"]),
            (31, &[]),
            (17, &["smile"]),
            (32, &[]),
            (33, &[]),
        ]);
        let trace = json!([
            [
                [[], false, true],
                [temp, false, true],
                [merged, true, false]
            ],
            [[merged, true, true], [merged, false, false]],
            [[merged, false, false]],
            [44, [31, 32, 33, 17]]
        ]);
        let wire = json!({(SEARCH):[query("phrase", "smile", 90, false, "en", 0), query("phrase", "smile", 0, false, "en", 7)]});
        case(
            json!({(SEARCH):[first, "SEARCH_INVALID"]}),
            actions,
            trace,
            wire,
        )
    };
    let visitor = {
        let actions = vec![
            configure(false, 2, 1, 86400),
            saved(vec![(premium(43), vec!["smile"])]),
            recent(vec![
                spec(41, WEBP, true, false, "smile"),
                spec(42, WEBM, false, false, "smile"),
            ]),
            sticker_pack(vec![
                (premium(44), vec!["smile"]),
                (file(45), vec!["smile"]),
            ]),
            start.clone(),
            states(false),
            cache(false, "phrase"),
        ];
        let first = found(vec![starred(46), sticker(47)], 0, None);
        let local = rows(&[
            (43, &["smile"]),
            (42, &["smile"]),
            (44, &["smile"]),
            (45, &["smile"]),
        ]);
        let merged = rows(&[
            (42, &["smile"]),
            (45, &["smile"]),
            (47, &[]),
            (43, &["smile"]),
        ]);
        let trace = json!([
            [
                [[], false, true],
                [local, false, true],
                [merged, false, false]
            ],
            null
        ]);
        case(
            json!({(SEARCH):[first]}),
            actions,
            trace,
            json!({(SEARCH):[query("phrase", "smile", 0, false, "en", 0)]}),
        )
    };
    let layout = |batch: i32,
                  saved_items: Vec<(Value, Vec<&str>)>,
                  reply: Bytes,
                  local: Value,
                  merged: Value| {
        let actions = vec![
            configure(true, batch, 0, 60),
            saved(saved_items),
            seed(false, "phrase", vec![file(99)], 90, 120),
            start.clone(),
            states(false),
        ];
        let trace = json!([[
            [[], false, true],
            [local, false, true],
            [merged, false, false]
        ]]);
        case(
            json!({(SEARCH):[reply]}),
            actions,
            trace,
            json!({(SEARCH):[query("phrase", "smile", 0, false, "en", 0)]}),
        )
    };
    let both = vec![(file(12), vec!["smile"]), (premium(11), vec!["smile"])];
    let unbatched = layout(
        0,
        both,
        found(vec![starred(31), sticker(33)], 1, None),
        rows(&[(12, &["smile"]), (11, &["smile"])]),
        rows(&[(11, &["smile"]), (31, &[]), (12, &["smile"]), (33, &[])]),
    );
    let ordinary = layout(
        2,
        vec![(file(12), vec!["smile"])],
        found(vec![sticker(33), webm(34)], 1, None),
        rows(&[(12, &["smile"])]),
        rows(&[(12, &["smile"]), (34, &[]), (33, &[])]),
    );
    let mostly_premium = layout(
        1,
        vec![
            (premium(11), vec!["smile"]),
            (premium(13), vec!["smile"]),
            (file(12), vec!["smile"]),
        ],
        found(vec![], 1, None),
        rows(&[(11, &["smile"]), (13, &["smile"]), (12, &["smile"])]),
        rows(&[(12, &["smile"]), (11, &["smile"]), (13, &["smile"])]),
    );
    check(vec![
        premium_user,
        visitor,
        unbatched,
        ordinary,
        mostly_premium,
    ]);
}

#[test]
fn sticker_and_emoji_contexts_without_remote_pages_ignore_load_more() {
    let run = |emoji: bool, q: Option<&str>, scope: i32, items: Value| {
        let actions = vec![
            saved(vec![(file(12), vec!["smile"])]),
            emoji_pack(vec![(self::emoji(61), vec!["smile"])]),
            context(emoji, q, &["smile"], scope),
            states(emoji),
            more(emoji),
            states(emoji),
        ];
        let loaded = json!([items, false, false]);
        let first = if scope == 0 {
            json!([loaded])
        } else {
            json!([[[], false, true], loaded])
        };
        let trace = json!([first, [loaded]]);
        offline(actions, trace)
    };
    let local = rows(&[(12, &["smile"])]);
    check(vec![
        run(false, Some("phrase"), INSTALLED, local.clone()),
        run(false, None, INSTALLED, local.clone()),
        run(false, Some(""), INSTALLED, local),
        run(false, Some("phrase"), 0, json!([])),
        run(true, Some("phrase"), INSTALLED, json!([61])),
        run(true, None, INSTALLED, json!([61])),
    ]);
}

#[test]
fn emoji_context_merges_cache_uniquely_keeps_it_on_error_and_closes_pagination() {
    let failing = {
        let actions = vec![
            emoji_pack(vec![
                (emoji(61), vec![RED_HEART]),
                (emoji(62), vec!["other"]),
            ]),
            seed(
                true,
                "context",
                vec![emoji(61), emoji(63), emoji(63)],
                77,
                0,
            ),
            context(true, Some("context"), &[HEART], BOTH),
            states(true),
        ];
        let trace = json!([[
            [[], false, true],
            [[61, 63], false, true],
            [[61, 63], false, false]
        ]]);
        let wire = json!({(SEARCH):[query("context", RED_HEART, 77, true, "en", 0)]});
        case(json!({(SEARCH):["SEARCH_INVALID"]}), actions, trace, wire)
    };
    let paging = {
        let actions = vec![
            configure(false, 2, 0, 60),
            emoji_pack(vec![
                (emoji(21), vec![RED_HEART]),
                (emoji(21), vec![RED_HEART]),
                (emoji(22), vec!["other"]),
            ]),
            seed(true, "context", vec![emoji(99)], 898, 120),
            context(true, Some("context"), &[HEART], INSTALLED),
            states(true),
            context(true, Some("context"), &[HEART], BOTH),
            states(true),
            more(true),
            states(true),
            cache(true, "context"),
        ];
        let page = found(
            vec![emoji_document(21), missing(22), emoji_document(23)],
            49,
            Some(4),
        );
        let unchanged = words(&[0x6010c534, 0]);
        let trace = json!([
            [[[], false, true], [[21], false, false]],
            [
                [[], false, true],
                [[21], false, true],
                [[21, 23], true, false]
            ],
            [[[21, 23], true, true], [[21, 23], false, false]],
            [49, [21, 23]]
        ]);
        let wire = json!({(SEARCH):[
            query("context", RED_HEART, 0, true, "en", 0),
            query("context", RED_HEART, 0, true, "en", 4)
        ]});
        case(json!({(SEARCH):[page, unchanged]}), actions, trace, wire)
    };
    check(vec![failing, paging]);
}

#[test]
fn greeting_sticker_waits_for_a_non_empty_list_and_rejects_other_entries() {
    let list = |rows: Value| json!(["list", "greeting", rows]);
    let actions = vec![
        list(json!([["one", "media", video(55)]])),
        json!(["greeting"]),
        list(json!([["wrong", "group", group(&["🙂"], 0)]])),
        json!(["greeting"]),
        json!(["greetingLater", [["later", "media", file(56)]]]),
    ];
    let trace = json!([[55, true, []], null, [[56, true]]]);
    check(vec![offline(actions, trace)]);
}

#[test]
fn gif_search_uses_the_configured_bot_and_reuses_the_resolved_peer_after_errors() {
    let bot = [
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(11),
        long(1011),
        text("GIF Bot"),
        words(&[1]),
    ]
    .concat();
    let resolved = [
        words(&[0x7f077ad9, 0x59511722]),
        long(11),
        vector(vec![]),
        vector(vec![bot]),
    ]
    .concat();
    let message = [words(&[0x8c7f65e2, 0]), text("GIF")].concat();
    let item = [words(&[0x11965f3a, 0]), text("gif-1"), text("gif"), message].concat();
    let results = [
        words(&[0xe021f2f6, 3]),
        long(9_007_199_254_740_993),
        text("cursor/2"),
        vector(vec![item]),
        words(&[0]),
        vector(vec![]),
    ]
    .concat();
    let actions = vec![
        json!(["gifBot", [1000], "@fixture_gif"]),
        json!(["gif", "dance", "cursor/1"]),
        json!(["gif", "dance", "cursor/2"]),
    ];
    let page = json!([
        "dance",
        11,
        1000,
        9_007_199_254_740_993_i64,
        "cursor/2",
        "media",
        [["gif-1", "gif"]]
    ]);
    let trace = json!([[true, [page]], [true, [null]]]);
    let prefix = [words(&[0x514e999d, 0, 0xf21158c6]), long(11), long(1011)].concat();
    let target = [words(&[0xdde8a54c]), long(1000), long(2000), text("dance")].concat();
    let lookup = |name: &str| [words(&[0x725afbbc, 0]), text(name)].concat();
    let inline = |offset: &str| [prefix.clone(), target.clone(), text(offset)].concat();
    let wire = json!({
        (RESOLVE):[lookup("fixture_gif")],
        (INLINE):[inline("cursor/1"), inline("cursor/2")]
    });
    let configured = case(
        json!({(RESOLVE):[resolved], (INLINE):[results, "BOT_INLINE_DISABLED"]}),
        actions,
        trace,
        wire,
    );
    let unresolved = case(
        json!({(RESOLVE):["USERNAME_NOT_OCCUPIED"], (INLINE):[]}),
        vec![json!(["gif", "dance", ""])],
        json!([[true, []]]),
        json!({(RESOLVE):[lookup("gif")], (INLINE):[]}),
    );
    check(vec![configured, unresolved]);
}
