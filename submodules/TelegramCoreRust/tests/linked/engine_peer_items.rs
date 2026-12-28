use serde_json::{json, Value};

fn observe(actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions});
    crate::common::batch("linked-engine_peer_items", &[input])[0].clone()
}

fn absent() -> Value {
    let mut result = serde_json::Map::new();
    for (value, names) in [
        (
            Value::Null,
            "CachedData ParticipantCount MigratedFromGroupId Wallpaper SendPaidMessageStars SendMessageToChannelPrice GroupCallDescription ExportedInvitation StatsDatacenterId ChatTheme StickerPack EmojiPack CallJoinAsPeerId CommonGroupCount StarGiftsCount StatusSettings PeerSettings Birthday BoostsToUnrestrict AppliedBoosts SlowmodeTimeout SlowmodeValidUntilTimeout SecretChatKeyFingerprint SecretChatLayer StoryStats BusinessHours BusinessLocation BusinessGreetingMessage BusinessAwayMessage BusinessConnectedBot ChatManagingBot BotBiometricsState BusinessChatLinks BotPreview BotMenu BotAppSettings BotCommands ProfileMainTab BotPrivacyPolicyUrl BotGroupAdminRights BotChannelAdminRights StarRefProgram Verification DisallowedGifts",
        ),
        (
            json!(false),
            "IsContact CanSetStickerPack AreVideoCallsAvailable CanViewStats CanViewRevenue CanManageEmojiStatus CanViewStarsRevenue StarGiftsAvailable PaidMediaAllowed MessageReadStatsAreHidden CanDeleteHistory AntiSpamEnabled TranslationHidden IsPremiumRequiredForMessaging AdsRestricted AdsEnabled CopyProtectionEnabled MyCopyProtectionEnabled AutoTranslateEnabled",
        ),
        (
            json!("unknown"),
            "AllowedReactions ReactionSettings LinkedDiscussionPeerId AboutText Photo PersonalPhoto PublicPhoto IsBlocked IsBlockedFromStories LegacyGroupParticipants BusinessIntro PersonalChannel",
        ),
        (
            json!(true),
            "AreVoiceCallsAvailable AreVoiceMessagesAvailable CanAvoidGroupRestrictions",
        ),
    ] {
        for name in names.split(' ') {
            result.insert(name.to_string(), value.clone());
        }
    }
    Value::Object(result)
}

fn merged(parts: &[Value]) -> Value {
    let mut result = serde_json::Map::new();
    for part in parts {
        result.extend(part.as_object().unwrap().clone());
    }
    Value::Object(result)
}

fn table(rows: &[Value]) -> Value {
    let mut result = serde_json::Map::new();
    for (name, default) in absent().as_object().unwrap() {
        let column = rows
            .iter()
            .map(|row| row.get(name).unwrap_or(default).clone())
            .collect::<Vec<_>>();
        result.insert(name.clone(), Value::Array(column));
    }
    Value::Object(result)
}

#[test]
fn peers_without_stored_data_report_absent_item_defaults() {
    assert_eq!(
        observe(json!([["items", [[0, 5], [2, 6], [1, 7], [3, 8]]]])),
        json!([table(&[json!({}), json!({}), json!({}), json!({})])])
    );
}

#[test]
fn empty_cached_records_report_their_initial_values() {
    assert_eq!(
        observe(json!([
            ["cache", [0, 5], "user", {}],
            ["cache", [2, 6], "channel", {}],
            ["cache", [1, 7], "group", {}],
            ["items", [[0, 5], [2, 6], [1, 7]]]
        ])),
        json!([
            null,
            null,
            null,
            table(&[
                json!({
                    "CachedData": "CachedUserData",
                    "CommonGroupCount": 0,
                    "AreVideoCallsAvailable": true,
                    "AboutText": ["known", null],
                    "IsBlocked": ["known", false],
                    "IsBlockedFromStories": ["known", false],
                    "BusinessIntro": "unknown",
                    "PersonalChannel": "unknown"
                }),
                json!({
                    "CachedData": "CachedChannelData",
                    "StatsDatacenterId": 0,
                    "AboutText": ["known", null],
                    "Photo": ["known", null]
                }),
                json!({
                    "CachedData": "CachedGroupData",
                    "AboutText": ["known", null],
                    "Photo": ["known", null]
                })
            ])
        ])
    );
}

