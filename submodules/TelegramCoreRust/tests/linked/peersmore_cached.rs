use serde_json::{json, Value};

type Bytes = Vec<u8>;

const FULL_USER: &str = "users.getFullUser";
const BOT_INFO: &str = "bots.getBotInfo";
const PREVIEW_INFO: &str = "bots.getPreviewInfo";
const PREVIEWS: &str = "bots.getPreviewMedias";
const CONNECTED: &str = "account.getConnectedBots";
const FULL_GROUP: &str = "messages.getFullChat";
const FULL_CHANNEL: &str = "channels.getFullChannel";
const PARTICIPANT: &str = "channels.getParticipant";
const SETTINGS: &str = "messages.getPeerSettings";
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const SECRET: i64 = 3 << 32;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn int(value: i32) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn raw(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn text(value: &str) -> Bytes {
    raw(value.as_bytes())
}

fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn peer_user(id: i64) -> Bytes {
    join(&[words(&[0x59511722]), long(id)])
}

fn peer_channel(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}

fn user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ])
}

fn bot(id: i64, editable: bool) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3 | 1 << 14, if editable { 2 } else { 0 }]),
        long(id),
        long(id + 1000),
        text("Bot"),
        int(1),
    ])
}

fn supergroup(id: i64, participants: i32) -> Bytes {
    join(&[
        words(&[0x7ad15240, 1 << 13 | 1 << 8 | 1 << 17, 0]),
        long(id),
        long(id + 1000),
        text("Channel"),
        words(&[0x37c1011c]),
        int(1),
        int(participants),
    ])
}

fn basic_group(id: i64) -> Bytes {
    join(&[
        words(&[0x41cbf256, 0]),
        long(id),
        text("Group"),
        words(&[0x37c1011c]),
        int(2),
        int(1),
        int(1),
    ])
}

fn community(id: i64) -> Bytes {
    join(&[
        words(&[0x65efe954, 1 << 13, 0]),
        long(id),
        long(id + 1000),
        text("Community"),
        words(&[0x37c1011c]),
        int(1),
    ])
}

fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(id + 1000)])
}

fn document(id: i64) -> Bytes {
    join(&[
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        raw(&[1]),
        int(100),
        text("image/webp"),
        long(10),
        int(4),
        vector(vec![]),
    ])
}

fn document_media(id: i64) -> Bytes {
    join(&[words(&[0x52d8ccd9, 1]), document(id)])
}

fn preview(date: i32, media: Bytes) -> Bytes {
    join(&[words(&[0x23e91ba3]), int(date), media])
}

fn settings() -> Bytes {
    words(&[0x2441c84b, 0])
}

fn notify() -> Bytes {
    words(&[0x99622c0c, 0])
}

fn user_full(id: i64, flags2: u32, common: i32, optional: Bytes, users: Vec<Bytes>) -> Bytes {
    join(&[
        words(&[0x3b6d152e, 0x12c774ad, 0, flags2]),
        long(id),
        settings(),
        notify(),
        int(common),
        optional,
        vector(vec![supergroup(90, 1234)]),
        vector(users),
    ])
}

fn plain_user_full(id: i64) -> Bytes {
    user_full(id, 0, 0, vec![], vec![])
}

fn peer_settings_reply() -> Bytes {
    join(&[
        words(&[0x6880b94d]),
        settings(),
        vector(vec![]),
        vector(vec![]),
    ])
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-peersmore_cached",
        &[json!({"replies": replies, "actions": actions})],
    )
    .remove(0)
}

