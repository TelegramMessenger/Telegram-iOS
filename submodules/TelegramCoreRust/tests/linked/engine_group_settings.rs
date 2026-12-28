use serde_json::{json, Value};

const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn channel() -> Vec<u8> {
    words(&[0xf35aec28, 82, 0, 2082, 0])
}

fn call(constructor: u32, rest: &[u32]) -> Vec<u8> {
    [words(&[constructor]), channel(), words(rest)].concat()
}

fn reply(values: &[u32]) -> Value {
    json!({"bytes": words(values)})
}

fn failure(name: &str) -> Value {
    json!({"error": name})
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_group_settings", &[input])[0].clone()
}

fn done() -> Value {
    json!(["done"])
}

fn value_done() -> Value {
    json!(["value", "done"])
}

fn error(name: &str) -> Value {
    json!([format!("error {name}")])
}

#[test]
fn group_sticker_and_emoji_sets_are_cached_only_after_the_server_accepts() {
    let result = run(
        json!({
            "channels.setStickers": [reply(&[TRUE]), reply(&[FALSE]), failure("CHAT_ADMIN_REQUIRED"), reply(&[TRUE])],
            "channels.setEmojiStickers": [reply(&[TRUE]), reply(&[FALSE]), failure("CHAT_ADMIN_REQUIRED"), reply(&[TRUE])]
        }),
        json!([
            ["peers", [[2, 82], [0, 7]]],
            ["cache", [2, 82], "channel"],
            ["stickers", [2, 82], "ab"],
            ["emoji", [2, 82], "cd"],
            ["read", [2, 82]],
            ["stickers", [2, 82], "ef"],
            ["emoji", [2, 82], "ef"],
            ["stickers", [2, 82], null],
            ["emoji", [2, 82], null],
            ["read", [2, 82]],
            ["stickers", [2, 82], null],
            ["emoji", [2, 82], null],
            ["read", [2, 82]],
            ["stickers", [0, 7], "ab"],
            ["emoji", [0, 7], "cd"]
        ]),
    );
    let cached =
        |sticker: Value, emoji: Value| json!(["channel", false, false, sticker, emoji, null, null]);
    assert_eq!(
        result["trace"],
        json!([
            value_done(),
            value_done(),
            cached(json!("P5"), json!("P6")),
            done(),
            done(),
            error("generic"),
            error("generic"),
            cached(json!("P5"), json!("P6")),
            value_done(),
            value_done(),
            cached(json!(null), json!(null)),
            done(),
            done()
        ])
    );
    let named = |constructor, name: u32| call(constructor, &[0x861cc8a0, name]);
    let empty = |constructor| call(constructor, &[0xffb62b95]);
    assert_eq!(
        result["requests"],
        json!({
            "channels.setStickers": [
                named(0xea8ca4f9, 0x00626102),
                named(0xea8ca4f9, 0x00666502),
                empty(0xea8ca4f9),
                empty(0xea8ca4f9)
            ],
            "channels.setEmojiStickers": [
                named(0x3cd930b7, 0x00646302),
                named(0x3cd930b7, 0x00666502),
                empty(0x3cd930b7),
                empty(0x3cd930b7)
            ]
        })
    );
}

#[test]
fn ad_restrictions_and_history_visibility_update_the_cached_flags() {
    let too_long = 0xe317af7e;
    let result = run(
        json!({
            "channels.restrictSponsoredMessages": [reply(&[too_long]), failure("X"), reply(&[too_long]), reply(&[too_long])],
            "channels.togglePreHistoryHidden": [reply(&[too_long]), failure("CHAT_ADMIN_REQUIRED"), failure("X"), reply(&[too_long]), reply(&[too_long])]
        }),
        json!([
            ["peers", [[2, 82]]],
            ["restrictAds", [2, 82], true],
            ["read", [2, 82]],
            ["cache", [2, 82], "channel"],
            ["restrictAds", [2, 82], true],
            ["restrictAds", [2, 82], true],
            ["history", [2, 82], true],
            ["read", [2, 82]],
            ["history", [2, 82], false],
            ["history", [2, 82], false],
            ["history", [2, 82], false],
            ["restrictAds", [2, 82], false],
            ["read", [2, 82]],
            ["cache", [2, 82], "group"],
            ["history", [2, 82], true],
            ["read", [2, 82]],
            ["restrictAds", [2, 90], true],
            ["history", [2, 90], true]
        ]),
    );
    let cached =
        |ads: bool, history: bool| json!(["channel", ads, history, null, null, null, null]);
    assert_eq!(
        result["trace"],
        json!([
            done(),
            null,
            error("generic"),
            done(),
            value_done(),
            cached(true, true),
            error("hasNotPermissions"),
            error("generic"),
            value_done(),
            done(),
            cached(false, false),
            value_done(),
            ["group"],
            error("generic"),
            error("generic")
        ])
    );
    assert_eq!(
        result["requests"]["channels.restrictSponsoredMessages"],
        json!([
            call(0x9ae91519, &[TRUE]),
            call(0x9ae91519, &[TRUE]),
            call(0x9ae91519, &[TRUE]),
            call(0x9ae91519, &[FALSE])
        ])
    );
    assert_eq!(
        result["requests"]["channels.togglePreHistoryHidden"],
        json!([
            call(0xeabbb94c, &[FALSE]),
            call(0xeabbb94c, &[TRUE]),
            call(0xeabbb94c, &[TRUE]),
            call(0xeabbb94c, &[TRUE]),
            call(0xeabbb94c, &[FALSE])
        ])
    );
}