#[test]
fn user_cached_data_fills_every_profile_item() {
    let user = json!({
        "about": "hi",
        "flags": 895,
        "status": {"flags": 5, "bot": [0, 9]},
        "blocked": true,
        "commonGroups": 3,
        "gifts": 4,
        "videoCalls": false,
        "callsPrivate": true,
        "voiceMessages": false,
        "theme": "t",
        "wallpaper": 255,
        "photo": 11,
        "personalPhoto": 12,
        "publicPhoto": 13,
        "birthday": [2, 3, 1990],
        "paid": 50,
        "hours": "UTC",
        "address": "a st",
        "greeting": 4,
        "away": 5,
        "intro": "hello",
        "connected": [0, 8],
        "personalChannel": [2, 77],
        "preview": ["en", "de"],
        "starRef": 100,
        "verification": "ok",
        "disallowedGifts": 3,
        "groupRights": 1,
        "channelRights": 2,
        "tab": 5,
        "botInfo": {"commands": ["start", "help"], "menu": "Open", "privacy": "p", "color": 7}
    });
    assert_eq!(
        observe(json!([
            ["user", [0, 5], false, 0],
            ["cache", [0, 5], "user", user],
            ["items", [[0, 5]]]
        ])),
        json!([
            null,
            null,
            table(&[merged(&[
                json!({
                    "CachedData": "CachedUserData",
                    "Wallpaper": 255,
                    "SendPaidMessageStars": 50,
                    "ChatTheme": "t",
                    "CommonGroupCount": 3,
                    "StarGiftsCount": 4,
                    "StatusSettings": [5],
                    "PeerSettings": [5, [0, 9]],
                    "AreVideoCallsAvailable": false,
                    "AreVoiceCallsAvailable": false,
                    "AreVoiceMessagesAvailable": false
                }),
                json!({
                    "AboutText": ["known", "hi"],
                    "Photo": ["known", 11],
                    "PersonalPhoto": ["known", 12],
                    "PublicPhoto": ["known", 13],
                    "Birthday": [2, 3, 1990],
                    "CanViewRevenue": true,
                    "CanManageEmojiStatus": true,
                    "MessageReadStatsAreHidden": true,
                    "IsBlocked": ["known", true],
                    "IsBlockedFromStories": ["known", true],
                    "TranslationHidden": true,
                    "BusinessHours": "UTC",
                    "BusinessLocation": "a st",
                    "BusinessGreetingMessage": 4,
                    "BusinessAwayMessage": 5,
                    "BusinessIntro": ["known", "hello"],
                    "BusinessConnectedBot": [0, 8],
                    "ChatManagingBot": [0, 9],
                    "PersonalChannel": ["known", [[2, 77], 5, 6]],
                    "AdsEnabled": true,
                    "CopyProtectionEnabled": true,
                    "MyCopyProtectionEnabled": true,
                    "BotPreview": ["en", "de"],
                    "BotMenu": "Open",
                    "BotAppSettings": 7,
                    "BotCommands": ["start", "help"],
                    "ProfileMainTab": 5,
                    "BotPrivacyPolicyUrl": "p",
                    "BotGroupAdminRights": 1,
                    "BotChannelAdminRights": 2,
                    "StarRefProgram": 100,
                    "Verification": "ok",
                    "DisallowedGifts": 3
                })
            ])])
        ])
    );
}

