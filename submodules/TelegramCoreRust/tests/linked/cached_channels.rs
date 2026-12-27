use crate::common::batch;
use serde_json::{json, Value};

const CHANNEL: i64 = 8_589_934_634;
const DISCUSSION: i64 = 8_589_934_653;
const SEND_AS: i64 = 8_589_934_666;
const MIGRATED_GROUP: i64 = 4_294_967_323;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch("linked-cached_channels", &inputs))
    {
        assert_eq!(&actual, expected, "{name}");
    }
}

fn fields(expected: &Value) -> Vec<&str> {
    expected
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect()
}

fn actions(changes: &[(&str, Value)]) -> Vec<Value> {
    changes
        .iter()
        .map(|(field, value)| json!({"field": field, "value": value}))
        .collect()
}

fn message(peer: i64, namespace: i32, id: i32) -> Value {
    json!({"peer": peer, "namespace": namespace, "id": id})
}

fn pack(namespace: i32, id: i64) -> Value {
    json!({
        "namespace": namespace, "id": id, "flags": 0, "accessHash": -30,
        "title": "Pack", "shortName": "pack", "hash": 12, "count": 3
    })
}

fn populated() -> Vec<Value> {
    actions(&[
        ("isNotAccessible", json!(true)),
        ("flags", json!(49_168)),
        ("about", json!("Channel details")),
        (
            "summary",
            json!({"member": 120, "admin": 5, "banned": 0, "kicked": 3}),
        ),
        ("exportedInvitation", json!({"t": 1})),
        ("botInfos", json!([{"peer": 70, "description": "Helper"}])),
        ("peerStatusFlags", json!(2)),
        ("pinnedMessage", message(CHANNEL, 0, 400)),
        ("stickerPack", pack(0, 15)),
        ("minAvailableMessage", message(CHANNEL, 0, 25)),
        ("migration", message(MIGRATED_GROUP, 0, 399)),
        ("discussion", json!({"value": DISCUSSION})),
        (
            "location",
            json!({"latitude": 51.5, "longitude": -0.125, "address": "North gate"}),
        ),
        ("slowModeTimeout", json!(30)),
        ("slowModeValidUntil", json!(800)),
        ("hasScheduledMessages", json!(true)),
        ("statsDatacenterId", json!(4)),
        ("invitedBy", json!(66)),
        ("invitedOn", json!(26)),
        ("photo", json!({"namespace": 0, "id": 31})),
        (
            "activeCall",
            json!({
                "id": "9007199254740993", "accessHash": "-42", "title": "Call",
                "scheduleTimestamp": 900, "subscribed": true, "isStream": false
            }),
        ),
        ("callJoinPeerId", json!(75)),
        ("autoremoveTimeout", json!({"value": 3_600})),
        ("pendingSuggestions", json!(["SET_PHOTO", "BOOST"])),
        ("chatTheme", json!({"type": 0, "emoticon": "🎨"})),
        ("inviteRequestsPending", json!(2)),
        ("sendAsPeerId", json!(SEND_AS)),
        (
            "reactionSettings",
            json!({
                "allowedReactions": {"_d": 1, "r": [{"v": "🔥"}]}, "maxReactionCount": 2, "starsAllowed": false
            }),
        ),
        ("membersHidden", json!(false)),
        ("viewForumAsMessages", json!(true)),
        ("wallpaperColor", json!(0x12_34_56)),
        ("boostsToUnrestrict", json!(5)),
        ("appliedBoosts", json!(3)),
        ("emojiPack", pack(8, 16)),
        (
            "verification",
            json!({
                "botId": {"iv": 79}, "iconFileId": 28, "description": "Verified", "descriptionEntities": []
            }),
        ),
        ("starGiftsCount", json!(8)),
        (
            "sendPaidMessageStars",
            json!({"value": 27, "nanos": 125_000_000}),
        ),
        ("mainProfileTab", json!(6)),
        ("guardBotId", json!(71)),
        (
            "shareTheme",
            json!({"emojis": [{"v": "🔥"}], "backdropId": 6}),
        ),
    ])
}