#[test]
fn a_full_user_stores_business_profile_rating_and_note() {
    let recipients = |flags: u32| words(&[0x21108ff7, flags]);
    let optional = join(&[
        words(&[0x8c92b098, 1]),
        text("Asia/Dubai"),
        vector(vec![join(&[words(&[0x120b1ab9]), int(60), int(120)])]),
        words(&[0xac5c1af7, 0]),
        text("Main st"),
        words(&[0xe519abab]),
        int(3),
        recipients(4),
        int(7),
        words(&[0xef156a5c, 1]),
        int(4),
        words(&[0xc9b9e2b9]),
        recipients(1 | 32),
        words(&[0x5a0a066d, 0]),
        text("Hello"),
        text("World"),
        words(&[0x6c8e1e06, 1]),
        int(5),
        int(6),
        int(1990),
        long(90),
        int(17),
        words(&[0xdd0c66f2, 1]),
        long(72),
        int(100),
        int(6),
        words(&[0x1b0e4f07, 1]),
        int(2),
        long(10),
        long(20),
        long(30),
        int(500),
        words(&[0x751f3146]),
        text("note"),
        vector(vec![]),
    ]);
    let out = run(
        json!({ (FULL_USER): [user_full(71, 0x7f | 1 << 11 | 1 << 18 | 1 << 22, 3, optional, vec![])] }),
        json!([
            ["seed", [user(71)], []],
            ["fetch", 71],
            [
                "cache",
                71,
                [
                    "businessHours",
                    "businessLocation",
                    "greetingMessage",
                    "awayMessage",
                    "businessIntro",
                    "birthday",
                    "personalChannel",
                    "starRefProgram",
                    "pendingStarRating",
                    "note",
                    "commonGroupCount"
                ]
            ]
        ]),
    );
    let everyone = |categories: i32, exclude: bool| json!({"categories": categories, "additionalPeers": [], "excludePeers": [], "exclude": exclude});
    assert_eq!(
        out["results"],
        json!([true, {
            "type": "CachedUserData",
            "businessHours": {"timezoneId": "Asia/Dubai", "weeklyTimeIntervals": [{"startMinute": 60, "endMinute": 120}]},
            "businessLocation": {"address": "Main st", "coordinates": null},
            "greetingMessage": {"shortcutId": 3, "recipients": everyone(4, false), "inactivityDays": 7},
            "awayMessage": {"shortcutId": 4, "recipients": everyone(1, true), "schedule": "always", "sendWhenOffline": true},
            "businessIntro": {"known": {"title": "Hello", "text": "World", "stickerFile": null}},
            "birthday": {"day": 5, "month": 6, "year": 1990},
            "personalChannel": {"known": {"peerId": CHANNEL + 90, "subscriberCount": 1234, "topMessageId": 17}},
            "starRefProgram": {"botId": 72, "commissionPermille": 100, "durationMonths": 6, "endDate": null, "dailyRevenuePerUser": null},
            "pendingStarRating": {"rating": {"level": 2, "currentLevelStars": 10, "stars": 20, "nextLevelStars": 30}, "timestamp": 500},
            "note": {"text": "note", "entities": []},
            "commonGroupCount": 3
        }])
    );
    assert_eq!(
        out["requests"][FULL_USER],
        json!([join(&[words(&[0xb60f5918]), input_user(71)])])
    );
}

#[test]
fn bots_load_editable_info_and_previews_and_drop_them_on_errors() {
    let bot_info = join(&[
        words(&[0xe8a775b0]),
        text("Name"),
        text("About"),
        text("Desc"),
    ]);
    let preview_info = join(&[
        words(&[0x0ca71d64]),
        vector(vec![
            preview(11, document_media(5)),
            preview(12, words(&[0x3ded6320])),
        ]),
        vector(vec![text("de")]),
    ]);
    let medias = vector(vec![
        preview(21, document_media(6)),
        preview(22, words(&[0x3ded6320])),
    ]);
    let out = run(
        json!({
            (FULL_USER): [plain_user_full(81), plain_user_full(82), plain_user_full(81), plain_user_full(82)],
            (BOT_INFO): [bot_info, "BOT_INVALID"],
            (PREVIEW_INFO): [preview_info, "BOT_INVALID"],
            (PREVIEWS): [medias, "BOT_INVALID"]
        }),
        json!([
            ["seed", [bot(81, true), bot(82, false)], []],
            ["watch", 81],
            ["fetch", 81],
            ["live", 81, ["editableBotInfo"]],
            ["cache", 81, ["editableBotInfo", "botPreview"]],
            ["fetch", 82],
            ["cache", 82, ["editableBotInfo", "botPreview"]],
            ["fetch", 81],
            ["cache", 81, ["editableBotInfo", "botPreview"]],
            ["fetch", 82],
            ["cache", 82, ["editableBotInfo", "botPreview"]]
        ]),
    );
    let cached = |info: Value, preview: Value| json!({"type": "CachedUserData", "editableBotInfo": info, "botPreview": preview});
    let previewed = |file: i64, date: i32, languages: Value| json!({"items": [{"media": ["file", file], "timestamp": date}], "alternativeLanguageCodes": languages});
    assert_eq!(
        out["results"],
        json!([
            true,
            {"type": "CachedUserData", "editableBotInfo": {"name": "Name", "about": "About", "description": "Desc"}},
            cached(Value::Null, previewed(5, 11, json!(["de"]))),
            true,
            cached(Value::Null, previewed(6, 21, json!([]))),
            true,
            cached(Value::Null, Value::Null),
            true,
            cached(Value::Null, Value::Null)
        ])
    );
    let info = join(&[words(&[0xdcd914fd, 1]), input_user(81), words(&[0])]);
    assert_eq!(out["requests"][BOT_INFO], json!([info, info]));
    let localized = join(&[words(&[0x423ab3ad]), input_user(81), words(&[0])]);
    assert_eq!(out["requests"][PREVIEW_INFO], json!([localized, localized]));
    let shown = join(&[words(&[0xa2a5594d]), input_user(82)]);
    assert_eq!(out["requests"][PREVIEWS], json!([shown, shown]));
}

