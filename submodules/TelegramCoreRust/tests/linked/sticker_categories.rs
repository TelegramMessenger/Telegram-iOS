use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "messages.getStickers";
const WEBP: &str = "image/webp";
const WEBM: &str = "video/webm";
const TGS: &str = "application/x-tgsticker";
const INSTALLED: i32 = 1;
const REMOTE: i32 = 2;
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
fn missing(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}
fn stickers(files: Vec<Bytes>, hash: i64) -> Bytes {
    [words(&[0x30a6ec7e]), long(hash), vector(files)].concat()
}
fn not_modified() -> Bytes {
    words(&[0xf1749a22])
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
fn category(identifiers: &[&str], kind: i32, scope: i32) -> Value {
    json!(["category", group(identifiers, kind), scope])
}
fn by_icon(icons: &[&str], scope: i32) -> Value {
    json!(["stickers", null, icons, "en", scope])
}
fn emoji_search(q: Option<&str>, icons: &[&str], language: &str, scope: i32) -> Value {
    json!(["emoji", q, icons, language, scope])
}
fn context(emoji: bool, q: Option<&str>, icons: &[&str], scope: i32) -> Value {
    json!(["context", emoji, q, icons, "en", scope])
}
fn states(emoji: bool) -> Value {
    json!(["states", emoji])
}
fn plain(ids: &[i64]) -> Value {
    json!(ids.iter().map(|id| json!([id, []])).collect::<Vec<_>>())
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
    let actual = crate::common::batch("linked-sticker_categories", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn offline(actions: Vec<Value>, trace: Value) -> (Value, Value) {
    case(json!({}), actions, trace, json!({}))
}

#[test]
fn category_uses_both_heart_keys_but_only_the_first_labelled_recent_sticker() {
    let local_heart = spec(16, WEBP, false, false, "🙂");
    let mut local_heart = local_heart.as_array().unwrap().clone();
    local_heart[5] = json!(8);
    let actions = vec![
        saved(vec![
            (file(11), vec!["❤️favorite", "saved"]),
            (file(19), vec!["unrelated"]),
        ]),
        recent(vec![
            spec(12, WEBM, false, false, "❤️extra"),
            said(18, "❤️ignored"),
        ]),
        sticker_pack(vec![
            (file(11), vec![RED_HEART]),
            (premium(13), vec![HEART]),
            (animated(14), vec![RED_HEART]),
            (file(15), vec![HEART]),
            (json!(local_heart), vec![RED_HEART]),
            (file(17), vec!["other"]),
        ]),
        category(&[HEART], 1, INSTALLED),
        by_icon(&[HEART], INSTALLED),
        category(&[HEART], 0, 0),
        by_icon(&[HEART], 0),
        emoji_search(None, &[HEART], "en", 0),
    ];
    let trace = json!([
        last(rows(&[
            (11, &["❤️favorite", "saved"]),
            (12, &[RED_HEART]),
            (13, &[HEART]),
            (14, &[RED_HEART]),
            (15, &[HEART])
        ])),
        last(rows(&[
            (11, &["❤️favorite", "saved"]),
            (12, &[RED_HEART]),
            (14, &[RED_HEART])
        ])),
        last(json!([])),
        last(json!([])),
        last(json!([]))
    ]);
    let ignored = vec![
        recent(vec![said(21, "zzz"), said(22, RED_HEART)]),
        category(&[RED_HEART], 0, INSTALLED),
        by_icon(&[RED_HEART], INSTALLED),
    ];
    let unlabelled = vec![
        recent(vec![
            spec(23, WEBP, false, true, RED_HEART),
            said(24, RED_HEART),
        ]),
        by_icon(&[RED_HEART], INSTALLED),
        category(&[RED_HEART], 0, INSTALLED),
        context(false, Some("phrase"), &[RED_HEART], INSTALLED),
        states(false),
    ];
    check(vec![
        offline(actions, trace),
        offline(ignored, json!([last(json!([])), last(json!([]))])),
        offline(
            unlabelled,
            json!([
                last(rows(&[(24, &[RED_HEART])])),
                last(rows(&[(24, &[RED_HEART])])),
                [
                    [[], false, true],
                    [rows(&[(24, &[RED_HEART])]), false, false]
                ]
            ]),
        ),
    ]);
}

#[test]
fn premium_category_collects_every_premium_source_without_transport() {
    let actions = |premium_user: bool| {
        vec![
            configure(premium_user, 2, 0, 86400),
            saved(vec![
                (premium(11), vec!["favorite"]),
                (file(18), vec!["premium"]),
            ]),
            recent(vec![spec(12, WEBM, true, false, "🙂")]),
            json!([
                "list",
                "premium",
                [
                    ["a", "media", premium(11)],
                    ["b", "group", group(&["token"], 0)],
                    ["c", "media", premium(13)],
                    ["d", "media", premium(14)],
                    ["e", "media", animated(15)],
                    ["f", "media", file(16)],
                    ["g", "media", video(19)]
                ]
            ]),
            sticker_pack(vec![
                (premium(12), vec!["duplicate"]),
                (premium(13), vec!["installed"]),
                (file(17), vec!["premium"]),
            ]),
            category(&["token"], 2, BOTH),
            category(&["token"], 2, REMOTE),
        ]
    };
    let owner = rows(&[
        (11, &["favorite"]),
        (12, &["token"]),
        (13, &[]),
        (14, &[]),
        (15, &[]),
        (19, &[]),
        (16, &[]),
    ]);
    let visitor = rows(&[
        (11, &["favorite"]),
        (12, &[]),
        (13, &[]),
        (14, &[]),
        (15, &[]),
        (19, &[]),
        (16, &[]),
    ]);
    check(vec![
        offline(actions(true), json!([last(owner), last(json!([]))])),
        offline(actions(false), json!([last(visitor), last(json!([]))])),
    ]);
}

#[test]
fn category_network_stores_fresh_files_and_duplicates_cached_stickers_on_fallback() {
    let group = category(&["🙃", "🙂"], 0, REMOTE);
    let actions = vec![
        configure(true, 0, 0, 86400),
        seed(false, "🙃🙂", vec![file(21), premium(22)], -333, 0),
        seed(false, "🙂🙃", vec![file(99)], 999, 0),
        group.clone(),
        cache(false, "🙃🙂"),
        cache(false, "🙂🙃"),
        group.clone(),
        group,
    ];
    let fresh = stickers(vec![sticker(31), starred(32), webm(33), missing(99)], 444);
    let replies = json!({(GET):[fresh, not_modified(), "STICKERSET_INVALID"]});
    let fallback = plain(&[32, 33, 31, 33, 31]);
    let trace = json!([
        twice(plain(&[22, 21, 21]), plain(&[32, 33, 31])),
        [444, [31, 32, 33]],
        [999, [99]],
        twice(fallback.clone(), fallback.clone()),
        twice(fallback.clone(), fallback)
    ]);
    let wire = json!({(GET):[get("🙃🙂", -333), get("🙃🙂", 444), get("🙃🙂", 444)]});
    check(vec![case(replies, actions, trace, wire)]);
}

#[test]
fn category_stale_cache_sends_zero_and_non_premium_results_are_capped() {
    let group = category(&[HEART], 0, BOTH);
    let actions = vec![
        configure(false, 2, 1, 60),
        seed(false, RED_HEART, vec![file(21), premium(22)], -333, 120),
        recent(vec![
            spec(60, WEBP, true, false, RED_HEART),
            said(61, RED_HEART),
        ]),
        sticker_pack(vec![
            (premium(62), vec![RED_HEART]),
            (file(63), vec![HEART]),
        ]),
        group.clone(),
        group,
    ];
    let fresh = stickers(vec![starred(64), webm(65), sticker(66)], 47);
    let replies = json!({(GET):[fresh, "STICKERSET_INVALID"]});
    let cached = rows(&[
        (61, &[RED_HEART]),
        (63, &[HEART]),
        (65, &[]),
        (66, &[]),
        (65, &[]),
        (66, &[]),
        (62, &[RED_HEART]),
    ]);
    let trace = json!([
        twice(
            json!([]),
            rows(&[
                (61, &[RED_HEART]),
                (63, &[HEART]),
                (65, &[]),
                (66, &[]),
                (62, &[RED_HEART])
            ])
        ),
        twice(cached.clone(), cached)
    ]);
    let wire = json!({(GET):[get(RED_HEART, 0), get(RED_HEART, 47)]});
    check(vec![case(replies, actions, trace, wire)]);
}

#[test]
fn category_premium_batches_interleave_cached_and_fresh_files() {
    let basic = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            sticker_pack(vec![(file(11), vec!["🙂"]), (premium(12), vec!["🙂"])]),
            seed(false, "🙂", vec![file(21), premium(22)], 18, 0),
            category(&["🙂"], 0, BOTH),
            cache(false, "🙂"),
        ];
        let fresh = stickers(vec![starred(31), sticker(32), webm(33), sticker(34)], 19);
        let trace = json!([
            twice(
                rows(&[
                    (11, &["🙂"]),
                    (12, &["🙂"]),
                    (21, &[]),
                    (22, &[]),
                    (21, &[])
                ]),
                rows(&[
                    (11, &["🙂"]),
                    (12, &["🙂"]),
                    (33, &[]),
                    (31, &[]),
                    (32, &[]),
                    (34, &[])
                ])
            ),
            [19, [31, 32, 33, 34]]
        ]);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 18)]}),
        )
    };
    let unbatched = {
        let actions = vec![
            configure(true, 0, 0, 86400),
            sticker_pack(vec![(premium(12), vec!["🙂"]), (file(13), vec!["🙂"])]),
            seed(false, "🙂", vec![premium(22), file(23), premium(12)], 5, 0),
            category(&["🙂"], 0, BOTH),
        ];
        let trace = json!([twice(
            rows(&[
                (12, &["🙂"]),
                (22, &[]),
                (13, &["🙂"]),
                (23, &[]),
                (23, &[])
            ]),
            rows(&[(12, &["🙂"]), (31, &[]), (13, &["🙂"]), (32, &[])])
        )]);
        let fresh = stickers(vec![starred(31), sticker(32), sticker(13)], 7);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 5)]}),
        )
    };
    let ordinary = {
        let actions = vec![
            configure(true, 2, 0, 86400),
            sticker_pack(vec![(file(13), vec!["🙂"])]),
            seed(false, "🙂", vec![file(23), video(24)], 5, 0),
            category(&["🙂"], 0, BOTH),
        ];
        let trace = json!([twice(
            rows(&[(13, &["🙂"]), (24, &[]), (23, &[]), (24, &[]), (23, &[])]),
            rows(&[(13, &["🙂"]), (33, &[]), (32, &[])])
        )]);
        let fresh = stickers(vec![sticker(32), webm(33)], 7);
        case(
            json!({(GET):[fresh]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 5)]}),
        )
    };
    let mostly_premium = {
        let actions = vec![
            configure(true, 1, 0, 86400),
            sticker_pack(vec![
                (premium(12), vec!["🙂"]),
                (premium(14), vec!["🙂"]),
                (file(13), vec!["🙂"]),
            ]),
            seed(false, "🙂", vec![premium(22)], 5, 0),
            category(&["🙂"], 0, BOTH),
            category(&["🙂"], 0, INSTALLED),
        ];
        let merged = rows(&[(13, &["🙂"]), (12, &["🙂"]), (14, &["🙂"]), (22, &[])]);
        let trace = json!([
            twice(merged.clone(), merged),
            last(rows(&[(12, &["🙂"]), (14, &["🙂"]), (13, &["🙂"])]))
        ]);
        case(
            json!({(GET):["STICKERSET_INVALID"]}),
            actions,
            trace,
            json!({(GET):[get("🙂", 5)]}),
        )
    };
    check(vec![basic, unbatched, ordinary, mostly_premium]);
}
