use crate::common::batch;
use serde_json::{json, Value};

const SUITE: &str = "linked-channels";
const CREATOR: i32 = 1 << 1;
const FORUM: i32 = 1 << 11;
const MONOFORUM: i32 = 1 << 13;
const IN_NEWS: i32 = 1 << 15;
const CHANGE_INFO: i32 = 1 << 0;
const POST_MESSAGES: i32 = 1 << 1;
const EDIT_MESSAGES: i32 = 1 << 2;
const DELETE_MESSAGES: i32 = 1 << 3;
const BAN_USERS: i32 = 1 << 4;
const INVITE_USERS: i32 = 1 << 5;
const PIN_MESSAGES: i32 = 1 << 7;
const ADD_ADMINS: i32 = 1 << 9;
const BE_ANONYMOUS: i32 = 1 << 10;
const MANAGE_CALLS: i32 = 1 << 11;
const MANAGE_TOPICS: i32 = 1 << 13;
const POST_STORIES: i32 = 1 << 14;
const EDIT_STORIES: i32 = 1 << 15;
const DELETE_STORIES: i32 = 1 << 16;
const MANAGE_DIRECT: i32 = 1 << 17;
const MANAGE_RANKS: i32 = 1 << 18;
const MANAGE_WELCOME_MESSAGES: i32 = 1 << 20;
const BAN_STICKERS: i32 = 1 << 3;
const BAN_INLINE: i32 = 1 << 6;
const BAN_POLLS: i32 = 1 << 8;
const BAN_CHANGE_INFO: i32 = 1 << 10;
const BAN_ADD_MEMBERS: i32 = 1 << 15;
const BAN_PIN: i32 = 1 << 17;
const BAN_TOPICS: i32 = 1 << 18;
const BAN_PHOTOS: i32 = 1 << 19;
const BAN_VIDEOS: i32 = 1 << 20;
const BAN_INSTANT_VIDEOS: i32 = 1 << 21;
const BAN_MUSIC: i32 = 1 << 22;
const BAN_VOICE: i32 = 1 << 23;
const BAN_FILES: i32 = 1 << 24;
const BAN_TEXT: i32 = 1 << 25;
const BAN_EDIT_RANK: i32 = 1 << 26;
const SEND_FORMAT_BANS: [i32; 10] = [
    BAN_TEXT,
    BAN_INSTANT_VIDEOS,
    BAN_VOICE,
    BAN_PHOTOS,
    BAN_VIDEOS,
    BAN_STICKERS,
    BAN_POLLS,
    BAN_FILES,
    BAN_INLINE,
    BAN_MUSIC,
];

const CHANNEL_ID: i64 = 8_589_934_657;
const MONOFORUM_ID: i64 = 8_589_934_684;
const COMMUNITY_ID: i64 = 8_589_934_685;
const NEW_COMMUNITY_ID: i64 = 8_589_934_686;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch(SUITE, &inputs)) {
        assert_eq!(&actual, expected, "{name}");
    }
}

fn overlay(mut base: Value, changes: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(changes.as_object().unwrap().clone());
    base
}

fn channel(changes: Value) -> Value {
    overlay(
        json!({
            "id": CHANNEL_ID, "title": "Channel", "usernames": [],
            "creationDate": 0, "version": 0, "participation": 0,
            "info": {"kind": "group", "flags": 0}, "flags": 0
        }),
        changes,
    )
}

fn permissions(channel: Value, names: &[&str], masks: &[i32], ignore_default: bool) -> Value {
    json!({
        "op": "permissions", "channel": channel, "permissions": names,
        "banMasks": masks, "ignoreDefault": ignore_default
    })
}