#[test]
fn refreshing_the_account_and_a_secret_chat_without_its_user() {
    let none = join(&[words(&[0x17d7f87b]), vector(vec![]), vector(vec![])]);
    let out = run(
        json!({
            (FULL_USER): [user_full(1000, 0, 2, vec![], vec![user(1000)])],
            (CONNECTED): [none]
        }),
        json!([
            ["fetch", 1000],
            ["cache", 1000, ["commonGroupCount", "connectedBot"]],
            ["secret", SECRET + 43, 999],
            ["fetch", SECRET + 43]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            true,
            {"type": "CachedUserData", "commonGroupCount": 2, "connectedBot": null},
            false
        ])
    );
    assert_eq!(
        out["requests"][FULL_USER],
        json!([words(&[0xb60f5918, 0xf7c1b13f])])
    );
    assert_eq!(out["requests"][CONNECTED], json!([words(&[0x4ea4c80f])]));
}

fn bot_entry(id: i64) -> Bytes {
    join(&[words(&[0x4d8a0299, 1]), long(id)])
}

fn participant_regular() -> Bytes {
    join(&[
        words(&[0xdfb80317, 0x1bd54456, 0]),
        long(1000),
        int(123),
        vector(vec![]),
        vector(vec![]),
    ])
}

fn channel_full(flags: u32, flags2: u32, id: i64, participants: Bytes, tail: Bytes) -> Bytes {
    join(&[
        words(&[0xe5d7d19c, 0xc4c4dd40, flags, flags2]),
        long(id),
        text("About"),
        participants,
        int(0),
        int(0),
        int(0),
        join(&[words(&[0x2331b22d]), long(0)]),
        notify(),
        tail,
        vector(vec![]),
        vector(vec![]),
    ])
}

fn participant_self() -> Bytes {
    join(&[
        words(&[0xdfb80317, 0xa9478a1a, 0]),
        long(1000),
        long(55),
        int(123),
        vector(vec![]),
        vector(vec![]),
    ])
}

fn sticker_set(flags: u32, id: i64) -> Bytes {
    join(&[
        words(&[0x2dd14edc, flags]),
        long(id),
        long(id + 1),
        text("Pack"),
        text("pack"),
        int(3),
        int(4),
    ])
}

fn group_full(flags: u32, tail: Bytes) -> Bytes {
    join(&[
        words(&[0xe5d7d19c, 0x2633421b, flags]),
        long(40),
        text("Group about"),
        words(&[0x3cbc93f8]),
        long(40),
        vector(vec![]),
        int(1),
        notify(),
        tail,
        vector(vec![]),
        vector(vec![]),
    ])
}