#[test]
fn slow_mode_signatures_and_the_own_ads_switch_follow_the_server() {
    let too_long = 0xe317af7e;
    let result = run(
        json!({
            "channels.toggleSlowMode": [reply(&[too_long]), failure("X"), reply(&[too_long])],
            "channels.toggleSignatures": [reply(&[too_long]), reply(&[too_long])],
            "account.toggleSponsoredMessages": [reply(&[TRUE]), reply(&[TRUE]), reply(&[FALSE]), failure("X"), reply(&[TRUE])]
        }),
        json!([
            ["peers", [[2, 82], [0, 1000]]],
            ["slowMode", [2, 82], 30],
            ["read", [2, 82]],
            ["slowMode", [2, 82], 10],
            ["read", [2, 82]],
            ["slowMode", [2, 82], null],
            ["read", [2, 82]],
            ["slowMode", [2, 90], 30],
            ["signatures", [2, 82], true, true],
            ["signatures", [2, 82], false, false],
            ["signatures", [0, 1000], true, false],
            ["adsEnabled", true],
            ["read", [0, 1000]],
            ["cache", [0, 1000], "user"],
            ["adsEnabled", true],
            ["read", [0, 1000]],
            ["adsEnabled", false],
            ["adsEnabled", false],
            ["adsEnabled", false],
            ["read", [0, 1000]]
        ]),
    );
    let signed = |flags| [words(&[0x418d549c, flags]), channel()].concat();
    let slow = |value: Value| json!(["channel", false, false, null, null, value, null]);
    assert_eq!(
        result["trace"],
        json!([
            value_done(),
            slow(json!(30)),
            error("generic"),
            slow(json!(30)),
            value_done(),
            slow(json!(null)),
            error("generic"),
            value_done(),
            value_done(),
            done(),
            done(),
            null,
            done(),
            ["user", true, null],
            error("generic"),
            error("generic"),
            done(),
            ["user", false, null]
        ])
    );
    assert_eq!(
        result["requests"],
        json!({
            "channels.toggleSlowMode": [
                call(0xedd49ef0, &[30]),
                call(0xedd49ef0, &[10]),
                call(0xedd49ef0, &[0])
            ],
            "channels.toggleSignatures": [signed(3), signed(0)],
            "account.toggleSponsoredMessages": [
                words(&[0xb9d9a38d, TRUE]),
                words(&[0xb9d9a38d, TRUE]),
                words(&[0xb9d9a38d, FALSE]),
                words(&[0xb9d9a38d, FALSE]),
                words(&[0xb9d9a38d, FALSE])
            ]
        })
    );
}

#[test]
fn the_main_profile_tab_is_cached_before_the_server_answers() {
    let result = run(
        json!({
            "account.setMainProfileTab": [reply(&[TRUE]), failure("X")],
            "channels.setMainProfileTab": [reply(&[TRUE]), failure("X")]
        }),
        json!([
            ["peers", [[2, 82], [0, 1000]]],
            ["cache", [2, 82], "channel"],
            ["cache", [0, 1000], "user"],
            ["mainTab", [0, 1000], 5],
            ["read", [0, 1000]],
            ["mainTab", [0, 1000], 0],
            ["read", [0, 1000]],
            ["mainTab", [2, 82], 2],
            ["read", [2, 82]],
            ["mainTab", [2, 82], 7],
            ["read", [2, 82]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            done(),
            ["user", false, 5],
            done(),
            ["user", false, 0],
            done(),
            ["channel", false, false, null, null, null, 2],
            done(),
            ["channel", false, false, null, null, null, 7]
        ])
    );
    assert_eq!(
        result["requests"],
        json!({
            "account.setMainProfileTab": [
                words(&[0x5dee78b0, 0x9f27d26e]),
                words(&[0x5dee78b0, 0xab339c00])
            ],
            "channels.setMainProfileTab": [
                call(0x3583fcb1, &[0x4d4bd46a]),
                call(0x3583fcb1, &[0xe477092e])
            ]
        })
    );
}

#[test]
fn the_group_pack_is_published_again_only_when_the_pack_or_permission_changes() {
    let result = run(
        json!({
            "channels.setStickers": [reply(&[TRUE])],
            "channels.setEmojiStickers": [reply(&[TRUE])],
            "messages.getStickerSet": [failure("STICKERSET_INVALID"), failure("STICKERSET_INVALID")]
        }),
        json!([
            ["peers", [[2, 82]]],
            ["watchPack", "sticker", [2, 82]],
            ["emissions", 1],
            ["flags", [2, 82], true, "a"],
            ["emissions", 2],
            ["flags", [2, 82], true, "b"],
            ["stickers", [2, 82], "ab"],
            ["emissions", 4],
            ["watchPack", "emoji", [2, 82]],
            ["emissions", 1],
            ["flags", [2, 82], false, "c"],
            ["emissions", 2],
            ["flags", [2, 82], false, "d"],
            ["emoji", [2, 82], "cd"],
            ["emissions", 4],
            ["watchPack", "sticker", [0, 7]],
            ["emissions", 1],
            ["watchPack", "emoji", [0, 7]],
            ["emissions", 1]
        ]),
    );
    let absent = |can_setup: bool| json!([null, can_setup]);
    assert_eq!(
        result["trace"],
        json!([
            [absent(false)],
            [absent(false), absent(true)],
            value_done(),
            [absent(false), absent(true), absent(true), absent(true)],
            [absent(true)],
            [absent(true), absent(false)],
            value_done(),
            [absent(true), absent(false), absent(false), absent(false)],
            [absent(false)],
            [absent(false)]
        ])
    );
}