#[test]
fn channel_flag_names_keep_their_independent_storage_bits() {
    check(&[
        (
            "channel flags",
            json!({"op": "flagValues", "names": [
                "channel.isVerified", "channel.isCreator", "channel.isScam", "channel.hasGeo",
                "channel.hasVoiceChat", "channel.hasActiveVoiceChat", "channel.isFake",
                "channel.isGigagroup", "channel.copyProtectionEnabled", "channel.joinToSend",
                "channel.requestToJoin", "channel.isForum", "channel.autoTranslateEnabled",
                "channel.isMonoforum", "channel.displayForumAsTabs", "channel.isInNews",
                "channel.displayForumAsSidebar"
            ]}),
            json!([
                1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1_024, 2_048, 4_096, 8_192, 16_384, 32_768,
                65_536
            ]),
        ),
        (
            "broadcast flags",
            json!({"op": "flagValues", "names": [
                "broadcast.messagesShouldHaveSignatures", "broadcast.hasDiscussionGroup",
                "broadcast.messagesShouldHaveProfiles", "broadcast.hasMonoforum"
            ]}),
            json!([1, 2, 4, 8]),
        ),
        (
            "group slow mode flag",
            json!({"op": "flagValues", "names": ["group.slowModeEnabled"]}),
            json!([1]),
        ),
    ]);
}

#[test]
fn broadcast_posting_editing_pinning_and_story_rights_are_independent() {
    let names = [
        "sendText",
        "sendPhoto",
        "sendVideo",
        "sendSomething",
        "pinMessages",
        "editAllMessages",
        "postStories",
        "editStories",
        "deleteStories",
        "inviteMembers",
        "changeInfo",
    ];
    let query = |flags, admin| {
        permissions(
            channel(json!({
                "info": {"kind": "broadcast", "flags": 15}, "flags": flags, "adminRights": admin,
                "bannedRights": {"flags": BAN_TEXT | BAN_VIDEOS, "untilDate": 900}
            })),
            &names,
            &[],
            false,
        )
    };
    check(&[
        (
            "broadcast member",
            query(0, None),
            json!({"allowed": [false, false, false, false, false, false, false, false, false, false, false], "bans": [], "slowMode": false}),
        ),
        (
            "editor without posting rights",
            query(0, Some(EDIT_MESSAGES | EDIT_STORIES)),
            json!({"allowed": [false, false, false, false, true, true, false, true, false, false, false], "bans": [], "slowMode": false}),
        ),
        (
            "author with personal sending bans",
            query(0, Some(POST_MESSAGES | POST_STORIES)),
            json!({"allowed": [true, true, true, true, false, false, true, false, false, false, false], "bans": [], "slowMode": false}),
        ),
        (
            "pin and delete story rights do not grant editing",
            query(
                0,
                Some(PIN_MESSAGES | DELETE_STORIES | INVITE_USERS | CHANGE_INFO),
            ),
            json!({"allowed": [false, false, false, false, true, false, false, false, true, true, true], "bans": [], "slowMode": false}),
        ),
        (
            "creator without an admin rights record",
            query(CREATOR, None),
            json!({"allowed": [true, true, true, true, true, true, true, true, true, true, true], "bans": [], "slowMode": false}),
        ),
    ]);
}

#[test]
fn each_management_permission_requires_its_own_admin_right() {
    let names = [
        "deleteAllMessages",
        "banMembers",
        "addAdmins",
        "manageCalls",
        "manageDirect",
        "manageWelcomeMessages",
    ];
    let cases: Vec<_> = [
        (
            "delete messages",
            DELETE_MESSAGES,
            [true, false, false, false, false, false],
        ),
        (
            "ban members",
            BAN_USERS,
            [false, true, false, false, false, false],
        ),
        (
            "add admins",
            ADD_ADMINS,
            [false, false, true, false, false, false],
        ),
        (
            "manage calls",
            MANAGE_CALLS,
            [false, false, false, true, false, false],
        ),
        (
            "manage direct messages",
            MANAGE_DIRECT,
            [false, false, false, false, true, false],
        ),
        (
            "manage welcome messages",
            MANAGE_WELCOME_MESSAGES,
            [false, false, false, false, false, true],
        ),
        (
            "empty rights",
            0,
            [false, false, false, false, false, false],
        ),
    ]
    .into_iter()
    .map(|(name, rights, allowed)| {
        (
            name,
            permissions(
                channel(json!({"info": {"kind": "broadcast", "flags": 0}, "adminRights": rights})),
                &names,
                &[],
                false,
            ),
            json!({"allowed": allowed, "bans": [], "slowMode": false}),
        )
    })
    .collect();
    check(&cases);
}