#[test]
fn a_group_stores_bots_call_and_reaction_limits_across_refreshes() {
    let call = join(&[words(&[0xd8aa840f]), long(700), long(701)]);
    let slug = join(&[words(&[0xfe06823f]), text("live")]);
    let some = join(&[
        words(&[0x661d4037]),
        vector(vec![join(&[words(&[0x1b2286b8]), text("+")])]),
    ]);
    let flags = 1 << 3 | 1 << 12 | 1 << 18;
    let rich = group_full(flags, join(&[vector(vec![bot_entry(81)]), call, some]));
    let quiet = group_full(flags, join(&[vector(vec![]), slug, words(&[0xeafc32bc])]));
    let wrong = channel_full(0, 0, 40, vec![], join(&[vector(vec![]), int(1)]));
    let out = run(
        json!({
            (FULL_GROUP): [rich, quiet, wrong],
            (SETTINGS): [peer_settings_reply()]
        }),
        json!([
            ["seed", [], [basic_group(40)]],
            ["fetch", GROUP + 40],
            [
                "cache",
                GROUP + 40,
                ["botInfos", "activeCall", "reactionSettings", "about"]
            ],
            ["supplemental", GROUP + 40],
            ["cache", GROUP + 40, ["about"]],
            ["fetch", GROUP + 40],
            [
                "cache",
                GROUP + 40,
                ["botInfos", "activeCall", "reactionSettings"]
            ],
            ["fetch", GROUP + 40],
            ["cache", GROUP + 40, ["about"]]
        ]),
    );
    let bots = json!([{"peerId": 81, "botInfo": {
        "description": "", "photo": null, "video": null, "commands": [], "menuButton": "commands",
        "privacyPolicyUrl": null, "appSettings": null, "verifierSettings": null
    }}]);
    let about = json!({"type": "CachedGroupData", "about": "Group about"});
    assert_eq!(
        out["results"],
        json!([
            true,
            {
                "type": "CachedGroupData",
                "botInfos": bots,
                "activeCall": {"id": 700, "accessHash": 701, "title": null, "scheduleTimestamp": null, "subscribedToScheduled": false, "isStream": null},
                "reactionSettings": {"known": {"allowedReactions": {"limited": [{"builtin": "+"}]}, "maxReactionCount": null, "starsAllowed": null}},
                "about": "Group about"
            },
            true,
            about,
            true,
            {
                "type": "CachedGroupData",
                "botInfos": [],
                "activeCall": null,
                "reactionSettings": {"known": {"allowedReactions": "empty", "maxReactionCount": null, "starsAllowed": null}}
            },
            true,
            about
        ])
    );
    assert_eq!(
        out["requests"][SETTINGS],
        json!([join(&[words(&[0xefd9a6a2, 0x35a95cb9]), long(40)])])
    );
}