#[test]
fn cached_channel_defaults_survive_initialization_and_empty_postbox() {
    let empty = json!({
        "isNotAccessible": false, "flags": 0,
        "summary": {"member": null, "admin": null, "banned": null, "kicked": null},
        "discussion": null, "autoremoveTimeout": null, "reactionSettings": null,
        "membersHidden": null, "viewForumAsMessages": null, "statsDatacenterId": 0,
        "hasScheduledMessages": false, "peerIds": [], "messageIds": [], "associatedHistoryMessage": null
    });
    check(&[
        (
            "default initializer",
            json!({"op": "snapshot", "fields": fields(&empty)}),
            empty.clone(),
        ),
        (
            "empty legacy decoder",
            json!({"op": "snapshot", "fields": fields(&empty), "legacy": {}}),
            empty.clone(),
        ),
        (
            "empty cache writes explicit nil for unknown fields",
            json!({"op": "postbox", "fields": fields(&empty), "wire": {
                "p.m": "nil", "p.a": "nil", "p.b": "nil", "p.k": "nil", "dgi": "nil",
                "pm.p": "nil", "pm.n": "nil", "pm.i": "nil", "reactionSettings": "nil",
                "membersHidden": "nil", "viewForumAsMessages": "nil", "shareTheme": "nil"
            }}),
            json!({
                "equal": true, "restored": empty, "wire": {
                    "p.m": true, "p.a": true, "p.b": true, "p.k": true, "dgi": true,
                    "pm.p": true, "pm.n": true, "pm.i": true, "reactionSettings": true,
                    "membersHidden": true, "viewForumAsMessages": true, "shareTheme": true
                }
            }),
        ),
    ]);
}

#[test]
fn cached_channel_legacy_keys_decode_with_precedence_and_complete_message_ids() {
    let cases = [
        (
            "legacy status and reaction list beat fallback records",
            json!({
                "int32": {"pcs": 2, "pm.i": 400, "ma.n": 0, "ma.i": 30},
                "int64": {"pm.p": CHANNEL, "ma.p": CHANNEL, "dgi": 0},
                "strings": {"te": "🌙"}, "stringArrays": {"allowedReactions": ["👍", "🔥"]},
                "status": {"pss": 8}, "allowedReactionSets": {"allowedReactionSet": {"_d": 0}}
            }),
            json!({
                "peerStatusFlags": 2, "pinnedMessage": null, "messageIds": [],
                "minAvailableMessage": {"peer": 8_589_934_634_i64, "namespace": 0, "id": 30},
                "discussion": {"value": null}, "peerIds": [], "chatTheme": {"type": 0, "emoticon": "🌙"},
                "reactionSettings": {"allowedReactions": {"_d": 1, "r": [{"v": "👍"}, {"v": "🔥"}]}}
            }),
        ),
        (
            "modern status and reaction settings restore when present",
            json!({
                "int32": {"pm.n": 0, "pm.i": 0, "ma.n": 0},
                "int64": {"pm.p": CHANNEL, "ma.p": CHANNEL, "dgi": DISCUSSION},
                "status": {"pss": 8},
                "reactionSettings": {"reactionSettings": {
                    "allowedReactions": {"_d": 0}, "maxReactionCount": 0, "starsAllowed": false
                }},
                "stringArrays": {"allowedReactions": ["👍"]}, "allowedReactionSets": {"allowedReactionSet": {"_d": 2}}
            }),
            json!({
                "peerStatusFlags": 8,
                "pinnedMessage": {"peer": 8_589_934_634_i64, "namespace": 0, "id": 0},
                "messageIds": [{"peer": 8_589_934_634_i64, "namespace": 0, "id": 0}],
                "minAvailableMessage": null, "discussion": {"value": 8_589_934_653_i64},
                "peerIds": [8_589_934_653_i64],
                "reactionSettings": {"allowedReactions": {"_d": 0}, "maxReactionCount": 0, "starsAllowed": false}
            }),
        ),
        (
            "legacy reaction set fallback restores explicit empty",
            json!({"allowedReactionSets": {"allowedReactionSet": {"_d": 2}}}),
            json!({"reactionSettings": {"allowedReactions": {"_d": 2}}}),
        ),
        (
            "explicit legacy empty list takes precedence over the reaction set",
            json!({
                "stringArrays": {"allowedReactions": []},
                "allowedReactionSets": {"allowedReactionSet": {"_d": 0}}
            }),
            json!({"reactionSettings": {"allowedReactions": {"_d": 1, "r": []}}}),
        ),
        (
            "pin and history floor both require a peer ID",
            json!({"int32": {"pm.n": 0, "pm.i": 400, "ma.n": 0, "ma.i": 25}}),
            json!({"pinnedMessage": null, "minAvailableMessage": null, "messageIds": []}),
        ),
        (
            "pin requires message ID and history floor requires namespace",
            json!({"int32": {"pm.n": 0, "ma.i": 25}, "int64": {"pm.p": CHANNEL, "ma.p": CHANNEL}}),
            json!({"pinnedMessage": null, "minAvailableMessage": null, "messageIds": []}),
        ),
    ];
    let cases: Vec<_> = cases
        .into_iter()
        .map(|(name, legacy, expected)| {
            (
                name,
                json!({"op": "snapshot", "legacy": legacy, "fields": fields(&expected)}),
                expected,
            )
        })
        .collect();
    check(&cases);
}