#[test]
fn group_slow_mode_and_moderation_permissions_follow_role_and_rights() {
    let names = [
        "pinMessages",
        "manageTopics",
        "createTopics",
        "inviteMembers",
        "changeInfo",
        "addAdmins",
        "canBeAnonymous",
        "editRank",
        "manageRanks",
    ];
    let default_mask = BAN_PIN | BAN_TOPICS | BAN_ADD_MEMBERS | BAN_CHANGE_INFO | BAN_EDIT_RANK;
    let query = |flags, admin, default_bans, ignore_default| {
        permissions(
            channel(json!({
                "info": {"kind": "group", "flags": 1}, "flags": flags, "adminRights": admin,
                "defaultBannedRights": default_bans
            })),
            &names,
            &[BAN_PIN],
            ignore_default,
        )
    };
    let defaults = json!({"flags": default_mask, "untilDate": 17});
    let creator_permissions = [true, true, true, true, true, true, false, true, true];
    check(&[
        (
            "member with unrestricted group defaults",
            query(0, None, Value::Null, false),
            json!({"allowed": [true, false, true, true, true, false, false, true, false], "bans": [null], "slowMode": true}),
        ),
        (
            "member with group defaults",
            query(0, None, defaults.clone(), false),
            json!({"allowed": [false, false, false, false, false, false, false, false, false], "bans": [{"untilDate": 2_147_483_647, "personal": false}], "slowMode": true}),
        ),
        (
            "ignoring defaults leaves group moderation checks in effect",
            query(0, None, defaults.clone(), true),
            json!({"allowed": [false, false, false, false, false, false, false, false, false], "bans": [null], "slowMode": true}),
        ),
        (
            "administrator with pin rights",
            query(0, Some(PIN_MESSAGES), defaults.clone(), false),
            json!({"allowed": [true, false, false, false, false, false, false, false, false], "bans": [null], "slowMode": false}),
        ),
        (
            "administrator with topic rights",
            query(0, Some(MANAGE_TOPICS), defaults.clone(), false),
            json!({"allowed": [false, true, true, false, false, false, false, false, false], "bans": [null], "slowMode": false}),
        ),
        (
            "administrator with rank, invite, and change rights",
            query(
                0,
                Some(MANAGE_RANKS | INVITE_USERS | CHANGE_INFO),
                defaults.clone(),
                false,
            ),
            json!({"allowed": [false, false, false, true, true, false, false, true, true], "bans": [null], "slowMode": false}),
        ),
        (
            "creator with group defaults",
            query(CREATOR, None, defaults.clone(), false),
            json!({"allowed": creator_permissions, "bans": [null], "slowMode": false}),
        ),
        (
            "anonymous creator",
            query(CREATOR, Some(BE_ANONYMOUS), defaults, false),
            json!({"allowed": [true, true, true, true, true, true, true, true, true], "bans": [null], "slowMode": false}),
        ),
    ]);
}

