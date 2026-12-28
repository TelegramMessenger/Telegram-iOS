use serde_json::{json, Value};

fn check(cases: Vec<(Value, &str, u32)>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases.iter().map(|case| case.0.clone()).collect();
    let results = super::common::batch("linked-x2_codecs_traps", &inputs);
    let expected: Vec<Value> = cases
        .iter()
        .map(|(input, file, line)| {
            super::expected_trap(
                "x2_codecs_traps",
                input["item"].as_str().unwrap(),
                json!({"trap": [format!("TelegramCore/{file}.swift"), line, ""]}),
            )
        })
        .collect();
    assert_eq!(results, expected);
}

fn fields(item: &str, fields: Value) -> Value {
    json!({"item": item, "fields": fields})
}

fn text(item: &str, text: &str) -> Value {
    json!({"item": item, "json": text})
}

#[test]
fn unknown_references_and_resources_trap() {
    check(vec![
        (
            text("reactionsAllowed", r#"{"_d":9}"#),
            "SyncCore_CachedGroupData",
            68,
        ),
        (
            fields("albumCover", json!({})),
            "SyncCore_CloudFileMediaResource",
            755,
        ),
        (
            json!({"item": "serializeResource"}),
            "SyncCore_CloudFileMediaResource",
            1170,
        ),
        (
            fields("factCheck", json!({"_v": 9})),
            "SyncCore_FactCheckMessageAttribute",
            19,
        ),
        (
            fields("messageReference", json!({"_r": 9})),
            "SyncCore_MediaReference",
            120,
        ),
        (
            fields("webpageReference", json!({"_r": 9})),
            "SyncCore_MediaReference",
            184,
        ),
        (
            fields("themeReference", json!({"r": 9})),
            "SyncCore_MediaReference",
            210,
        ),
        (
            fields("wallpaperReference", json!({"r": 9})),
            "SyncCore_MediaReference",
            243,
        ),
        (
            fields("peerReference", json!({"_r": 9})),
            "SyncCore_PeerReference",
            37,
        ),
        (
            json!({"item": "recentEmoji", "type": 9}),
            "SyncCore_RecentMediaItem",
            106,
        ),
        (
            json!({"item": "recentReaction", "type": 9}),
            "SyncCore_RecentMediaItem",
            212,
        ),
        (
            text("requestPeerType", r#"{"d":9}"#),
            "SyncCore_ReplyMarkupMessageAttribute",
            182,
        ),
    ]);
}

#[test]
fn unknown_secret_chat_values_trap() {
    check(vec![
        (
            fields("keyValidity", json!({"r": 9})),
            "SyncCore_SecretChatKeychain",
            15,
        ),
        (
            fields("outgoingFile", json!({"v": 9})),
            "SyncCore_SecretChatOutgoingOperation",
            24,
        ),
        (
            text("outgoingFileJson", r#"{"v":9}"#),
            "SyncCore_SecretChatOutgoingOperation",
            52,
        ),
        (
            fields("outgoingContents", json!({"r": 99, "l": 46})),
            "SyncCore_SecretChatOutgoingOperation",
            305,
        ),
        (
            fields("handshakeState", json!({"r": 9})),
            "SyncCore_SecretChatState",
            219,
        ),
        (
            fields("rekeyData", json!({"r": 9})),
            "SyncCore_SecretChatState",
            334,
        ),
        (
            fields("embeddedState", json!({"r": 9})),
            "SyncCore_SecretChatState",
            527,
        ),
    ]);
}

#[test]
fn unknown_operations_and_media_trap() {
    check(vec![
        (
            json!({"item": "summaryTags"}),
            "SyncCore_StandaloneAccountTransaction",
            118,
        ),
        (
            text("appLog", r#"{"r":9}"#),
            "SyncCore_SynchronizeAppLogEventsOperation",
            30,
        ),
        (
            fields("pinnedChats", json!({"previousItemIds": [{"_t": 9}]})),
            "SyncCore_SynchronizePinnedChatsOperation",
            16,
        ),
        (
            fields("recentlyUsed", json!({"r": 9})),
            "SyncCore_SynchronizeRecentlyUsedMediaOperation",
            27,
        ),
        (
            fields("savedGifs", json!({"r": 9})),
            "SyncCore_SynchronizeSavedGifsOperation",
            23,
        ),
        (
            fields("savedStickers", json!({"r": 9})),
            "SyncCore_SynchronizeSavedStickersOperation",
            23,
        ),
        (
            fields("deviceContact", json!({"_t": 9})),
            "SyncCore_TelegramDeviceContactImportedData",
            14,
        ),
        (
            fields("groupRole", json!({"_v": 9})),
            "SyncCore_TelegramGroup",
            19,
        ),
        (
            fields("topicEdit", json!({"_t": 9})),
            "SyncCore_TelegramMediaAction",
            111,
        ),
        (
            fields("postApproval", json!({"_t": 1, "rs": 9})),
            "SyncCore_TelegramMediaAction",
            199,
        ),
        (
            fields("postApproval", json!({"_t": 9})),
            "SyncCore_TelegramMediaAction",
            204,
        ),
        (
            fields("stickerPack", json!({"r": 99})),
            "SyncCore_TelegramMediaFile",
            51,
        ),
        (
            text("stickerPackJson", r#"{"r":99}"#),
            "SyncCore_TelegramMediaFile",
            78,
        ),
        (
            json!({"item": "stickerPackEncode"}),
            "SyncCore_TelegramMediaFile",
            103,
        ),
        (
            json!({"item": "stickerPackEncodeJson"}),
            "SyncCore_TelegramMediaFile",
            128,
        ),
        (
            fields("fileAttribute", json!({"t": 99})),
            "SyncCore_TelegramMediaFile",
            408,
        ),
    ]);
}

#[test]
fn unknown_settings_and_authorization_values_trap() {
    check(vec![
        (
            fields("imageReference", json!({"_v": 9})),
            "SyncCore_TelegramMediaImage",
            23,
        ),
        (
            fields("emojiMarkup", json!({})),
            "SyncCore_TelegramMediaImage",
            203,
        ),
        (
            fields("extendedMedia", json!({"t": 9})),
            "SyncCore_TelegramMediaInvoice",
            58,
        ),
        (
            fields("pollKind", json!({"_v": 9})),
            "SyncCore_TelegramMediaPoll",
            217,
        ),
        (
            text("muteState", r#"{"m.v":9}"#),
            "SyncCore_TelegramPeerNotificationSettings",
            103,
        ),
        (
            text("sound", r#"{"s.v":99}"#),
            "SyncCore_TelegramPeerNotificationSettings",
            205,
        ),
        (
            text("soundInlineJson", r#"{"s.v":99}"#),
            "SyncCore_TelegramPeerNotificationSettings",
            227,
        ),
        (
            fields("soundInline", json!({"s.v": 99})),
            "SyncCore_TelegramPeerNotificationSettings",
            245,
        ),
        (
            text("previews", r#"{"p.v":9}"#),
            "SyncCore_TelegramPeerNotificationSettings",
            358,
        ),
        (
            fields("previewsInline", json!({"p.v": 9})),
            "SyncCore_TelegramPeerNotificationSettings",
            385,
        ),
        (
            text("wallpaper", r#"{"v":9}"#),
            "SyncCore_TelegramWallpaper",
            136,
        ),
        (
            fields("codeType", json!({"v": 99})),
            "SyncCore_UnauthorizedAccountState",
            55,
        ),
        (
            fields("unauthorized", json!({"v": 99})),
            "SyncCore_UnauthorizedAccountState",
            224,
        ),
    ]);
}