#[test]
fn cached_channel_copies_rebuild_references_and_preserve_original() {
    let original = json!({
        "peerIds": [66, 70, 71, 8_589_934_653_i64],
        "messageIds": [{"peer": 8_589_934_634_i64, "namespace": 0, "id": 400}],
        "associatedHistoryMessage": {"peer": 4_294_967_323_i64, "namespace": 0, "id": 399},
        "discussion": {"value": 8_589_934_653_i64}, "invitedBy": 66,
        "sendAsPeerId": 8_589_934_666_i64, "callJoinPeerId": 75,
        "sendPaidMessageStars": {"value": 27, "nanos": 125_000_000}, "starGiftsCount": 8
    });
    let updated = json!({
        "peerIds": [70, 91], "messageIds": [],
        "associatedHistoryMessage": {"peer": 4_294_967_323_i64, "namespace": 0, "id": 399},
        "discussion": {"value": null}, "invitedBy": null,
        "sendAsPeerId": 8_589_934_666_i64, "callJoinPeerId": 75,
        "sendPaidMessageStars": {"value": 27, "nanos": 125_000_000}, "starGiftsCount": 8
    });
    let overlap = json!({
        "peerIds": [70, 8_589_934_653_i64],
        "messageIds": [{"peer": 8_589_934_634_i64, "namespace": 0, "id": 400}],
        "associatedHistoryMessage": {"peer": 4_294_967_323_i64, "namespace": 0, "id": 399},
        "discussion": {"value": 8_589_934_653_i64}, "invitedBy": 70,
        "sendAsPeerId": 8_589_934_666_i64, "callJoinPeerId": 75,
        "sendPaidMessageStars": {"value": 27, "nanos": 125_000_000}, "starGiftsCount": 8
    });
    check(&[
        (
            "clear the pin, discussion and inviter while replacing the guard bot",
            json!({"op": "copy", "setup": populated(), "fields": fields(&original), "updates": actions(&[
                ("pinnedMessage", Value::Null), ("discussion", json!({"value": null})),
                ("invitedBy", Value::Null), ("guardBotId", json!(91))
            ])}),
            json!({"original": original, "updated": updated, "sameInstance": false}),
        ),
        (
            "overlapping bot, guard and inviter references deduplicate",
            json!({"op": "copy", "setup": populated(), "fields": fields(&original), "updates": actions(&[
                ("invitedBy", json!(70)), ("guardBotId", json!(70))
            ])}),
            json!({"original": original, "updated": overlap, "sameInstance": false}),
        ),
    ]);
}