#[test]
fn personal_and_default_bans_report_their_scope_and_expiry() {
    let names = ["sendText", "sendPhoto", "sendVideo", "sendSomething"];
    let masks = [
        BAN_TEXT,
        BAN_PHOTOS,
        BAN_VIDEOS,
        BAN_TEXT | BAN_PHOTOS,
        BAN_TEXT | BAN_VIDEOS,
    ];
    let restricted = channel(json!({
        "bannedRights": {"flags": BAN_TEXT | BAN_VIDEOS, "untilDate": 900},
        "defaultBannedRights": {"flags": BAN_TEXT | BAN_PHOTOS, "untilDate": 17}
    }));
    check(&[
        (
            "default ban takes precedence over overlapping personal ban",
            permissions(restricted.clone(), &names, &masks, false),
            json!({
                "allowed": [false, false, false, true], "slowMode": false,
                "bans": [
                    {"untilDate": 2_147_483_647, "personal": false},
                    {"untilDate": 2_147_483_647, "personal": false},
                    {"untilDate": 900, "personal": true},
                    {"untilDate": 2_147_483_647, "personal": false},
                    {"untilDate": 900, "personal": true}
                ]
            }),
        ),
        (
            "ignoring defaults reveals the personal ban and its deadline",
            permissions(restricted.clone(), &names, &masks, true),
            json!({
                "allowed": [false, true, false, true], "slowMode": false,
                "bans": [
                    {"untilDate": 900, "personal": true}, null,
                    {"untilDate": 900, "personal": true}, null,
                    {"untilDate": 900, "personal": true}
                ]
            }),
        ),
        (
            "empty admin record bypasses personal and default sending bans",
            permissions(
                overlay(restricted, json!({"adminRights": 0})),
                &names,
                &masks,
                false,
            ),
            json!({"allowed": [true, true, true, true], "bans": [null, null, null, null, null], "slowMode": false}),
        ),
        (
            "a composite ban query is scoped to one rights record",
            permissions(
                channel(json!({
                    "defaultBannedRights": {"flags": BAN_PHOTOS, "untilDate": 0},
                    "bannedRights": {"flags": BAN_VIDEOS, "untilDate": 0}
                })),
                &names,
                &[BAN_PHOTOS | BAN_VIDEOS, BAN_VIDEOS],
                false,
            ),
            json!({"allowed": [true, false, false, true], "bans": [null, {"untilDate": 0, "personal": true}], "slowMode": false}),
        ),
    ]);
}

#[test]
fn send_something_checks_every_format_and_each_ban_scope() {
    let all_formats = SEND_FORMAT_BANS.iter().fold(0, |mask, flag| mask | *flag);
    let defaults = json!({"flags": all_formats, "untilDate": 0});
    let default_bans = channel(json!({"defaultBannedRights": defaults}));
    let personal_bans = channel(json!({"bannedRights": defaults}));
    let names = ["sendSomething"];
    let allowed = json!({"allowed": [true], "bans": [], "slowMode": false});
    let denied = json!({"allowed": [false], "bans": [], "slowMode": false});
    let mut cases = vec![
        (
            "all formats banned by default",
            permissions(default_bans.clone(), &names, &[], false),
            denied.clone(),
        ),
        (
            "default sending bans ignored",
            permissions(default_bans, &names, &[], true),
            allowed.clone(),
        ),
        (
            "all formats personally banned",
            permissions(personal_bans, &names, &[], true),
            denied,
        ),
        (
            "complementary ban scopes leave each record partially restricted",
            permissions(
                channel(json!({
                    "bannedRights": {"flags": BAN_MUSIC, "untilDate": 99},
                    "defaultBannedRights": {"flags": all_formats ^ BAN_MUSIC, "untilDate": 0}
                })),
                &names,
                &[],
                false,
            ),
            allowed.clone(),
        ),
    ];
    for (format, flag) in [
        "text",
        "instant video",
        "voice",
        "photo",
        "video",
        "sticker",
        "poll",
        "file",
        "inline",
        "music",
    ]
    .into_iter()
    .zip(SEND_FORMAT_BANS)
    {
        let partial =
            channel(json!({"defaultBannedRights": {"flags": all_formats ^ flag, "untilDate": 0}}));
        cases.push((
            format,
            permissions(partial, &names, &[], false),
            allowed.clone(),
        ));
    }
    check(&cases);
}

fn populated_channel(changes: Value) -> Value {
    channel(overlay(
        json!({
            "accessHash": {"kind": "genericPublic", "value": -42}, "username": "legacy",
            "creationDate": 100, "version": 4, "info": {"kind": "group", "flags": 1},
            "flags": FORUM, "adminRights": MANAGE_TOPICS,
            "bannedRights": {"flags": BAN_VIDEOS, "untilDate": 300},
            "defaultBannedRights": {"flags": BAN_PHOTOS, "untilDate": 200},
            "storiesHidden": false, "nameColor": 4, "backgroundEmojiId": 50,
            "profileColor": 37, "profileBackgroundEmojiId": 4_294_967_347_i64,
            "emojiStatus": {"content": {"discriminator": 0, "fileId": 53}, "expirationDate": 133},
            "approximateBoostLevel": 3, "subscriptionUntilDate": 4_000, "verificationIconFileId": 52,
            "sendPaidMessageStars": {"value": 4, "nanos": 125_000_000},
            "linkedMonoforumId": MONOFORUM_ID, "linkedCommunityId": COMMUNITY_ID
        }),
        changes,
    ))
}

