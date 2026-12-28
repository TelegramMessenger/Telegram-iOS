use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}
fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}
fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_exec_refresh", &[input])[0]
        .as_array()
        .unwrap()
        .clone()
}
fn refused() -> Value {
    json!({ "error": [400, "METHOD_INVALID"] })
}
fn hashed_long(method: u32) -> Vec<u8> {
    w(&[method, 0, 0])
}
fn hashed_int(method: u32) -> Vec<u8> {
    w(&[method, 0])
}
fn sticker_set(set: u32) -> Vec<u8> {
    w(&[0xc8a0ec74, set, 0])
}

type Sent = Vec<(&'static str, Vec<Vec<u8>>)>;

fn one(method: &'static str, payload: Vec<u8>) -> Sent {
    vec![(method, vec![payload])]
}
fn sent_json(sent: &Sent) -> Value {
    let mut result = serde_json::Map::new();
    for (method, payloads) in sent {
        result.insert(method.to_string(), json!(payloads));
    }
    Value::Object(result)
}
fn methods(sent: &Sent) -> Vec<&'static str> {
    sent.iter().map(|(method, _)| *method).collect()
}
fn check_passes(cases: Vec<(&str, bool, Value, &str, Sent)>) {
    let mut routes = serde_json::Map::new();
    for (_, _, _, _, sent) in &cases {
        for method in methods(sent) {
            routes.insert(method.to_string(), refused());
        }
    }
    let actions: Vec<Value> = cases
        .iter()
        .map(|(entry, sends_hash, environment, _, sent)| {
            json!(["refreshPass", entry, sends_hash, environment, methods(sent)])
        })
        .collect();
    let result = run(json!({
        "routes": routes,
        "seed": [["state", [100, 5, 1700000000, 10]]],
        "actions": actions
    }));
    assert_eq!(result.len(), cases.len());
    for ((entry, _, _, outcome, sent), observed) in cases.iter().zip(result) {
        assert_eq!(observed, json!([outcome, sent_json(sent)]), "{entry}");
    }
}
fn refused_requests(cases: Vec<(&str, &'static str, Vec<u8>)>) {
    check_passes(
        cases
            .into_iter()
            .map(|(entry, method, payload)| {
                (entry, true, Value::Null, "refused", one(method, payload))
            })
            .collect(),
    );
}

#[test]
fn account_wide_entries_send_their_request_and_report_a_refusal() {
    refused_requests(vec![
        ("appConfiguration", "help.getAppConfig", w(&[0x61e3f854, 0])),
        (
            "termsOfService",
            "help.getTermsOfServiceUpdate",
            w(&[0x2ca51fd1]),
        ),
        ("appUpdate", "help.getAppUpdate", w(&[0x522d5a7d, 0])),
        ("promoData", "help.getPromoData", w(&[0xc0977421])),
        (
            "contactBirthdays",
            "contacts.getBirthdays",
            w(&[0xdaeda864]),
        ),
        (
            "suggestedChatListFilters",
            "messages.getSuggestedDialogFilters",
            w(&[0xa29cd42c]),
        ),
        (
            "joinedCommunities",
            "communities.getJoinedCommunities",
            w(&[0xa663e830]),
        ),
        (
            "savedMusicIds",
            "account.getSavedMusicIds",
            hashed_long(0xe09d5faf),
        ),
        ("emojiGame", "messages.getEmojiGameInfo", w(&[0xfb7e8ca7])),
        ("premiumPromo", "help.getPremiumPromo", w(&[0xb81b93d4])),
        (
            "recentInlineBots",
            "contacts.getTopPeers",
            w(&[0x973478b6, 0x20004, 0, 24, 0, 0]),
        ),
    ]);
}

#[test]
fn catalog_entries_send_their_request_with_the_stored_hash() {
    refused_requests(vec![
        (
            "availableReactions",
            "messages.getAvailableReactions",
            hashed_int(0x18dea0ac),
        ),
        (
            "attachMenuBots",
            "messages.getAttachMenuBots",
            hashed_long(0x16fcc2cb),
        ),
        (
            "messageEffects",
            "messages.getAvailableEffects",
            hashed_int(0xdea20a39),
        ),
        (
            "notificationSounds",
            "account.getSavedRingtones",
            hashed_long(0xe1902288),
        ),
        ("peerColors", "help.getPeerColors", hashed_int(0xda80f42f)),
        (
            "peerProfileColors",
            "help.getPeerProfileColors",
            hashed_int(0xabcfa9fd),
        ),
        ("starGifts", "payments.getStarGifts", hashed_int(0xc4563590)),
        (
            "cloudAITextStyles",
            "aicompose.getTones",
            hashed_long(0xabd59201),
        ),
        (
            "webBrowserSettings",
            "account.getWebBrowserSettings",
            hashed_long(0x56655768),
        ),
        (
            "emojiGroups",
            "messages.getEmojiGroups",
            hashed_int(0x7488ce5b),
        ),
        (
            "emojiStatusGroups",
            "messages.getEmojiStatusGroups",
            hashed_int(0x2ecd56cd),
        ),
        (
            "emojiProfilePhotoGroups",
            "messages.getEmojiProfilePhotoGroups",
            hashed_int(0x21a548f3),
        ),
        (
            "emojiStickerGroups",
            "messages.getEmojiStickerGroups",
            hashed_int(0x1dd840f5),
        ),
    ]);
}

#[test]
fn every_ordered_list_entry_asks_for_its_own_list() {
    let limited = |method: u32, limit: u32| w(&[method, limit, 0, 0]);
    let stickers = |emoticon: &str| join(&[w(&[0xd5a5d3a1]), text(emoticon), w(&[0, 0])]);
    refused_requests(vec![
        (
            "recentReactions",
            "messages.getRecentReactions",
            limited(0x39461db2, 100),
        ),
        (
            "topReactions",
            "messages.getTopReactions",
            limited(0xbb8125ba, 32),
        ),
        (
            "defaultTagReactions",
            "messages.getDefaultTagReactions",
            hashed_long(0xbdf93428),
        ),
        (
            "recentStatusEmoji",
            "account.getRecentEmojiStatuses",
            hashed_long(0x0f578105),
        ),
        (
            "featuredStatusEmoji",
            "account.getDefaultEmojiStatuses",
            hashed_long(0xd6753386),
        ),
        (
            "featuredChannelStatusEmoji",
            "account.getChannelDefaultEmojiStatuses",
            hashed_long(0x7727a7d5),
        ),
        (
            "uniqueStarGifts",
            "account.getCollectibleEmojiStatuses",
            hashed_long(0x2e7b4543),
        ),
        (
            "profilePhotoEmoji",
            "account.getDefaultProfilePhotoEmojis",
            hashed_long(0xe2750328),
        ),
        (
            "groupPhotoEmoji",
            "account.getDefaultGroupPhotoEmojis",
            hashed_long(0x915860ae),
        ),
        (
            "backgroundIconEmoji",
            "account.getDefaultBackgroundEmojis",
            hashed_long(0xa60ab9ce),
        ),
        (
            "disabledChannelStatusEmoji",
            "account.getChannelRestrictedStatusEmojis",
            hashed_long(0x35a9e0d5),
        ),
        (
            "greetingStickers",
            "messages.getStickers",
            stickers("\u{1F44B}\u{2B50}\u{FE0F}"),
        ),
        (
            "premiumStickers",
            "messages.getStickers",
            stickers("\u{2B50}\u{FE0F}\u{2B50}\u{FE0F}"),
        ),
        (
            "allPremiumStickers",
            "messages.getStickers",
            stickers("\u{1F4C2}\u{2B50}\u{FE0F}"),
        ),
    ]);
}

#[test]
fn every_built_in_sticker_set_entry_asks_for_its_own_set() {
    let method = "messages.getStickerSet";
    refused_requests(vec![
        ("animatedEmoji", method, sticker_set(0x028703c8)),
        ("animatedEmojiAnimations", method, sticker_set(0x0cde3739)),
        ("genericEmojiEffects", method, sticker_set(0x04c4d4ce)),
        ("iconStatusEmoji", method, sticker_set(0x29d0f5ee)),
        ("iconChannelStatusEmoji", method, sticker_set(0x49748553)),
        ("iconTopicEmoji", method, sticker_set(0x44c1f8e9)),
    ]);
}

#[test]
fn global_notification_settings_are_asked_in_five_requests() {
    let notify = |scope: u32| w(&[0x12b3ad31, scope]);
    check_passes(vec![(
        "globalNotificationSettings",
        true,
        Value::Null,
        "refused",
        vec![
            (
                "account.getNotifySettings",
                vec![notify(0x4a95e84e), notify(0x193b4417), notify(0xb1db7c7e)],
            ),
            (
                "account.getContactSignUpNotification",
                vec![w(&[0x9f07c728])],
            ),
            ("account.getReactionsNotifySettings", vec![w(&[0x06dd654c])]),
        ],
    )]);
}

#[test]
fn entries_without_their_input_answer_without_a_request() {
    let nothing = |entry, environment| (entry, true, environment, "answered:nil", Vec::new());
    check_passes(vec![
        nothing("autodownloadSettings", Value::Null),
        nothing("chatThemes", Value::Null),
        nothing("cloudTheme", Value::Null),
        nothing("transcriptionModels", Value::Null),
        nothing("archiveStats", Value::Null),
        nothing("chatThemes", json!({"accountManager": true})),
        nothing("cloudTheme", json!({"accountManager": true})),
        nothing("termsOfService", json!({"entries": ["appUpdate"]})),
        nothing("appConfiguration", json!({"entries": []})),
    ]);
}

#[test]
fn the_environment_enables_the_account_manager_and_transcription_entries() {
    check_passes(vec![
        (
            "autodownloadSettings",
            true,
            json!({"accountManager": true}),
            "refused",
            one("account.getAutoDownloadSettings", w(&[0x56da0b3f])),
        ),
        (
            "chatThemes",
            true,
            json!({"accountManager": true, "themes": true}),
            "refused",
            one("account.getChatThemes", hashed_long(0xd638de89)),
        ),
        (
            "transcriptionModels",
            true,
            json!({"transcription": true}),
            "answered:60000",
            Vec::new(),
        ),
    ]);
}

#[test]
fn the_app_configuration_hash_is_sent_only_when_the_machine_asks_for_it() {
    let result = run(json!({
        "routes": {"help.getAppConfig": refused()},
        "seed": [["state", [100, 5, 1700000000, 10]], ["appConfig", {}]],
        "actions": [
            ["refreshPass", "appConfiguration", true, null, ["help.getAppConfig"]],
            ["refreshPass", "appConfiguration", false, null, ["help.getAppConfig"]]
        ]
    }));
    let request = |hash: u32| json!({"help.getAppConfig": [w(&[0x61e3f854, hash])]});
    assert_eq!(
        Value::Array(result),
        json!([["refused", request(1)], ["refused", request(0)]])
    );
}

#[test]
fn updates_make_their_entries_due_once_each_in_arrival_order() {
    let result = run(json!({
        "actions": [
            ["refreshTriggers", [
                "updateLangPackTooLong",
                "updateRecentReactions",
                "updateConfig",
                "updateAttachMenuBots",
                "updateConfig",
                "updateSavedRingtones",
                "updateRecentEmojiStatuses",
                "updateAiComposeTones",
                "updateRecentReactions"
            ]],
            ["refreshTriggers", []]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [
                "recentReactions",
                "appConfiguration",
                "promoData",
                "attachMenuBots",
                "notificationSounds",
                "recentStatusEmoji",
                "cloudAITextStyles"
            ],
            []
        ])
    );
}

#[test]
fn a_difference_and_its_slice_carry_their_other_updates() {
    let vector = |items: &[u32]| {
        let mut r = vec![0x1cb5c415, items.len() as u32];
        r.extend_from_slice(items);
        r
    };
    let state = [0xa56c2a3e, 100, 5, 1700000000, 10, 0];
    let body = |head: u32| {
        let mut r = vec![head, 0];
        r.extend(vector(&[]));
        r.extend(vector(&[]));
        r.extend(vector(&[0x17b7a20b, 0xa229dd06]));
        r.extend(vector(&[]));
        r.extend(vector(&[]));
        r.extend(state);
        w(&r)
    };
    let result = run(json!({
        "actions": [
            ["refreshDifference", body(0xb78fca40)],
            ["refreshDifference", body(0x07c52f53)],
            ["refreshDifference", w(&[0x5d75a138, 1700000000, 10])],
            ["refreshDifference", w(&[0x4afe8f6d, 7])]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            ["updateAttachMenuBots", "updateConfig"],
            ["updateAttachMenuBots", "updateConfig"],
            [],
            []
        ])
    );
}

#[test]
fn a_refusal_ends_the_round_and_only_a_failure_is_retried() {
    let result = run(json!({
        "actions": [
            ["refreshInput", "answered", 1500],
            ["refreshInput", "answered", -5],
            ["refreshInput", "answered", null],
            ["refreshInput", "refused"],
            ["refreshInput", "failed"]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            ["answered", 7, 1500],
            ["answered", 7, 0],
            ["answered", 7, null],
            ["answered", 7, null],
            ["failed", 7]
        ])
    );
}

#[test]
fn the_refresh_machine_sends_the_scripted_entries_and_asks_again_when_due() {
    let result = run(json!({
        "replies": {
            "updates.getDifference": [{"ok": w(&[0x5d75a138, 1700000000, 10])}],
            "help.getTermsOfServiceUpdate": [
                {"ok": w(&[0xe3309f7f, 1700003600])},
                {"ok": w(&[0xe3309f7f, 1700003600])}
            ]
        },
        "seed": [["state", [100, 5, 1700000000, 10]]],
        "actions": [
            ["reset"],
            ["idle"],
            ["refreshEnvironment", {"entries": ["termsOfService"]}],
            ["wait", "help.getTermsOfServiceUpdate", 1],
            ["settle"],
            ["requests", ["help.getTermsOfServiceUpdate", "help.getAppUpdate", "help.getPromoData"]],
            ["refreshDue", "termsOfService"],
            ["wait", "help.getTermsOfServiceUpdate", 2],
            ["settle"],
            ["requests", ["help.getTermsOfServiceUpdate"]]
        ]
    }));
    let request = w(&[0x2ca51fd1]);
    assert_eq!(
        Value::Array(result),
        json!([
            {
                "help.getTermsOfServiceUpdate": [request.clone()],
                "help.getAppUpdate": [],
                "help.getPromoData": []
            },
            {"help.getTermsOfServiceUpdate": [request.clone(), request]}
        ])
    );
}
