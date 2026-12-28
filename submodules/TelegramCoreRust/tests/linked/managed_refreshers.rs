use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET_DOWNLOAD: &str = "account.getAutoDownloadSettings";
const SAVE_DOWNLOAD: &str = "account.saveAutoDownloadSettings";
const SET: &str = "messages.getStickerSet";
const GAME: &str = "messages.getEmojiGameInfo";
const BROWSER: &str = "account.getWebBrowserSettings";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(value: &str) -> Bytes {
    raw(value.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn check(mut input: Value, expected: Value) {
    super::require_linked_backend();
    let methods: Vec<String> = expected["requests"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_refreshers", &[input]);
    assert_eq!(actual, vec![expected]);
}
fn stored(changes: Value) -> Value {
    let mut value = json!({
        "emojiGame": null,
        "currentEmojiGameAvailable": false,
        "webBrowser": null,
        "packs": [],
        "autodownload": null
    });
    for (key, change) in changes.as_object().unwrap() {
        value[key] = change.clone();
    }
    value
}

fn preset(flags: u32, photo: u32, video: i64, file: i64, upload: u32) -> Bytes {
    [
        words(&[0xbaa57628, flags, photo]),
        long(video),
        long(file),
        words(&[upload, 3, 4]),
    ]
    .concat()
}
fn presets() -> Bytes {
    [
        words(&[0x63cacf26]),
        preset(1, 100, 200, 300, 40),
        preset((1 << 1) | (1 << 2), 1000, 5_000_000_000, 6_000_000_000, 400),
        preset(1 << 3, 2000, 7000, 8000, 900),
    ]
    .concat()
}
fn presets_stored() -> Value {
    json!([
        [true, 100, 200, 300, false, false, 40],
        [
            false,
            1000,
            5_000_000_000_i64,
            6_000_000_000_i64,
            true,
            false,
            400
        ],
        [false, 2000, 7000, 8000, false, true, 900]
    ])
}
fn download_requests(count: usize) -> Value {
    json!({ GET_DOWNLOAD: vec![words(&[0x56da0b3f]); count] })
}

#[test]
fn the_download_preset_loop_stores_the_server_presets() {
    check(
        json!({
            "action": "autodownload",
            "replies": {GET_DOWNLOAD: [presets()]},
            "requests": {GET_DOWNLOAD: 1}
        }),
        json!({
            "stored": stored(json!({"autodownload": presets_stored()})),
            "requests": download_requests(1)
        }),
    );
}

#[test]
fn the_download_preset_loop_retries_an_error_and_gives_up_on_a_frozen_account() {
    check(
        json!({
            "action": "autodownload",
            "replies": {GET_DOWNLOAD: ["DOWNLOAD_FAIL", "FROZEN_METHOD_INVALID"]},
            "requests": {GET_DOWNLOAD: 2},
            "changes": false
        }),
        json!({"stored": stored(json!({})), "requests": download_requests(2)}),
    );
}

#[test]
fn one_download_preset_refresh_stores_and_reports() {
    for (reply, outcome, autodownload) in [
        (json!(presets()), "answered", presets_stored()),
        (json!("DOWNLOAD_FAIL"), "refused", Value::Null),
        (
            json!({"code": 500, "error": "INTERNAL"}),
            "failed",
            Value::Null,
        ),
    ] {
        check(
            json!({"action": "autodownloadOnce", "replies": {GET_DOWNLOAD: [reply]}}),
            json!({
                "outcome": outcome,
                "stored": stored(json!({ "autodownload": autodownload })),
                "requests": download_requests(1)
            }),
        );
    }
}

fn check_save(preset_name: &str, preset_flags: u32, settings: Value, sent: Bytes, reply: Value) {
    check(
        json!({
            "action": "save",
            "preset": preset_name,
            "settings": settings,
            "replies": {SAVE_DOWNLOAD: [reply]}
        }),
        json!({
            "events": ["completed"],
            "stored": stored(json!({})),
            "requests": {SAVE_DOWNLOAD: [([words(&[0x76f36233, preset_flags]), sent].concat())]}
        }),
    );
}
fn sent_preset(flags: u32, photo: u32, video: i64, file: i64, upload: u32) -> Bytes {
    [
        words(&[0xbaa57628, flags, photo]),
        long(video),
        long(file),
        words(&[upload, 0, 0]),
    ]
    .concat()
}

#[test]
fn saving_a_preset_sends_its_level_and_flags() {
    check_save(
        "low",
        1,
        json!([true, 100, 200, 300, false, false, 40]),
        sent_preset(1, 100, 200, 300, 40),
        json!(words(&[0x997275b5])),
    );
    check_save(
        "high",
        2,
        json!([
            false,
            2000,
            5_000_000_000_i64,
            6_000_000_000_i64,
            true,
            true,
            900
        ]),
        sent_preset((1 << 1) | (1 << 3), 2000, 5_000_000_000, 6_000_000_000, 900),
        json!("SAVE_FAIL"),
    );
    check_save(
        "medium",
        0,
        json!([false, 1, 2, 3, false, false, 4]),
        sent_preset(0, 1, 2, 3, 4),
        json!(words(&[0xbc799737])),
    );
}

fn document(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        raw(&[7, 8]),
        words(&[100]),
        text("image/webp"),
        long(2048),
        words(&[2]),
        vector(&[[words(&[0x15590068]), text("s.webp")].concat()]),
    ]
    .concat()
}
fn sticker_set(flags: u32, id: i64, title: &str, short_name: &str, hash: u32) -> Bytes {
    let set = [
        words(&[0x2dd14edc, flags]),
        long(id),
        long(id + 5),
        text(title),
        text(short_name),
        words(&[2, hash]),
    ]
    .concat();
    let pack = [
        words(&[0x12b299d4]),
        text("😀"),
        vector(&[long(901), long(902)]),
    ]
    .concat();
    let second = [words(&[0x12b299d4]), text("😂"), vector(&[long(901)])].concat();
    let keywords = [
        words(&[0xfcfeb29c]),
        long(902),
        vector(&[text("laugh"), text("joy")]),
    ]
    .concat();
    let third = [words(&[0xfcfeb29c]), long(903), vector(&[text("new")])].concat();
    [
        words(&[0x6e153f16]),
        set,
        vector(&[pack, second]),
        vector(&[keywords, third]),
        vector(&[
            document(901),
            [words(&[0x36f8c871]), long(999)].concat(),
            document(902),
            document(903),
        ]),
    ]
    .concat()
}
fn items() -> Value {
    json!([
        [0, 901, ["😀", "😂"]],
        [1, 902, ["😀", "laugh", "joy"]],
        [2, 903, ["new"]]
    ])
}
fn pack(hash: i32, namespace: i32, id: i64, title: &str) -> Value {
    json!({"hash": hash, "id": [namespace, id], "title": title, "items": items()})
}
fn set_request(input: u32, hash: u32) -> Bytes {
    words(&[0xc8a0ec74, input, hash])
}
fn not_modified() -> Bytes {
    words(&[0xd3f924eb])
}

fn check_loop(action: &str, input: u32, namespace: i32) {
    let value = pack(7, 0, 55, "Loop");
    check(
        json!({
            "action": action,
            "packs": [["id", namespace, 0], ["id", 0, 55], ["name", "loopset"]],
            "replies": {SET: [sticker_set(0, 55, "Loop", "LoopSet", 7)]},
            "requests": {SET: 1}
        }),
        json!({
            "stored": stored(json!({"packs": [value, value, value]})),
            "requests": {SET: [set_request(input, 0)]}
        }),
    );
}

#[test]
fn the_animated_emoji_loop_caches_the_set_under_its_own_key() {
    check_loop("animatedEmoji", 0x028703c8, 3);
}

#[test]
fn the_animation_loop_caches_the_set_under_its_own_key() {
    check_loop("animations", 0x0cde3739, 5);
}

#[test]
fn the_generic_effect_loop_caches_the_set_under_its_own_key() {
    check_loop("effects", 0x04c4d4ce, 9);
}

#[test]
fn an_installed_animated_emoji_set_is_not_fetched_again() {
    check(
        json!({
            "action": "animatedEmoji",
            "seed": {"installed": [3, 0, [11, 12]]},
            "requests": {},
            "changes": false
        }),
        json!({
            "stored": stored(json!({"installedItems": [11, 12]})),
            "requests": {SET: []}
        }),
    );
}

#[test]
fn every_refreshable_set_has_its_own_request_and_cache_namespace() {
    let sets = [
        ("animatedEmoji", 0x028703c8_u32, 3),
        ("animations", 0x0cde3739, 5),
        ("effects", 0x04c4d4ce, 9),
        ("status", 0x29d0f5ee, 10),
        ("channelStatus", 0x49748553, 12),
        ("topic", 0x44c1f8e9, 11),
    ];
    let names: Vec<&str> = sets.iter().map(|x| x.0).collect();
    let keys: Vec<Value> = sets.iter().map(|x| json!(["id", x.2, 0])).collect();
    let replies: Vec<Bytes> = sets
        .iter()
        .map(|x| sticker_set(0, 100 + x.2, x.0, x.0, x.2 as u32))
        .collect();
    let packs: Vec<Value> = sets
        .iter()
        .map(|x| pack(x.2 as i32, 0, 100 + x.2, x.0))
        .collect();
    let requests: Vec<Bytes> = sets.iter().map(|x| set_request(x.1, 0)).collect();
    check(
        json!({
            "action": "stickerSets",
            "sets": names,
            "sendsHash": true,
            "packs": keys,
            "replies": {SET: replies}
        }),
        json!({
            "outcomes": vec!["answered"; 6],
            "stored": stored(json!({ "packs": packs })),
            "requests": {SET: requests}
        }),
    );
}

fn check_refresh(
    sends_hash: bool,
    seed: Value,
    sets: &[&str],
    replies: Value,
    outcomes: Value,
    keys: Value,
    packs: Value,
    hashes: &[u32],
) {
    let requests: Vec<Bytes> = hashes.iter().map(|x| set_request(0x028703c8, *x)).collect();
    check(
        json!({
            "action": "stickerSets",
            "sets": sets,
            "sendsHash": sends_hash,
            "seed": seed,
            "packs": keys,
            "replies": {SET: replies}
        }),
        json!({
            "outcomes": outcomes,
            "stored": stored(json!({ "packs": packs })),
            "requests": {SET: requests}
        }),
    );
}

#[test]
fn a_refresh_sends_the_cached_hash_and_keeps_the_entry_when_not_modified() {
    check_refresh(
        true,
        json!({}),
        &["animatedEmoji", "animatedEmoji"],
        json!([sticker_set(0, 55, "First", "First", 7), not_modified()]),
        json!(["answered", "answered"]),
        json!([["id", 3, 0]]),
        json!([pack(7, 0, 55, "First")]),
        &[0, 7],
    );
}

#[test]
fn an_answer_with_the_same_hash_leaves_the_sets_own_entry_alone() {
    check_refresh(
        true,
        json!({}),
        &["animatedEmoji", "animatedEmoji"],
        json!([
            sticker_set(0, 55, "First", "first", 7),
            sticker_set(0, 55, "Renamed", "first", 7)
        ]),
        json!(["answered", "answered"]),
        json!([["id", 3, 0], ["id", 0, 55], ["name", "first"]]),
        json!([
            pack(7, 0, 55, "First"),
            pack(7, 0, 55, "Renamed"),
            pack(7, 0, 55, "Renamed")
        ]),
        &[0, 7],
    );
}

#[test]
fn a_refresh_without_a_hash_or_with_a_disagreeing_entry_sends_zero() {
    check_refresh(
        false,
        json!({"cached": ["animatedEmoji", 9, 9]}),
        &["animatedEmoji"],
        json!([sticker_set(1 << 3, 55, "Masks", "masks", 8)]),
        json!(["answered"]),
        json!([["id", 3, 0], ["id", 1, 55]]),
        json!([pack(8, 1, 55, "Masks"), pack(8, 1, 55, "Masks")]),
        &[0],
    );
    check_refresh(
        true,
        json!({"cached": ["animatedEmoji", 9, 5]}),
        &["animatedEmoji"],
        json!([sticker_set(1 << 7, 55, "Emoji", "emoji", 9)]),
        json!(["answered"]),
        json!([["id", 3, 0], ["id", 8, 55]]),
        json!([pack(9, 8, 55, "Emoji"), pack(9, 8, 55, "Emoji")]),
        &[0],
    );
}

#[test]
fn a_failed_sticker_set_refresh_stores_nothing() {
    check_refresh(
        true,
        json!({}),
        &["animatedEmoji", "animatedEmoji"],
        json!(["SET_FAIL", {"code": 500, "error": "INTERNAL"}]),
        json!(["refused", "failed"]),
        json!([["id", 3, 0]]),
        json!([null]),
        &[0, 0],
    );
}

#[test]
fn a_refresh_updates_the_items_of_an_installed_copy() {
    check(
        json!({
            "action": "stickerSets",
            "sets": ["animatedEmoji"],
            "sendsHash": true,
            "seed": {"installed": [0, 55, [11, 12]]},
            "replies": {SET: [sticker_set(0, 55, "Copy", "copy", 7)]}
        }),
        json!({
            "outcomes": ["answered"],
            "stored": stored(json!({"installedItems": [901, 902, 903]})),
            "requests": {SET: [set_request(0x028703c8, 0)]}
        }),
    );
}

fn dice_info(plays_left: Option<u32>) -> Bytes {
    let mut data = [
        words(&[0x44e56023, u32::from(plays_left.is_some())]),
        text("hash-1"),
        long(5_000_000_000),
        words(&[3]),
        words(&[0x1cb5c415, 3, 10, 20, 30]),
    ]
    .concat();
    if let Some(value) = plays_left {
        data.extend(words(&[value]));
    }
    data
}
fn unavailable() -> Bytes {
    words(&[0x59e65335])
}
fn game_requests(count: usize) -> Value {
    json!({ GAME: vec![words(&[0xfb7e8ca7]); count] })
}
fn game(plays_left: Value) -> Value {
    json!(["hash-1", 5_000_000_000_i64, 3, [10, 20, 30], plays_left])
}

#[test]
fn the_emoji_game_loop_stores_the_game() {
    check(
        json!({
            "action": "emojiGame",
            "replies": {GAME: [dice_info(Some(2))]},
            "requests": {GAME: 1}
        }),
        json!({
            "stored": stored(json!({"emojiGame": game(json!(2)), "currentEmojiGameAvailable": true})),
            "requests": game_requests(1)
        }),
    );
}

#[test]
fn an_emoji_game_that_is_unavailable_is_not_written_over_the_default() {
    check(
        json!({"action": "emojiGameOnce", "replies": {GAME: [unavailable()]}}),
        json!({
            "outcomes": ["answered"],
            "stored": stored(json!({})),
            "requests": game_requests(1)
        }),
    );
}

#[test]
fn a_game_that_ends_replaces_the_stored_one_with_unavailable() {
    check(
        json!({
            "action": "emojiGameOnce",
            "times": 3,
            "replies": {GAME: [dice_info(None), unavailable(), "GAME_FAIL"]}
        }),
        json!({
            "outcomes": ["answered", "answered", "refused"],
            "stored": stored(json!({"emojiGame": "unavailable"})),
            "requests": game_requests(3)
        }),
    );
}

#[test]
fn the_public_game_refresh_emits_only_after_an_answer() {
    check(
        json!({"action": "emojiGamePublic", "replies": {GAME: [dice_info(None)]}}),
        json!({
            "events": ["next", "completed"],
            "stored": stored(json!({"emojiGame": game(Value::Null), "currentEmojiGameAvailable": true})),
            "requests": game_requests(1)
        }),
    );
    check(
        json!({
            "action": "emojiGamePublic",
            "replies": {GAME: [{"code": 500, "error": "INTERNAL"}]}
        }),
        json!({
            "events": ["completed"],
            "stored": stored(json!({})),
            "requests": game_requests(1)
        }),
    );
}

fn exception(domain: &str, url: &str, title: &str, favicon: Option<i64>) -> Bytes {
    let mut data = [
        words(&[0x933ca597, u32::from(favicon.is_some())]),
        text(domain),
        text(url),
        text(title),
    ]
    .concat();
    if let Some(value) = favicon {
        data.extend(long(value));
    }
    data
}

#[test]
fn the_web_browser_loop_stores_the_server_settings() {
    let reply = [
        words(&[0x79eb8cb3, 1]),
        vector(&[exception("a.example", "https://a.example", "A", Some(77))]),
        vector(&[exception("b.example", "https://b.example", "B", None)]),
        long(4321),
    ]
    .concat();
    check(
        json!({
            "action": "webBrowser",
            "seed": {"webBrowser": [false, 1234]},
            "replies": {BROWSER: [reply]},
            "requests": {BROWSER: 1}
        }),
        json!({
            "stored": stored(json!({"webBrowser": [
                true,
                [["a.example", "https://a.example", "A", 77]],
                [["b.example", "https://b.example", "B", null]],
                4321
            ]})),
            "requests": {BROWSER: [([words(&[0x56655768]), long(1234)].concat())]}
        }),
    );
}