fn empty_snapshot(changes: Value) -> Value {
    overlay(
        json!({
            "id": 8_589_934_657_i64, "accessHash": null, "title": "Channel", "username": null,
            "usernames": [], "indexName": {"kind": "title", "title": "Channel", "addresses": []},
            "creationDate": 0, "version": 0, "participation": 0,
            "info": {"kind": "group", "flags": 0}, "flags": 0,
            "adminRights": null, "bannedRights": null, "defaultBannedRights": null,
            "storiesHidden": null, "nameColor": null, "backgroundEmojiId": null, "profileColor": null,
            "profileBackgroundEmojiId": null, "emojiStatus": null, "approximateBoostLevel": null,
            "subscriptionUntilDate": null, "verificationIconFileId": null, "sendPaidMessageStars": null,
            "linkedMonoforumId": null, "linkedCommunityId": null, "associatedPeerId": null,
            "additionalAssociatedPeerId": null, "containerPeerId": null, "notificationSettingsPeerId": null
        }),
        changes,
    )
}

fn populated_snapshot(changes: Value) -> Value {
    empty_snapshot(overlay(
        json!({
            "accessHash": {"kind": "genericPublic", "value": -42}, "username": "legacy",
            "indexName": {"kind": "title", "title": "Channel", "addresses": ["legacy"]},
            "creationDate": 100, "version": 4, "info": {"kind": "group", "flags": 1}, "flags": 2_048,
            "adminRights": 8_192, "bannedRights": {"flags": 1_048_576, "untilDate": 300},
            "defaultBannedRights": {"flags": 524_288, "untilDate": 200},
            "storiesHidden": false, "nameColor": 4, "backgroundEmojiId": 50,
            "profileColor": 37, "profileBackgroundEmojiId": 4_294_967_347_i64,
            "emojiStatus": {"content": {"discriminator": 0, "fileId": 53}, "expirationDate": 133},
            "approximateBoostLevel": 3, "subscriptionUntilDate": 4_000, "verificationIconFileId": 52,
            "sendPaidMessageStars": {"value": 4, "nanos": 125_000_000},
            "linkedMonoforumId": 8_589_934_684_i64, "linkedCommunityId": 8_589_934_685_i64,
            "additionalAssociatedPeerId": 8_589_934_684_i64, "containerPeerId": 8_589_934_685_i64
        }),
        changes,
    ))
}