#[test]
fn a_supergroup_stores_every_optional_field_and_trims_old_history() {
    let geo = join(&[
        words(&[0x209b82db, 0xb2a2f663, 0]),
        55.5f64.to_le_bytes().to_vec(),
        25.25f64.to_le_bytes().to_vec(),
        long(1),
        text("Marina"),
    ]);
    let call = join(&[words(&[0xd8aa840f]), long(700), long(701)]);
    let slug = join(&[words(&[0xfe06823f]), text("live")]);
    let some = join(&[
        words(&[0x661d4037]),
        vector(vec![join(&[words(&[0x1b2286b8]), text("+")])]),
    ]);
    let flags = 1 << 4
        | 1 << 5
        | 1 << 7
        | 1 << 8
        | 1 << 9
        | 1 << 14
        | 1 << 15
        | 1 << 16
        | 1 << 21
        | 1 << 30;
    let flags2 = 1 << 3 | 1 << 10 | 1 << 11 | 1 << 12 | 1 << 14 | 1 << 15 | 1 << 19 | 1 << 20;
    let rich = channel_full(
        flags,
        flags2,
        41,
        vec![],
        join(&[
            vector(vec![bot_entry(81)]),
            long(40),
            int(9),
            int(5),
            sticker_set(1 << 3, 910),
            int(10),
            long(0),
            geo,
            int(7),
            call,
            some,
            sticker_set(1 << 7, 920),
        ]),
    );
    let emojis_first = channel_full(
        1 << 8 | 1 << 21 | 1 << 30,
        1 << 10,
        41,
        vec![],
        join(&[
            vector(vec![]),
            sticker_set(1 << 7, 930),
            int(7),
            slug,
            words(&[0x52928bca, 0]),
            sticker_set(1 << 3, 940),
        ]),
    );
    let plain = channel_full(
        1 << 8,
        1 << 10,
        41,
        vec![],
        join(&[
            vector(vec![]),
            sticker_set(0, 950),
            int(7),
            sticker_set(0, 960),
        ]),
    );
    let wrong = group_full(0, vec![]);
    let message = |id: i32, media: i64| {
        join(&[
            words(&[0xf901a47e, 1 << 9, 0]),
            int(id),
            peer_channel(41),
            int(1000 + id),
            text(if id == 5 { "old" } else { "kept" }),
            document_media(media),
        ])
    };
    let out = run(
        json!({
            (FULL_CHANNEL): [rich, emojis_first, plain, wrong],
            (PARTICIPANT): [participant_self(), participant_regular(), "USER_NOT_PARTICIPANT", "USER_NOT_PARTICIPANT"],
            (SETTINGS): [peer_settings_reply()]
        }),
        json!([
            ["seed", [], [supergroup(41, 2)]],
            ["messages", [message(5, 500), message(20, 501)]],
            ["fetch", CHANNEL + 41],
            ["texts", CHANNEL + 41, [5, 20]],
            [
                "cache",
                CHANNEL + 41,
                [
                    "flags",
                    "linkedDiscussionPeerId",
                    "peerGeoLocation",
                    "pinnedMessageId",
                    "minAvailableMessageId",
                    "migrationReference",
                    "botInfos",
                    "activeCall",
                    "reactionSettings",
                    "stickerPack",
                    "emojiPack",
                    "statsDatacenterId",
                    "invitedBy",
                    "invitedOn"
                ]
            ],
            ["supplemental", CHANNEL + 41],
            ["fetch", CHANNEL + 41],
            [
                "cache",
                CHANNEL + 41,
                [
                    "flags",
                    "linkedDiscussionPeerId",
                    "activeCall",
                    "reactionSettings",
                    "stickerPack",
                    "emojiPack"
                ]
            ],
            ["fetch", CHANNEL + 41],
            [
                "cache",
                CHANNEL + 41,
                ["reactionSettings", "stickerPack", "emojiPack"]
            ],
            ["fetch", CHANNEL + 41],
            ["cache", CHANNEL + 41, ["about"]]
        ]),
    );
    let pack = |namespace: i32, id: i64, flags: i32| {
        json!({
            "id": {"namespace": namespace, "id": id}, "flags": flags, "accessHash": id + 1, "title": "Pack",
            "shortName": "pack", "thumbnail": null, "thumbnailFileId": null, "immediateThumbnailData": null,
            "hash": 4, "count": 3
        })
    };
    let reactions = |allowed: Value| json!({"known": {"allowedReactions": allowed, "maxReactionCount": null, "starsAllowed": false}});
    let call = json!({"id": 700, "accessHash": 701, "title": null, "scheduleTimestamp": null, "subscribedToScheduled": false, "isStream": null});
    let results = &out["results"];
    assert_eq!(results[0], json!(true));
    assert_eq!(results[1], json!([null, "kept"]));
    assert_eq!(
        results[2],
        json!({
            "type": "CachedChannelData",
            "flags": 4 | 8 | 32 | 256 | 512 | 1024 | 2048 | 4096 | 8192 | 16384,
            "linkedDiscussionPeerId": {"known": null},
            "peerGeoLocation": {"latitude": 25.25, "longitude": 55.5, "address": "Marina"},
            "pinnedMessageId": null,
            "minAvailableMessageId": [CHANNEL + 41, 0, 10],
            "migrationReference": {"maxMessageId": [GROUP + 40, 0, 9]},
            "botInfos": [{"peerId": 81, "botInfo": {
                "description": "", "photo": null, "video": null, "commands": [], "menuButton": "commands",
                "privacyPolicyUrl": null, "appSettings": null, "verifierSettings": null
            }}],
            "activeCall": call,
            "reactionSettings": reactions(json!({"limited": [{"builtin": "+"}]})),
            "stickerPack": pack(1, 910, 1),
            "emojiPack": pack(8, 920, 16),
            "statsDatacenterId": 0,
            "invitedBy": 55,
            "invitedOn": null
        })
    );
    assert_eq!(results[3], json!(true));
    assert_eq!(results[4], json!(true));
    assert_eq!(
        results[5],
        json!({
            "type": "CachedChannelData",
            "flags": 8,
            "linkedDiscussionPeerId": {"known": null},
            "activeCall": null,
            "reactionSettings": reactions(json!("all")),
            "stickerPack": pack(8, 930, 16),
            "emojiPack": pack(1, 940, 1)
        })
    );
    assert_eq!(results[6], json!(true));
    assert_eq!(
        results[7],
        json!({
            "type": "CachedChannelData",
            "reactionSettings": reactions(json!("empty")),
            "stickerPack": pack(0, 950, 0),
            "emojiPack": pack(0, 960, 0)
        })
    );
    assert_eq!(results[8], json!(true));
    assert_eq!(
        results[9],
        json!({"type": "CachedChannelData", "about": "About"})
    );
    let request = join(&[words(&[0x08736a09]), input_channel(41)]);
    assert_eq!(
        out["requests"][FULL_CHANNEL],
        json!([request, request, request, request])
    );
}