#[test]
fn participant_summary_copies_preserve_zero_and_unknown_counts() {
    let wire = json!({"p.m": "int32", "p.a": "nil", "p.b": "int32", "p.k": "int32"});
    check(&[
        (
            "independent count changes preserve nil versus zero",
            json!({
                "op": "summary", "summary": {"member": 100, "admin": 3, "banned": null, "kicked": 6},
                "updates": actions(&[("member", json!(101)), ("admin", Value::Null), ("banned", json!(0)), ("kicked", json!(7))]),
                "wire": wire
            }),
            json!({
                "original": {"member": 100, "admin": 3, "banned": null, "kicked": 6},
                "updated": {"member": 101, "admin": null, "banned": 0, "kicked": 7},
                "restored": {"member": 101, "admin": null, "banned": 0, "kicked": 7},
                "wire": {"p.m": 101, "p.a": true, "p.b": 0, "p.k": 7}
            }),
        ),
        (
            "known zero admins and unknown banned count persist independently",
            json!({
                "op": "summary", "summary": {"member": 0, "admin": null, "banned": 5, "kicked": 0},
                "updates": actions(&[("admin", json!(0)), ("banned", Value::Null)]),
                "wire": {"p.m": "int32", "p.a": "int32", "p.b": "nil", "p.k": "int32"}
            }),
            json!({
                "original": {"member": 0, "admin": null, "banned": 5, "kicked": 0},
                "updated": {"member": 0, "admin": 0, "banned": null, "kicked": 0},
                "restored": {"member": 0, "admin": 0, "banned": null, "kicked": 0},
                "wire": {"p.m": 0, "p.a": 0, "p.b": true, "p.k": 0}
            }),
        ),
    ]);
}

#[test]
fn refreshing_a_full_peer_call_retains_metadata_only_for_the_same_call() {
    let previous = json!({
        "id": "9007199254740993", "accessHash": "-10", "title": "Saturday",
        "scheduleTimestamp": 900, "subscribed": true, "isStream": true
    });
    let complete = json!({
        "id": "9007199254740993", "accessHash": "-12", "title": "Saturday",
        "scheduleTimestamp": 900, "subscribed": true, "isStream": true
    });
    let replaced = json!({
        "id": "9007199254740992", "accessHash": "-13", "title": null,
        "scheduleTimestamp": null, "subscribed": false, "isStream": null
    });
    let same_wire = json!({
        "id": "decimal", "accessHash": "decimal", "title": "string", "scheduleTimestamp": "int32",
        "subscribed": "bool", "isStream": "bool"
    });
    let reset_wire = json!({
        "id": "decimal", "accessHash": "decimal", "title": "nil", "scheduleTimestamp": "nil",
        "subscribed": "bool", "isStream": "nil"
    });
    check(&[
        (
            "same wide call ID and new access hash preserve schedule, reminder, and stream",
            json!({"op": "refreshCall", "previous": previous, "next": {"id": "9007199254740993", "accessHash": "-12"}, "wire": same_wire}),
            json!({
                "previous": previous, "refreshed": complete, "restored": complete,
                "wire": {"id": "9007199254740993", "accessHash": "-12", "title": "Saturday",
                    "scheduleTimestamp": 900, "subscribed": true, "isStream": true}
            }),
        ),
        (
            "adjacent call ID clears previous metadata even when the IDs share a double representation",
            json!({"op": "refreshCall", "previous": previous, "next": {"id": "9007199254740992", "accessHash": "-13"}, "wire": reset_wire}),
            json!({
                "previous": previous, "refreshed": replaced, "restored": replaced,
                "wire": {"id": "9007199254740992", "accessHash": "-13", "title": true,
                    "scheduleTimestamp": true, "subscribed": false, "isStream": true}
            }),
        ),
        (
            "call with no predecessor starts with unknown metadata",
            json!({"op": "refreshCall", "next": {"id": "9007199254740992", "accessHash": "-13"}, "wire": reset_wire}),
            json!({
                "previous": null, "refreshed": replaced, "restored": replaced,
                "wire": {"id": "9007199254740992", "accessHash": "-13", "title": true,
                    "scheduleTimestamp": true, "subscribed": false, "isStream": true}
            }),
        ),
    ]);
}