#[test]
fn channel_copies_preserve_unrelated_fields_and_index_aliases_in_order() {
    let original = populated_channel(json!({}));
    let snapshot = populated_snapshot(json!({}));
    let aliases = json!([{"name": "second", "flags": 2}, {"name": "first", "flags": 0}]);
    let copy = |channel, updates| json!({"op": "copy", "channel": channel, "updates": updates});
    check(&[
        (
            "change flags, community, and paid stars while clearing optionals",
            copy(
                original.clone(),
                json!([
                    {"field": "flags", "value": MONOFORUM | IN_NEWS},
                    {"field": "linkedCommunityId", "value": NEW_COMMUNITY_ID},
                    {"field": "sendPaidMessageStars", "value": {"value": 9, "nanos": 250_000_000}},
                    {"field": "storiesHidden", "value": null},
                    {"field": "verificationIconFileId", "value": null}
                ]),
            ),
            json!({"original": snapshot, "sameInstance": false, "updated": populated_snapshot(json!({
                "flags": 40_960, "associatedPeerId": 8_589_934_684_i64,
                "linkedCommunityId": 8_589_934_686_i64, "containerPeerId": 8_589_934_686_i64,
                "sendPaidMessageStars": {"value": 9, "nanos": 250_000_000},
                "storiesHidden": null, "verificationIconFileId": null
            }))}),
        ),
        (
            "aliases take precedence over the legacy name in input order",
            copy(
                original.clone(),
                json!([
                    {"field": "username", "value": "fallback"}, {"field": "usernames", "value": aliases}
                ]),
            ),
            json!({"original": snapshot, "sameInstance": false, "updated": populated_snapshot(json!({
                "username": "fallback", "usernames": [{"name": "second", "flags": 2}, {"name": "first", "flags": 0}],
                "indexName": {"kind": "title", "title": "Channel", "addresses": ["second", "first"]}
            }))}),
        ),
        (
            "clearing aliases restores the legacy address",
            copy(
                populated_channel(json!({"usernames": aliases})),
                json!([
                    {"field": "username", "value": "fallback"}, {"field": "usernames", "value": []}
                ]),
            ),
            json!({"original": populated_snapshot(json!({
                "usernames": [{"name": "second", "flags": 2}, {"name": "first", "flags": 0}],
                "indexName": {"kind": "title", "title": "Channel", "addresses": ["second", "first"]}
            })), "sameInstance": false, "updated": populated_snapshot(json!({
                "username": "fallback", "indexName": {"kind": "title", "title": "Channel", "addresses": ["fallback"]}
            }))}),
        ),
        (
            "empty legacy address and cleared links yield empty lookups",
            copy(
                original,
                json!([
                    {"field": "username", "value": ""},
                    {"field": "linkedCommunityId", "value": null},
                    {"field": "info", "value": {"kind": "broadcast", "flags": 10}},
                    {"field": "backgroundEmojiId", "value": null},
                    {"field": "subscriptionUntilDate", "value": null}
                ]),
            ),
            json!({"original": snapshot, "sameInstance": false, "updated": populated_snapshot(json!({
                "username": "", "indexName": {"kind": "title", "title": "Channel", "addresses": []},
                "linkedCommunityId": null, "containerPeerId": null,
                "info": {"kind": "broadcast", "flags": 10}, "backgroundEmojiId": null, "subscriptionUntilDate": null
            }))}),
        ),
    ]);
}

#[test]
fn postbox_decodes_missing_and_legacy_discriminators() {
    check(&[
        (
            "legacy hash and broadcast defaults; unknown participation is left",
            json!({"op": "legacyPostbox", "fields": {
                "int32": {"ps": 99, "i.f": 5}, "int64": {"i": CHANNEL_ID, "ah": -800}
            }}),
            empty_snapshot(json!({
                "title": "", "indexName": {"kind": "title", "title": "", "addresses": []},
                "accessHash": {"kind": "personal", "value": -800}, "participation": 1,
                "info": {"kind": "broadcast", "flags": 5}
            })),
        ),
        (
            "missing participation defaults to member and missing hash stays null",
            json!({"op": "legacyPostbox", "fields": {"int32": {"aht": 1}, "int64": {"i": CHANNEL_ID}}}),
            empty_snapshot(json!({
                "title": "", "indexName": {"kind": "title", "title": "", "addresses": []},
                "info": {"kind": "broadcast", "flags": 0}
            })),
        ),
    ]);
}