#[test]
fn channel_cached_data_and_peer_flags_fill_channel_items() {
    let channel = json!({
        "about": "ch",
        "flags": 16340,
        "members": 42,
        "status": {"flags": 2},
        "invite": "https://t.me/+x",
        "stickers": {"id": 5, "title": "S"},
        "emoji": {"id": 6, "title": "E"},
        "discussion": [2, 8],
        "datacenter": 4,
        "photo": 21,
        "call": {"id": 31, "title": "vc"},
        "joinAs": [0, 1000],
        "theme": "c",
        "wallpaper": 128,
        "reactions": {"limited": ["a", "b"], "max": 3, "stars": true},
        "boostsToUnrestrict": 2,
        "appliedBoosts": 3,
        "slowTimeout": 30,
        "slowUntil": 2000000000,
        "verification": "v",
        "gifts": 9,
        "tab": 6
    });
    assert_eq!(
        observe(json!([
            ["channel", [2, 6], {"flags": 4352, "paid": 25}],
            ["cache", [2, 6], "channel", channel],
            ["items", [[2, 6]]]
        ])),
        json!([
            null,
            null,
            table(&[merged(&[
                json!({
                    "CachedData": "CachedChannelData",
                    "ParticipantCount": 42,
                    "Wallpaper": 128,
                    "SendPaidMessageStars": 25,
                    "SendMessageToChannelPrice": 25,
                    "GroupCallDescription": [31, 2, "vc", null, false, null],
                    "ExportedInvitation": "https://t.me/+x",
                    "StatsDatacenterId": 4,
                    "ChatTheme": "c",
                    "CanSetStickerPack": true,
                    "StickerPack": [5, "S"],
                    "EmojiPack": [6, "E"],
                    "AllowedReactions": ["known", ["a", "b"]],
                    "ReactionSettings": ["known", [["a", "b"], 3, true]],
                    "CallJoinAsPeerId": [0, 1000],
                    "StarGiftsCount": 9,
                    "LinkedDiscussionPeerId": ["known", [2, 8]],
                    "StatusSettings": [2],
                    "PeerSettings": [2, null]
                }),
                json!({
                    "AboutText": ["known", "ch"],
                    "Photo": ["known", 21],
                    "CanViewStats": true,
                    "CanViewRevenue": true,
                    "CanViewStarsRevenue": true,
                    "StarGiftsAvailable": true,
                    "PaidMediaAllowed": true,
                    "BoostsToUnrestrict": 2,
                    "AppliedBoosts": 3,
                    "CanDeleteHistory": true,
                    "AntiSpamEnabled": true,
                    "TranslationHidden": true,
                    "SlowmodeTimeout": 30,
                    "SlowmodeValidUntilTimeout": 2000000000,
                    "AdsRestricted": true,
                    "CopyProtectionEnabled": true,
                    "ProfileMainTab": 6,
                    "AutoTranslateEnabled": true,
                    "Verification": "v"
                })
            ])])
        ])
    );
}

#[test]
fn basic_group_cached_data_fills_group_items_in_roster_order() {
    let group = json!({
        "about": "gr",
        "flags": 2,
        "status": {"flags": 1},
        "invite": "https://t.me/+g",
        "photo": 22,
        "call": {"id": 32},
        "joinAs": [2, 9],
        "theme": "g",
        "reactions": {"all": true},
        "roster": [
            ["creator", [0, 1000]],
            ["admin", [0, 3], [0, 1000]],
            ["member", [0, 2], [0, 3]]
        ]
    });
    assert_eq!(
        observe(json!([
            ["group", [1, 7], 16],
            ["cache", [1, 7], "group", group],
            ["items", [[1, 7]]]
        ])),
        json!([
            null,
            null,
            table(&[json!({
                "CachedData": "CachedGroupData",
                "ParticipantCount": 3,
                "GroupCallDescription": [32, 2, null, null, false, null],
                "ExportedInvitation": "https://t.me/+g",
                "ChatTheme": "g",
                "AllowedReactions": ["known", "all"],
                "ReactionSettings": ["known", ["all", null, null]],
                "CallJoinAsPeerId": [2, 9],
                "StatusSettings": [1],
                "PeerSettings": [1, null],
                "AboutText": ["known", "gr"],
                "Photo": ["known", 22],
                "TranslationHidden": true,
                "CopyProtectionEnabled": true,
                "LegacyGroupParticipants": ["known", [
                    ["creator", [0, 1000], null],
                    ["admin", [0, 3], [0, 1000], 4, "a"],
                    ["member", [0, 2], [0, 3], 3, null]
                ]]
            })])
        ])
    );
}

fn picked(result: &Value, name: &str) -> Value {
    result.as_array().unwrap().last().unwrap()[name].clone()
}

#[test]
fn boosts_lift_group_restrictions_only_when_enough_are_applied() {
    let result = observe(json!([
        ["cache", [2, 1], "channel", {"boostsToUnrestrict": 2, "appliedBoosts": 1}],
        ["cache", [2, 2], "channel", {"boostsToUnrestrict": 2, "appliedBoosts": 2}],
        ["cache", [2, 3], "channel", {"boostsToUnrestrict": 2}],
        ["cache", [2, 4], "channel", {"boostsToUnrestrict": 0}],
        ["cache", [2, 5], "channel", {"appliedBoosts": 5}],
        ["items", [[2, 1], [2, 2], [2, 3], [2, 4], [2, 5]]]
    ]));
    assert_eq!(
        picked(&result, "CanAvoidGroupRestrictions"),
        json!([false, true, false, true, true])
    );
}