#[test]
fn populated_cached_channel_payload_has_stable_wire_keys_and_nested_values() {
    let restored = json!({
        "summary": {"member": 120, "admin": 5, "banned": 0, "kicked": 3},
        "location": {"latitude": 51.5, "longitude": -0.125, "address": "North gate"},
        "associatedHistoryMessage": {"peer": 4_294_967_323_i64, "namespace": 0, "id": 399},
        "messageIds": [{"peer": 8_589_934_634_i64, "namespace": 0, "id": 400}],
        "minAvailableMessage": {"peer": 8_589_934_634_i64, "namespace": 0, "id": 25},
        "discussion": {"value": 8_589_934_653_i64}, "botPeerIds": [70], "invitedBy": 66,
        "peerStatusFlags": 2, "sendAsPeerId": 8_589_934_666_i64, "callJoinPeerId": 75,
        "activeCall": {"id": "9007199254740993", "accessHash": "-42", "title": "Call",
            "scheduleTimestamp": 900, "subscribed": true, "isStream": false},
        "autoremoveTimeout": {"value": 3600}, "chatTheme": {"type": 0, "emoticon": "🎨"},
        "reactionSettings": {"allowedReactions": {"_d": 1, "r": [{"v": "🔥"}]}, "maxReactionCount": 2, "starsAllowed": false},
        "membersHidden": false, "viewForumAsMessages": true, "wallpaperColor": 0x12_34_56,
        "starGiftsCount": 8, "sendPaidMessageStars": {"value": 27, "nanos": 125_000_000},
        "mainProfileTab": 6, "shareTheme": {"emojis": [{"v": "🔥"}], "backdropId": 6}
    });
    check(&[(
        "modern populated cache",
        json!({"op": "postbox", "setup": populated(), "fields": fields(&restored), "wire": {
            "isNotAccessible": "int32", "f": "int32", "p.m": "int32", "p.a": "int32", "p.b": "int32", "p.k": "int32",
            "pm.p": "int64", "pm.n": "int32", "pm.i": "int32", "ma.p": "int64", "ma.n": "int32", "ma.i": "int32",
            "dgi": "int64", "smt": "int32", "smv": "int32", "sdi": "int32", "invBy": "int64", "invOn": "int32",
            "irp": "int32", "bu": "int32", "ab": "int32", "starGiftsCount": "int32", "a": "string", "hsm": "bool", "sug": "strings",
            "sendAsPeerId": "int64", "callJoinPeerId": "int64", "guardBotId": "int64", "pcs": "present", "te": "present"
        }}),
        json!({"equal": true, "restored": restored, "wire": {
            "isNotAccessible": 1, "f": 49_168, "p.m": 120, "p.a": 5, "p.b": 0, "p.k": 3,
            "pm.p": 8_589_934_634_i64, "pm.n": 0, "pm.i": 400, "ma.p": 8_589_934_634_i64, "ma.n": 0, "ma.i": 25,
            "dgi": 8_589_934_653_i64, "smt": 30, "smv": 800, "sdi": 4, "invBy": 66, "invOn": 26,
            "irp": 2, "bu": 5, "ab": 3, "starGiftsCount": 8, "a": "Channel details", "hsm": true, "sug": ["SET_PHOTO", "BOOST"],
            "sendAsPeerId": 8_589_934_666_i64, "callJoinPeerId": 75, "guardBotId": 71, "pcs": false, "te": false
        }}),
    )]);
}