#[test]
fn communities_store_linked_peers_and_supplemental_settings() {
    let linked = |flags: u32, visible: Bytes, id: i64| {
        join(&[words(&[0x76141ebd, flags]), visible, peer_channel(id)])
    };
    let full = join(&[
        words(&[0xe5d7d19c, 0x706702fb, 7]),
        long(44),
        text("Hub"),
        words(&[0x2331b22d]),
        long(0),
        vector(vec![
            linked(1 | 4, words(&[0x997275b5]), 41),
            linked(1, words(&[0xbc799737]), 42),
            linked(0, vec![], 43),
        ]),
        int(3),
        int(2),
        int(5),
        vector(vec![]),
        vector(vec![]),
    ]);
    let out = run(
        json!({
            (FULL_CHANNEL): [full]
        }),
        json!([
            ["seed", [], [community(44), community(45)]],
            ["fetch", CHANNEL + 44],
            [
                "cache",
                CHANNEL + 44,
                [
                    "about",
                    "linkedPeers",
                    "adminsCount",
                    "kickedCount",
                    "pendingRequests"
                ]
            ],
            ["supplemental", CHANNEL + 44],
            ["cache", CHANNEL + 44, ["about"]],
            ["supplemental", CHANNEL + 45],
            ["cache", CHANNEL + 45, ["about"]]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            true,
            {
                "type": "CachedCommunityData",
                "about": "Hub",
                "linkedPeers": [
                    {"peerId": CHANNEL + 41, "visible": true, "canViewHistory": true},
                    {"peerId": CHANNEL + 42, "visible": false, "canViewHistory": false},
                    {"peerId": CHANNEL + 43, "visible": null, "canViewHistory": false}
                ],
                "adminsCount": 3,
                "kickedCount": 2,
                "pendingRequests": 5
            },
            false,
            {"type": "CachedCommunityData", "about": "Hub"},
            false,
            null
        ])
    );
}

#[test]
fn any_full_channel_error_replaces_the_cached_data_with_an_inaccessible_record() {
    let full = channel_full(0, 0, 41, vec![], join(&[vector(vec![]), int(1)]));
    let out = run(
        json!({
            (FULL_CHANNEL): [full, "FLOOD_TEST"],
            (PARTICIPANT): ["USER_NOT_PARTICIPANT", "USER_NOT_PARTICIPANT"]
        }),
        json!([
            ["seed", [], [supergroup(41, 2)]],
            ["fetch", CHANNEL + 41],
            ["cache", CHANNEL + 41, ["about", "isNotAccessible"]],
            ["fetch", CHANNEL + 41],
            ["cache", CHANNEL + 41, ["about", "isNotAccessible"]]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            true,
            {"type": "CachedChannelData", "about": "About", "isNotAccessible": false},
            true,
            {"type": "CachedChannelData", "about": null, "isNotAccessible": true}
        ])
    );
}