#[test]
fn premium_is_required_only_for_restricted_users_and_non_premium_accounts() {
    let setup = |premium: bool| {
        json!([
            ["user", [0, 1000], premium, 0],
            ["user", [0, 1], false, 64],
            ["user", [0, 2], false, 64],
            ["cache", [0, 2], "user", {"flags": 0}],
            ["user", [0, 3], false, 64],
            ["cache", [0, 3], "user", {"flags": 8}],
            ["user", [0, 4], false, 0],
            ["cache", [0, 4], "user", {"flags": 8}],
            ["channel", [2, 5], {"flags": 0}],
            ["items", [[0, 1], [0, 2], [0, 3], [0, 4], [2, 5], [0, 1000]]]
        ])
    };
    assert_eq!(
        picked(&observe(setup(false)), "IsPremiumRequiredForMessaging"),
        json!([true, false, true, false, false, false])
    );
    assert_eq!(
        picked(&observe(setup(true)), "IsPremiumRequiredForMessaging"),
        json!([false, false, false, false, false, false])
    );
}

#[test]
fn copy_protection_prefers_user_cache_then_peer_flags() {
    let result = observe(json!([
        ["user", [0, 1], false, 0],
        ["user", [0, 2], false, 0],
        ["cache", [0, 2], "user", {"flags": 512}],
        ["group", [1, 3], 0],
        ["group", [1, 4], 16],
        ["channel", [2, 5], {"flags": 0}],
        ["channel", [2, 6], {"flags": 256}],
        ["cache", [2, 7], "channel", {"flags": 16340}],
        ["items", [[0, 1], [0, 2], [1, 3], [1, 4], [2, 5], [2, 6], [2, 7]]]
    ]));
    assert_eq!(
        picked(&result, "CopyProtectionEnabled"),
        json!([false, true, false, true, false, true, false])
    );
}

#[test]
fn contacts_are_flagged_from_the_contact_list() {
    let result = observe(json!([
        ["user", [0, 1], false, 0],
        ["user", [0, 2], false, 0],
        ["contacts", [[0, 2]]],
        ["items", [[0, 1], [0, 2]]]
    ]));
    assert_eq!(picked(&result, "IsContact"), json!([false, true]));
}

#[test]
fn secret_chats_expose_fingerprint_and_negotiated_layer() {
    let result = observe(json!([
        ["user", [0, 5], false, 0],
        ["secret", [3, 1], "handshake", 0, [0, 5]],
        ["secret", [3, 2], "basic", 1, [0, 5]],
        ["secret", [3, 3], "sequence", 2, [0, 5]],
        ["secret", [3, 4], "terminated", 1, [0, 5]],
        ["items", [[3, 1], [3, 2], [3, 3], [3, 4]]]
    ]));
    assert_eq!(
        picked(&result, "SecretChatLayer"),
        json!([null, 7, 101, null])
    );
    let one = 72340172838076673i64;
    let two = 144680345676153346i64;
    assert_eq!(
        picked(&result, "SecretChatKeyFingerprint"),
        json!([
            null,
            [one, one, 16843009, one, one, one, one],
            [two, two, 33686018, two, two, two, two],
            [one, one, 16843009, one, one, one, one]
        ])
    );
}

#[test]
fn thread_data_and_notification_settings_come_from_stored_topics() {
    assert_eq!(
        observe(json!([
            ["threads", [2, 6], 4],
            ["thread", [2, 6], 4, "Topic", 2000000000],
            ["threads", [2, 6], 4],
            ["threads", [2, 6], 5]
        ])),
        json!([
            [null, "unmuted", [[[2, 6], 4]]],
            null,
            [["Topic", 8], "muted(until: 2000000000)", [[[2, 6], 4]]],
            [null, "unmuted", [[[2, 6], 5]]]
        ])
    );
}

#[test]
fn preference_backed_items_read_stored_values() {
    let before = observe(json!([["globals", [[0, 5]]], ["items", [[0, 5]]]]));
    assert_eq!(before[0], json!([false, "default", [null], [[0, 5]]]));
    assert_eq!(picked(&before, "BotBiometricsState"), json!([null]));
    assert_eq!(picked(&before, "BusinessChatLinks"), json!([null]));
    let after = observe(json!([
        ["preferences", [0, 5], "stored"],
        ["globals", [[0, 5], [0, 6]]],
        ["items", [[0, 5], [0, 6]]]
    ]));
    assert_eq!(
        after[1],
        json!([true, "anonymous", ["stored", null], [[0, 5], [0, 6]]])
    );
    assert_eq!(
        picked(&after, "BotBiometricsState"),
        json!([[true, false], null])
    );
    assert_eq!(
        picked(&after, "BusinessChatLinks"),
        json!([["stored"], ["stored"]])
    );
}
