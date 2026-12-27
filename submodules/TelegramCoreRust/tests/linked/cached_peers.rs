use crate::common::batch;
use serde_json::{json, Value};

const SETTINGS: &str = "messages.getPeerSettings";
const FULL_USER: &str = "users.getFullUser";
const FULL_GROUP: &str = "messages.getFullChat";
const FULL_CHANNEL: &str = "channels.getFullChannel";
const PARTICIPANT: &str = "channels.getParticipant";
const CONNECTED_BOTS: &str = "account.getConnectedBots";
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const SECRET: i64 = 3 << 32;
const MONOFORUM: i32 = 1 << 13;
const USER: i64 = 71;
const SELF: i64 = 1_000;
const GROUP_ID: i64 = GROUP + 40;
const CHANNEL_ID: i64 = CHANNEL + 41;
const SECRET_ID: i64 = SECRET + 43;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch("linked-cached_peers", &inputs)) {
        assert_eq!(&actual, expected, "{name}");
    }
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire<const N: usize>(parts: [Vec<u8>; N]) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut data = words(&[0x1cb5c415, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}

fn text(value: &str) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn peer_settings(fields: Vec<u8>) -> Vec<u8> {
    wire([
        words(&[0x6880b94d, 0x2441c84b]),
        fields,
        vector(&[]),
        vector(&[]),
    ])
}

fn user_full<const N: usize>(fields: [Vec<u8>; N]) -> Vec<u8> {
    wire([
        words(&[0x3b6d152e, 0x12c774ad]),
        wire(fields),
        vector(&[]),
        vector(&[]),
    ])
}

fn chat_full<const N: usize>(fields: [Vec<u8>; N]) -> Vec<u8> {
    wire([words(&[0xe5d7d19c]), wire(fields), vector(&[]), vector(&[])])
}

fn settings_user_request() -> Vec<u8> {
    wire([words(&[0xefd9a6a2, 0xdde8a54c]), long(USER), long(1071)])
}

fn settings_group_request() -> Vec<u8> {
    wire([words(&[0xefd9a6a2, 0x35a95cb9]), long(40)])
}

fn full_user_request() -> Vec<u8> {
    wire([words(&[0xb60f5918, 0xf21158c6]), long(USER), long(1071)])
}

fn full_group_request() -> Vec<u8> {
    wire([words(&[0xaeb00b34]), long(40)])
}

fn input_channel(id: i64) -> Vec<u8> {
    wire([words(&[0xf35aec28]), long(id), long(id + 1000)])
}

fn full_channel_request(id: i64) -> Vec<u8> {
    wire([words(&[0x08736a09]), input_channel(id)])
}

fn participant_request(id: i64) -> Vec<u8> {
    wire([
        words(&[0xa0ab6cc6]),
        input_channel(id),
        words(&[0x7da07ec9]),
    ])
}

fn overlay(mut base: Value, changes: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(changes.as_object().unwrap().clone());
    base
}

fn request(changes: Value) -> Value {
    overlay(
        json!({"users": [], "peers": [], "caches": [], "messages": [], "methods": [], "replies": {}, "actions": []}),
        changes,
    )
}

fn group() -> Value {
    json!({"kind": "group", "id": GROUP_ID, "title": "Group", "creationDate": 1, "version": 1, "flags": 0, "participantCount": 2})
}

fn channel(id: i64, flags: i32, hash: Option<i64>) -> Value {
    json!({"kind": "channel", "id": CHANNEL + id, "title": "Channel", "creationDate": 1, "version": 1, "flags": flags, "hash": hash})
}

fn community(id: i64) -> Value {
    json!({"kind": "community", "id": CHANNEL + id, "title": "Community", "creationDate": 1, "flags": 0, "hash": id + 1000})
}

fn secret(id: i64, peer: i64) -> Value {
    json!({
        "kind": "secret", "id": SECRET + id, "regularPeer": peer, "creationDate": 1,
        "hash": 142, "role": 0, "embeddedState": 2
    })
}

fn fetch(peer: i64, refresh: &str) -> Value {
    json!({"op": "refresh", "peer": peer, "refresh": refresh})
}

fn snapshot(peer: i64, expected: &Value) -> Value {
    let fields: Vec<_> = expected.as_object().unwrap().keys().collect();
    json!({"op": "cache", "peer": peer, "fields": fields})
}

fn amount(value: i64) -> Value {
    json!({"value": value.to_string(), "nanos": 0})
}

fn message(peer: i64, id: i32) -> Value {
    json!({"peer": peer, "namespace": 0, "id": id})
}

fn notification(until: i32, previews: &str) -> Value {
    json!({"mute": {"kind": "muted", "until": until}, "previews": previews})
}

#[test]
fn supplemental_user_preserves_bio_and_caches_rich_status_settings() {
    let fields = wire([
        words(&[0x003fff9f]),
        text("Approval group"),
        words(&[120]),
        long(72),
        text("https://example.org/manage"),
        long(45),
        text("2024-09"),
        text("AE"),
        words(&[130, 140]),
        long(73),
        long(74),
    ]);
    let cached = json!({
        "kind": "user", "about": "Stored bio", "status": {
            "flags": 958, "requestChatTitle": "Approval group", "requestChatDate": 120, "requestChatIsChannel": true,
            "managingBot": {"peer": 72, "url": "https://example.org/manage", "isPaused": true, "canReply": true},
            "paidMessageStars": amount(45), "registrationDate": "2024-09", "phoneCountry": "AE",
            "nameChangeDate": 130, "photoChangeDate": 140, "botInviter": 73, "botOwner": 74
        }
    });
    check(&[(
        "cached second supplemental refresh skips the network",
        request(json!({
            "users": [USER], "caches": [{"kind": "user", "peer": USER, "about": "Stored bio", "flags": 0}],
            "methods": [SETTINGS], "replies": {(SETTINGS): [peer_settings(fields)]},
            "actions": [fetch(USER, "supplemental"), snapshot(USER, &cached), fetch(USER, "supplemental"), snapshot(USER, &cached)]
        })),
        json!({"trace": [true, cached, true, cached], "payloads": {(SETTINGS): [settings_user_request()]}}),
    )]);
}

#[test]
fn supplemental_group_and_channel_use_typed_caches_and_distinct_input_peers() {
    let group_cache = json!({"kind": "group", "statusFlags": 258});
    let channel_cache = json!({"kind": "channel", "statusFlags": 136});
    check(&[(
        "group and channel status refreshes",
        request(json!({
            "peers": [group(), channel(41, 0, Some(1041))],
            "methods": [SETTINGS], "replies": {(SETTINGS): [peer_settings(words(&[0x101])), peer_settings(words(&[0x84]))]},
            "actions": [
                fetch(GROUP_ID, "supplemental"), fetch(CHANNEL_ID, "supplemental"),
                fetch(GROUP_ID, "supplemental"), fetch(CHANNEL_ID, "supplemental"),
                snapshot(GROUP_ID, &group_cache), snapshot(CHANNEL_ID, &channel_cache)
            ]
        })),
        json!({
            "trace": [true, true, true, true, group_cache, channel_cache],
            "payloads": {(SETTINGS): [
                settings_group_request(),
                wire([words(&[0xefd9a6a2, 0x27bcbbfc]), long(41), long(1041)])
            ]}
        }),
    )]);
}

#[test]
fn frozen_group_refreshes_keep_previous_storage() {
    let cached = json!({"kind": "group", "about": "Stored group", "statusFlags": null});
    check(&[(
        "frozen group settings and full-chat calls",
        request(json!({
            "peers": [group()], "caches": [{"kind": "group", "peer": GROUP_ID, "about": "Stored group"}],
            "methods": [SETTINGS, FULL_GROUP],
            "replies": {(SETTINGS): ["FROZEN_METHOD_INVALID"], (FULL_GROUP): ["FROZEN_METHOD_INVALID"]},
            "actions": [
                snapshot(GROUP_ID, &cached), fetch(GROUP_ID, "supplemental"), snapshot(GROUP_ID, &cached),
                fetch(GROUP_ID, "full"), snapshot(GROUP_ID, &cached)
            ]
        })),
        json!({
            "trace": [cached, false, cached, false, cached],
            "payloads": {(SETTINGS): [settings_group_request()], (FULL_GROUP): [full_group_request()]}
        }),
    )]);
}

#[test]
fn ineligible_peers_skip_transport_and_missing_peers_wait_for_insertion() {
    let missing = CHANNEL + 77;
    check(&[(
        "ineligible peers and two operations pending on a missing peer",
        request(json!({
            "peers": [channel(41, MONOFORUM, Some(1041)), community(42), secret(43, 73), channel(44, 0, None)],
            "methods": [SETTINGS, FULL_USER, FULL_CHANNEL, PARTICIPANT],
            "actions": [
                fetch(CHANNEL_ID, "supplemental"), fetch(CHANNEL + 42, "supplemental"), fetch(SECRET_ID, "supplemental"),
                fetch(CHANNEL + 44, "supplemental"), fetch(SECRET_ID, "full"), fetch(CHANNEL + 44, "full"),
                {"op": "refresh", "peer": CHANNEL + 44, "refresh": "full", "terminal": true},
                {"op": "start", "peer": missing, "handle": "refreshes", "calls": ["supplemental", "full"]},
                {"op": "exists", "peer": missing},
                {"op": "peek", "handle": "refreshes"},
                {"op": "insert", "seed": channel(77, 0, None)},
                {"op": "await", "handle": "refreshes"},
                {"op": "exists", "peer": missing}
            ]
        })),
        json!({
            "trace": [false, false, false, false, false, false, true, null, false, null, null, [false, false], true],
            "payloads": {(SETTINGS): [], (FULL_USER): [], (FULL_CHANNEL): [], (PARTICIPANT): []}
        }),
    )]);
}

#[test]
fn full_user_maps_flags_and_known_fields_and_stores_notifications() {
    let payload = user_full([
        words(&[0x609070f3, 0x078147c0]),
        long(USER),
        text("Remote bio"),
        words(&[0x2441c84b, 0x3]),
        words(&[0x99622c0c, 0x5, 0xbc799737, 9300]),
        words(&[16, 4, 3600]),
        long(81),
        words(&[17, 18]),
        long(19),
        long(82),
    ]);
    let cached = json!({
        "kind": "user", "about": "Remote bio", "flags": 2047,
        "isBlocked": true, "voiceCallsAvailable": true, "videoCallsAvailable": true, "callsPrivate": true,
        "canPinMessages": true, "voiceMessagesAvailable": false, "hasScheduledMessages": true, "commonGroupCount": 4,
        "pinnedMessage": message(USER, 16), "autoremoveTimeout": {"value": 3600}, "statusFlags": 18,
        "personalChannel": {"value": {"id": CHANNEL + 81, "subscriberCount": null, "topMessageId": 17}},
        "starGiftsCount": 18, "sendPaidMessageStars": amount(19), "botManager": 82
    });
    check(&[(
        "full remote user merges a preexisting local flag",
        request(json!({
            "users": [USER], "caches": [{"kind": "user", "peer": USER, "flags": 2}],
            "methods": [FULL_USER], "replies": {(FULL_USER): [payload]},
            "actions": [fetch(USER, "full"), snapshot(USER, &cached), {"op": "notification", "peer": USER}]
        })),
        json!({"trace": [true, cached, notification(9300, "hide")], "payloads": {(FULL_USER): [full_user_request()]}}),
    )]);
}

#[test]
fn full_self_uses_input_self_and_persists_connected_bot_metadata() {
    let payload = user_full([
        words(&[1 << 29, 0]),
        long(SELF),
        words(&[0x2441c84b, 0, 0x99622c0c, 0, 2]),
    ]);
    let bot = wire([
        words(&[0x033ed001, 7]),
        long(USER),
        words(&[0xb88cf373, 5, 0xa0624cf7, 1]),
        text("Laptop"),
        words(&[7000]),
        text("Dubai"),
    ]);
    let cached = json!({
        "kind": "user", "flags": 0, "voiceMessagesAvailable": true, "autoremoveTimeout": {"value": null},
        "commonGroupCount": 2, "connectedBot": {"id": USER, "device": "Laptop", "date": 7000, "location": "Dubai"}
    });
    check(&[(
        "self full user and connected bots without a seeded peer",
        request(json!({
            "methods": [FULL_USER, CONNECTED_BOTS], "replies": {
                (FULL_USER): [payload],
                (CONNECTED_BOTS): [wire([words(&[0x17d7f87b]), vector(&[bot]), vector(&[])])]
            },
            "actions": [fetch(SELF, "full"), snapshot(SELF, &cached)]
        })),
        json!({
            "trace": [true, cached],
            "payloads": {(FULL_USER): [words(&[0xb60f5918, 0xf7c1b13f])], (CONNECTED_BOTS): [words(&[0x4ea4c80f])]}
        }),
    )]);
}

#[test]
fn secret_refreshes_update_the_regular_user_and_preserve_secret_cache() {
    let cached_secret = json!({
        "kind": "secret", "status": {
            "flags": 2, "requestChatTitle": null, "requestChatDate": null, "requestChatIsChannel": null,
            "managingBot": null, "paidMessageStars": null, "registrationDate": null, "phoneCountry": null,
            "nameChangeDate": null, "photoChangeDate": null, "botInviter": null, "botOwner": null
        }
    });
    let supplemental = json!({"kind": "user", "statusFlags": 16});
    let full = json!({"kind": "user", "about": "Associated user", "statusFlags": 2});
    check(&[(
        "associated regular user receives both refreshes",
        request(json!({
            "users": [USER], "peers": [secret(43, USER)],
            "caches": [{"kind": "secret", "peer": SECRET_ID, "statusFlags": 2}],
            "methods": [SETTINGS, FULL_USER], "replies": {
                (SETTINGS): [peer_settings(words(&[2]))],
                (FULL_USER): [user_full([words(&[2, 0]), long(USER), text("Associated user"), words(&[0x2441c84b, 1, 0x99622c0c, 0, 2])])]
            },
            "actions": [
                fetch(SECRET_ID, "supplemental"), snapshot(USER, &supplemental), fetch(SECRET_ID, "full"),
                snapshot(USER, &full), snapshot(SECRET_ID, &cached_secret)
            ]
        })),
        json!({
            "trace": [true, supplemental, true, full, cached_secret],
            "payloads": {(SETTINGS): [settings_user_request()], (FULL_USER): [full_user_request()]}
        }),
    )]);
}

#[test]
fn full_group_preserves_participant_roles_inviter_pin_theme_and_reactions() {
    let member = wire([
        words(&[0x38e79fde, 1]),
        long(SELF),
        long(USER),
        words(&[123]),
        text("Host"),
    ]);
    let creator = wire([words(&[0xe1f867b8, 0]), long(USER)]);
    let payload = chat_full([
        words(&[0x2633421b, 0x003741c0]),
        long(40),
        text("Group bio"),
        wire([
            words(&[0x3cbc93f8]),
            long(40),
            vector(&[member, creator]),
            words(&[9]),
        ]),
        words(&[0x99622c0c, 0, 30, 86400]),
        text("sun"),
        words(&[5]),
        vector(&[]),
        words(&[0x52928bca, 0, 6]),
    ]);
    let cached = json!({
        "kind": "group", "about": "Group bio", "flags": 5, "hasScheduledMessages": true,
        "participants": {"version": 9, "participants": [
            {"kind": "member", "id": SELF, "invitedBy": USER, "invitedAt": 123, "rank": "Host"},
            {"kind": "creator", "id": USER, "rank": null}
        ]},
        "invitedBy": USER, "pinnedMessage": message(GROUP_ID, 30), "autoremoveTimeout": {"value": 86400},
        "chatTheme": {"type": 0, "emoticon": "sun"}, "inviteRequestsPending": 5,
        "reactionSettings": {"allowedReactions": {"_d": 0}, "maxReactionCount": 6}
    });
    check(&[(
        "full group stores all selected fields",
        request(json!({
            "peers": [group()], "methods": [FULL_GROUP], "replies": {(FULL_GROUP): [payload]},
            "actions": [fetch(GROUP_ID, "full"), snapshot(GROUP_ID, &cached)]
        })),
        json!({"trace": [true, cached], "payloads": {(FULL_GROUP): [full_group_request()]}}),
    )]);
}

fn seeded_message(id: i32, body: &str) -> Value {
    json!({"peer": CHANNEL_ID, "namespace": 0, "id": id, "timestamp": id + 100, "flags": 4, "text": body})
}

#[test]
fn full_channel_combines_participant_data_and_applies_the_minimum_message() {
    let payload = chat_full([
        words(&[0xc4c4dd40, 0x4118426f, 0x01012247]),
        long(41),
        text("Channel bio"),
        words(&[100, 6, 4, 5, 0, 0, 0]),
        wire([words(&[0x2331b22d]), long(0)]),
        words(&[0x99622c0c, 0]),
        vector(&[]),
        words(&[12, 20]),
        long(42),
        words(&[7, 3600, 0xeafc32bc, 8, 9]),
    ]);
    let participant = wire([
        words(&[0xdfb80317, 0xa9478a1a, 1]),
        long(SELF),
        long(USER),
        words(&[222]),
        vector(&[]),
        vector(&[]),
    ]);
    let messages =
        json!({"op": "messages", "peer": CHANNEL_ID, "namespace": 0, "messages": [12, 20, 21]});
    let cached = json!({
        "kind": "channel", "isNotAccessible": false, "about": "Channel bio", "flags": 32_987,
        "participants": {"member": 100, "admin": 6, "banned": 5, "kicked": 4},
        "pinnedMessage": null, "minAvailableMessage": message(CHANNEL_ID, 20),
        "discussion": {"value": CHANNEL + 42}, "autoremoveTimeout": {"value": 3600},
        "hasScheduledMessages": true, "invitedBy": USER, "invitedOn": 222,
        "reactionSettings": {"allowedReactions": {"_d": 2}, "maxReactionCount": 8, "starsAllowed": true},
        "viewForumAsMessages": true, "membersHidden": true, "boostsToUnrestrict": 9
    });
    check(&[(
        "channel refresh replaces inaccessible cache and prunes messages through the minimum ID",
        request(json!({
            "peers": [channel(41, 0, Some(1041))], "caches": [{"kind": "channel", "peer": CHANNEL_ID, "inaccessible": true}],
            "messages": [seeded_message(12, "old pin"), seeded_message(20, "minimum"), seeded_message(21, "survivor")],
            "methods": [FULL_CHANNEL, PARTICIPANT], "replies": {(FULL_CHANNEL): [payload], (PARTICIPANT): [participant]},
            "actions": [messages, fetch(CHANNEL_ID, "full"), snapshot(CHANNEL_ID, &cached), messages]
        })),
        json!({
            "trace": [["old pin", "minimum", "survivor"], true, cached, [null, null, "survivor"]],
            "payloads": {(FULL_CHANNEL): [full_channel_request(41)], (PARTICIPANT): [participant_request(41)]}
        }),
    )]);
}

#[test]
fn channel_errors_replace_stale_data_and_monoforum_skips_participant_rpc() {
    let reset = json!({"kind": "channel", "isNotAccessible": true, "about": null});
    let stale = json!({"kind": "channel", "isNotAccessible": false, "about": "Stale"});
    let mono = CHANNEL + 42;
    check(&[(
        "both full-channel errors clear the old bio",
        request(json!({
            "peers": [channel(41, 0, Some(1041)), channel(42, MONOFORUM, Some(1042))],
            "caches": [
                {"kind": "channel", "peer": CHANNEL_ID, "inaccessible": false, "about": "Stale"},
                {"kind": "channel", "peer": mono, "inaccessible": false, "about": "Stale"}
            ],
            "methods": [FULL_CHANNEL, PARTICIPANT],
            "replies": {(FULL_CHANNEL): ["CHANNEL_PRIVATE", "CHANNEL_INVALID"], (PARTICIPANT): ["USER_NOT_PARTICIPANT"]},
            "actions": [
                snapshot(CHANNEL_ID, &stale), snapshot(mono, &stale),
                fetch(CHANNEL_ID, "full"), fetch(mono, "full"),
                snapshot(CHANNEL_ID, &reset), snapshot(mono, &reset)
            ]
        })),
        json!({
            "trace": [stale, stale, true, true, reset, reset],
            "payloads": {(FULL_CHANNEL): [full_channel_request(41), full_channel_request(42)], (PARTICIPANT): [participant_request(41)]}
        }),
    )]);
}

#[test]
fn community_updates_distinguish_link_visibility_and_preserve_omitted_notifications() {
    let photo = wire([words(&[0x2331b22d]), long(0)]);
    let links = vector(&[
        wire([words(&[0x76141ebd, 5, 0x997275b5, 0x36c6019a]), long(42)]),
        wire([words(&[0x76141ebd, 1, 0xbc799737, 0xa2a5371e]), long(43)]),
        wire([words(&[0x76141ebd, 0, 0xa2a5371e]), long(44)]),
    ]);
    let initial = json!({
        "kind": "community", "about": "Community bio", "photo": null, "adminsCount": 3, "kickedCount": 4,
        "pendingRequests": 5, "linkedPeers": [
            {"id": GROUP + 42, "visible": true, "canViewHistory": true},
            {"id": CHANNEL + 43, "visible": false, "canViewHistory": false},
            {"id": CHANNEL + 44, "visible": null, "canViewHistory": false}
        ]
    });
    let updated = json!({
        "kind": "community", "about": "Updated bio", "photo": null, "adminsCount": null, "kickedCount": null,
        "pendingRequests": null, "linkedPeers": []
    });
    let reset = json!({"kind": "community", "about": null, "linkedPeers": []});
    let notify = json!({"op": "notification", "peer": CHANNEL_ID});
    check(&[(
        "full community, omitted notification field, and private-channel reset",
        request(json!({
            "peers": [community(41)], "methods": [FULL_CHANNEL, PARTICIPANT], "replies": {(FULL_CHANNEL): [
                chat_full([words(&[0x706702fb, 15]), long(41), text("Community bio"), photo.clone(),
                           links, words(&[0x99622c0c, 4, 9300, 3, 4, 5])]),
                chat_full([words(&[0x706702fb, 0]), long(41), text("Updated bio"), photo, vector(&[])]),
                "CHANNEL_PRIVATE"
            ]},
            "actions": [
                fetch(CHANNEL_ID, "full"), snapshot(CHANNEL_ID, &initial), notify,
                fetch(CHANNEL_ID, "full"), snapshot(CHANNEL_ID, &updated), notify,
                fetch(CHANNEL_ID, "full"), snapshot(CHANNEL_ID, &reset)
            ]
        })),
        json!({
            "trace": [true, initial, notification(9300, "default"), true, updated, notification(9300, "default"), true, reset],
            "payloads": {(FULL_CHANNEL): vec![full_channel_request(41); 3], (PARTICIPANT): []}
        }),
    )]);
}