#[test]
fn postbox_preserves_known_empty_optional_values_and_signed_flag_bits() {
    let empty = json!({
        "discussion": {"value": null}, "autoremoveTimeout": {"value": null},
        "reactionSettings": {"allowedReactions": {"_d": 2}}, "membersHidden": false,
        "viewForumAsMessages": false, "flags": -2_147_483_632_i64, "peerIds": []
    });
    let known = json!({
        "discussion": {"value": 8_589_934_653_i64}, "autoremoveTimeout": {"value": 0},
        "reactionSettings": {"allowedReactions": {"_d": 1, "r": [{"cfid": 42}, {"star": 0}, {"v": "👍"}]}, "maxReactionCount": 0, "starsAllowed": true},
        "membersHidden": true, "viewForumAsMessages": false, "peerIds": [8_589_934_653_i64]
    });
    check(&[
        (
            "known empty discussion and timeout remain distinct from unknown",
            json!({"op": "postbox", "fields": fields(&empty), "setup": actions(&[
                ("discussion", json!({"value": null})), ("autoremoveTimeout", json!({"value": null})),
                ("reactionSettings", json!({"allowedReactions": {"_d": 2}})),
                ("membersHidden", json!(false)), ("viewForumAsMessages", json!(false)),
                ("flags", json!(i32::MIN | 16))
            ]), "wire": {"dgi": "int64", "f": "int32", "reactionSettings": "nil", "membersHidden": "nil", "viewForumAsMessages": "nil"}}),
            json!({"equal": true, "restored": empty, "wire": {
                "dgi": 0, "f": -2_147_483_632_i64, "reactionSettings": false, "membersHidden": false, "viewForumAsMessages": false
            }}),
        ),
        (
            "known zero timeout and ordered mixed reaction variants",
            json!({"op": "postbox", "fields": fields(&known), "setup": actions(&[
                ("discussion", json!({"value": DISCUSSION})), ("autoremoveTimeout", json!({"value": 0})),
                ("reactionSettings", json!({
                    "allowedReactions": {"_d": 1, "r": [{"cfid": 42}, {"star": 0}, {"v": "👍"}]},
                    "maxReactionCount": 0, "starsAllowed": true
                })),
                ("membersHidden", json!(true)), ("viewForumAsMessages", json!(false))
            ]), "wire": {"dgi": "int64"}}),
            json!({"equal": true, "restored": known, "wire": {"dgi": 8_589_934_653_i64}}),
        ),
    ]);
}

#[test]
fn cached_channel_equality_detects_independent_model_changes() {
    let changes = [
        ("isNotAccessible", json!(false)),
        ("flags", json!(0)),
        ("about", Value::Null),
        (
            "summary",
            json!({"member": 120, "admin": 6, "banned": 0, "kicked": 3}),
        ),
        ("exportedInvitation", Value::Null),
        ("botInfos", json!([])),
        ("peerStatusFlags", Value::Null),
        ("pinnedMessage", Value::Null),
        ("stickerPack", Value::Null),
        ("minAvailableMessage", Value::Null),
        ("migration", Value::Null),
        ("discussion", Value::Null),
        ("location", Value::Null),
        ("slowModeTimeout", Value::Null),
        ("slowModeValidUntil", Value::Null),
        ("hasScheduledMessages", json!(false)),
        ("autoremoveTimeout", json!({"value": null})),
        ("statsDatacenterId", json!(0)),
        ("invitedBy", Value::Null),
        ("invitedOn", Value::Null),
        ("photo", Value::Null),
        ("activeCall", Value::Null),
        ("callJoinPeerId", Value::Null),
        ("pendingSuggestions", json!([])),
        ("chatTheme", Value::Null),
        ("inviteRequestsPending", Value::Null),
        ("sendAsPeerId", Value::Null),
        ("reactionSettings", Value::Null),
        ("membersHidden", Value::Null),
        ("viewForumAsMessages", json!(false)),
        ("wallpaperColor", Value::Null),
        ("boostsToUnrestrict", Value::Null),
        ("appliedBoosts", Value::Null),
        ("emojiPack", Value::Null),
        ("verification", Value::Null),
        ("mainProfileTab", Value::Null),
        ("guardBotId", Value::Null),
        ("shareTheme", Value::Null),
    ];
    let setup = populated();
    let mut cases: Vec<_> = changes
        .into_iter()
        .map(|(field, value)| {
            (
                field,
                json!({"op": "equal", "setup": setup, "updates": actions(&[(field, value)])}),
                json!(false),
            )
        })
        .collect();
    cases.extend([
        (
            "same value in a new copy",
            json!({"op": "equal", "setup": setup, "updates": actions(&[("slowModeTimeout", json!(30))])}),
            json!(true),
        ),
        (
            "different cached peer data type",
            json!({"op": "equalToGroup", "setup": setup}),
            json!(false),
        ),
    ]);
    check(&cases);
}