#[test]
fn postbox_preserves_flag_bits_and_optional_field_values() {
    let fields = json!({
        "i": "int64", "ah": "int64", "aht": "int32", "i.t": "int32", "i.f": "int32", "fl": "int32",
        "lmid": "int64", "lcid": "int64", "sth": "bool", "un": "string", "vfid": "int64", "sud": "int32"
    });
    let postbox = |channel| json!({"op": "postbox", "channel": channel, "fields": fields});
    check(&[
        (
            "known and unknown bits persisted with populated group options",
            postbox(populated_channel(json!({
                "flags": (1 << 30) | MONOFORUM | IN_NEWS, "usernames": [{"name": "public", "flags": 2}]
            }))),
            json!({
                "wire": {"i": 8_589_934_657_i64, "ah": -42, "aht": 1, "i.t": 1, "i.f": 1, "fl": 1_073_782_784,
                    "lmid": 8_589_934_684_i64, "lcid": 8_589_934_685_i64, "sth": false, "un": "legacy", "vfid": 52, "sud": 4_000},
                "decoded": populated_snapshot(json!({
                    "flags": 1_073_782_784, "associatedPeerId": 8_589_934_684_i64,
                    "usernames": [{"name": "public", "flags": 2}],
                    "indexName": {"kind": "title", "title": "Channel", "addresses": ["public"]}
                }))
            }),
        ),
        (
            "absent fields retain null with a signed unknown flag",
            postbox(channel(
                json!({"flags": i32::MIN, "info": {"kind": "broadcast", "flags": 10}}),
            )),
            json!({
                "wire": {"i": 8_589_934_657_i64, "ah": null, "aht": null, "i.t": 0, "i.f": 10, "fl": -2_147_483_648_i64,
                    "lmid": null, "lcid": null, "sth": null, "un": null, "vfid": null, "sud": null},
                "decoded": empty_snapshot(json!({"flags": -2_147_483_648_i64, "info": {"kind": "broadcast", "flags": 10}}))
            }),
        ),
        (
            "present zero, false, empty string, and admin record retain their values",
            postbox(channel(json!({
                "accessHash": {"kind": "personal", "value": 0}, "username": "", "storiesHidden": false,
                "adminRights": 0, "verificationIconFileId": 0, "subscriptionUntilDate": 0
            }))),
            json!({
                "wire": {"i": 8_589_934_657_i64, "ah": 0, "aht": 0, "i.t": 1, "i.f": 0, "fl": 0,
                    "lmid": null, "lcid": null, "sth": false, "un": "", "vfid": 0, "sud": 0},
                "decoded": empty_snapshot(json!({
                    "accessHash": {"kind": "personal", "value": 0}, "username": "", "storiesHidden": false,
                    "adminRights": 0, "verificationIconFileId": 0, "subscriptionUntilDate": 0
                }))
            }),
        ),
    ]);
}

#[test]
fn flat_buffers_preserve_broadcast_and_group_flags_and_optionals() {
    let flat_buffers = |channel| json!({"op": "flatBuffers", "channel": channel});
    check(&[
        (
            "broadcast with signed unknown bit, populated options, and omitted scalars",
            flat_buffers(populated_channel(json!({
                "flags": i32::MIN | MONOFORUM | IN_NEWS, "info": {"kind": "broadcast", "flags": (1 << 30) | 10},
                "adminRights": POST_MESSAGES, "backgroundEmojiId": null, "subscriptionUntilDate": null
            }))),
            populated_snapshot(json!({
                "flags": -2_147_442_688_i64, "info": {"kind": "broadcast", "flags": 1_073_741_834},
                "associatedPeerId": 8_589_934_684_i64, "adminRights": 2,
                "backgroundEmojiId": null, "subscriptionUntilDate": null
            })),
        ),
        (
            "group with absent optional fields",
            flat_buffers(channel(json!({"info": {"kind": "group", "flags": 257}}))),
            empty_snapshot(json!({"info": {"kind": "group", "flags": 257}})),
        ),
        (
            "group with true and zero optional fields",
            flat_buffers(channel(json!({
                "accessHash": {"kind": "personal", "value": 0}, "username": "", "adminRights": 0,
                "storiesHidden": true, "backgroundEmojiId": 0, "profileBackgroundEmojiId": 0,
                "approximateBoostLevel": 0, "subscriptionUntilDate": 0, "verificationIconFileId": 0,
                "sendPaidMessageStars": {"value": 0, "nanos": 0}
            }))),
            empty_snapshot(json!({
                "accessHash": {"kind": "personal", "value": 0}, "username": "", "adminRights": 0,
                "storiesHidden": true, "backgroundEmojiId": 0, "profileBackgroundEmojiId": 0,
                "approximateBoostLevel": 0, "subscriptionUntilDate": 0, "verificationIconFileId": 0,
                "sendPaidMessageStars": {"value": 0, "nanos": 0}
            })),
        ),
    ]);
}
