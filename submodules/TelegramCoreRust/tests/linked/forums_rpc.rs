use crate::common::batch;
use serde_json::{json, Value};

const EDIT: &str = "messages.editForumTopic";
const PIN: &str = "messages.reorderPinnedForumTopics";
const SAVED_PIN: &str = "messages.reorderPinnedSavedDialogs";
const MODE: &str = "channels.toggleForum";
const TOPICS: &str = "messages.getForumTopics";
const SAVED: &str = "messages.getSavedDialogs";
const NOTIFY: &str = "account.getNotifyExceptions";
const BY_ID: &str = "messages.getForumTopicsByID";
const CHANNEL_NAMESPACE: i64 = 2 << 32;
const FORUM: i64 = CHANNEL_NAMESPACE + 42;
const REGULAR: i64 = CHANNEL_NAMESPACE + 43;
const MONO: i64 = CHANNEL_NAMESPACE + 44;
const SELF: i64 = 1_000;
const MISSING: i64 = 404;
const FORUM_FLAG: i32 = 1 << 11;
const MONOFORUM_FLAG: i32 = 1 << 13;
const WIDE_ID: i64 = 9_007_199_254_740_993;
const WIDE_ID_TEXT: &str = "9007199254740993";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;
const ICON_COLOR: u32 = 0x6fb9f0;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch("linked-forums_rpc", &inputs)) {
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

fn text(value: &str) -> Vec<u8> {
    let bytes = value.as_bytes();
    assert!(bytes.len() < 254);
    let mut out = vec![bytes.len() as u8];
    out.extend(bytes);
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut out = words(&[VECTOR, records.len() as u32]);
    out.extend(records.iter().flatten().copied());
    out
}

fn input_channel(constructor: u32, id: i64, hash: i64) -> Vec<u8> {
    wire([words(&[constructor]), long(id), long(hash)])
}

fn forum_input_peer() -> Vec<u8> {
    input_channel(0x27bcbbfc, 42, 2042)
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}

fn forum_topic(id: u32, date: u32, title: &str, flags: u32, icon: Option<i64>) -> Vec<u8> {
    let flags = flags | u32::from(icon.is_some());
    wire([
        words(&[0xfcdad815, flags, id, date, 0xa2a5371e]),
        long(42),
        text(title),
        words(&[ICON_COLOR]),
        icon.map_or_else(Vec::new, long),
        words(&[91, 61, 62, 7, 3, 4, 5, 0x59511722]),
        long(11),
        words(&[0x99622c0c, 0]),
    ])
}

fn created_topic_message(id: u32, date: u32, title: &str) -> Vec<u8> {
    wire([
        words(&[0x7a800e0a, 0, id, 0xa2a5371e]),
        long(42),
        words(&[date, 0x0d999256, 0]),
        text(title),
        words(&[ICON_COLOR]),
    ])
}

fn forum_page(topics: &[Vec<u8>], messages: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0xa9ce6e95, 0, topics.len() as u32]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[]),
        words(&[77]),
    ])
}

fn saved_page(header: &[u32], dialogs: &[Vec<u8>], users: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(header),
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(users),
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
        json!({
            "channels": [channel(42, 2042, FORUM_FLAG)], "users": [], "topics": [],
            "pins": [], "replies": {}, "methods": [], "actions": []
        }),
        changes,
    )
}

fn channel(id: i64, hash: i64, flags: i32) -> Value {
    json!({
        "id": CHANNEL_NAMESPACE + id, "accessHash": hash, "title": "Forum",
        "creationDate": 1, "version": 1, "flags": flags, "groupFlags": 0, "participationStatus": 0
    })
}

fn topic_seed(thread: i64, message: i32, closed: bool, hidden: bool) -> Value {
    json!({
        "peer": FORUM, "thread": thread, "messageId": message, "messageNamespace": 0, "messageFlags": 4,
        "messageTimestamp": 100, "messageText": "Fixture topic",
        "creationDate": 100, "author": 11, "isOwnedByMe": false, "title": "Original", "icon": "3", "iconColor": 31,
        "incomingUnreadCount": 2, "isMarkedUnread": true, "maxIncomingReadId": 80,
        "maxKnownMessageId": 100, "maxOutgoingReadId": 83, "isClosed": closed, "isHidden": hidden, "isMessageFeeRemoved": false
    })
}

fn info(title: &str, icon: Option<&str>, color: u32) -> Value {
    json!({"title": title, "icon": icon, "iconColor": color})
}

fn local_topic(changes: Value) -> Value {
    overlay(
        json!({
            "info": info("Original", Some("3"), 31), "author": 11, "creationDate": 100,
            "isOwnedByMe": false, "incomingUnreadCount": 2, "isMarkedUnread": true, "maxIncomingReadId": 80,
            "maxOutgoingReadId": 83, "maxKnownMessageId": 100,
            "isClosed": true, "isHidden": true, "isMessageFeeRemoved": false
        }),
        changes,
    )
}

fn edit_flags(flags: u32) -> Vec<u8> {
    wire([words(&[0xcecc1134, flags]), forum_input_peer()])
}

fn index(timestamp: i32, thread: i64, message: i32) -> Value {
    json!({"timestamp": timestamp, "thread": thread, "message": message})
}

#[test]
fn forum_edits_and_close_use_distinct_fields_and_preserve_local_reads() {
    let data = updates(&[]);
    let general = local_topic(json!({
        "info": info("General", None, 31), "isClosed": false, "isHidden": false
    }));
    let other = local_topic(json!({
        "info": info("Snow 雪", Some(WIDE_ID_TEXT), 31), "isClosed": false
    }));
    check(&[(
        "topic edits and close requests",
        request(json!({
            "topics": [topic_seed(1, 100, true, true), topic_seed(9, 101, true, true)],
            "methods": [EDIT], "replies": {(EDIT): [data, data, data, data, "FORUM_TOPIC_INVALID"]},
            "actions": [
                {"op": "edit", "peer": FORUM, "thread": 1, "title": "General"},
                {"op": "edit", "peer": FORUM, "thread": 9, "title": "Snow 雪", "icon": WIDE_ID_TEXT},
                {"op": "close", "peer": FORUM, "thread": 1, "enabled": false},
                {"op": "close", "peer": FORUM, "thread": 9, "enabled": false},
                {"op": "topics", "peer": FORUM, "threads": [1, 9]},
                {"op": "edit", "peer": FORUM, "thread": 9, "title": "Rejected"},
                {"op": "close", "peer": MISSING, "thread": 9, "enabled": true},
                {"op": "topics", "peer": FORUM, "threads": [1, 9]}
            ]
        })),
        json!({
            "trace": [true, true, true, true, [general, other], false, false, [general, other]],
            "payloads": {(EDIT): [
                wire([edit_flags(1), words(&[1]), text("General")]),
                wire([edit_flags(3), words(&[9]), text("Snow 雪"), long(WIDE_ID)]),
                wire([edit_flags(4), words(&[1, FALSE])]),
                wire([edit_flags(4), words(&[9, FALSE])]),
                wire([edit_flags(3), words(&[9]), text("Rejected"), long(0)])
            ]}
        }),
    )]);
}

#[test]
fn general_visibility_is_optimistic_and_other_topics_are_rejected_locally() {
    let visible = local_topic(json!({"isHidden": false}));
    let hidden = local_topic(json!({}));
    check(&[(
        "hide error preserves optimistic update and closed state",
        request(json!({
            "topics": [topic_seed(1, 100, true, false), topic_seed(2, 101, true, false)],
            "methods": [EDIT], "replies": {(EDIT): ["FORUM_TOPIC_INVALID", updates(&[])]},
            "actions": [
                {"op": "hide", "peer": FORUM, "thread": 2, "enabled": true},
                {"op": "hide", "peer": FORUM, "thread": 1, "enabled": true},
                {"op": "topics", "peer": FORUM, "threads": [1, 2]},
                {"op": "hide", "peer": FORUM, "thread": 1, "enabled": false},
                {"op": "topics", "peer": FORUM, "threads": [1, 2]}
            ]
        })),
        json!({
            "trace": [false, true, [hidden, visible], true, [visible, visible]],
            "payloads": {(EDIT): [wire([edit_flags(8), words(&[1, TRUE])]), wire([edit_flags(8), words(&[1, FALSE])])]}
        }),
    )]);
}

#[test]
fn forum_pins_keep_full_ids_and_saved_pins_queue_the_oldest_base() {
    let prefix = wire([words(&[0x0e7841f0, 1]), forum_input_peer()]);
    check(&[(
        "forum RPC clamping and the saved operation log",
        request(json!({
            "pins": [{"peer": SELF, "order": ["17", "19"]}],
            "methods": [PIN, SAVED_PIN], "replies": {(PIN): [updates(&[]), "PINNED_TOO_MUCH"]},
            "actions": [
                {"op": "pin", "peer": FORUM, "order": ["7", "5"]},
                {"op": "state", "peer": FORUM},
                {"op": "pin", "peer": FORUM, "order": [WIDE_ID_TEXT, "4"]},
                {"op": "state", "peer": FORUM},
                {"op": "pin", "peer": MISSING, "order": ["1"]},
                {"op": "pin", "peer": SELF, "order": ["19", "23"]},
                {"op": "state", "peer": SELF},
                {"op": "savedPinBases", "peer": 0},
                {"op": "pin", "peer": SELF, "order": []},
                {"op": "state", "peer": SELF},
                {"op": "savedPinBases", "peer": 0}
            ]
        })),
        json!({
            "trace": [
                true, {"pins": ["7", "5"], "boundary": null},
                false, {"pins": [WIDE_ID_TEXT, "4"], "boundary": null},
                false, true, {"pins": ["19", "23"], "boundary": null}, [[17, 19]],
                true, {"pins": [], "boundary": null}, [[17, 19]]
            ],
            "payloads": {
                (PIN): [
                    wire([prefix.clone(), vector(&[words(&[7]), words(&[5])])]),
                    wire([prefix, vector(&[words(&[2_147_483_647]), words(&[4])])])
                ],
                (SAVED_PIN): []
            }
        }),
    )]);
}

#[test]
fn forum_mode_encodes_three_independent_booleans() {
    let booleans = [
        (true, false, true, [TRUE, FALSE, TRUE]),
        (false, true, false, [FALSE, TRUE, FALSE]),
        (false, false, true, [FALSE, FALSE, TRUE]),
        (true, true, false, [TRUE, TRUE, FALSE]),
    ];
    let cases: Vec<_> = booleans.as_chunks::<2>().0.iter().map(|pair| {
        let mut actions: Vec<_> = pair.iter().map(|&(enabled, tabs, sidebar, _)| {
            json!({"op": "mode", "peer": FORUM, "enabled": enabled, "tabs": tabs, "sidebar": sidebar})
        }).collect();
        actions.push(json!({"op": "mode", "peer": MISSING, "enabled": true, "tabs": true, "sidebar": true}));
        let expected: Vec<_> = pair.iter().map(|(_, _, _, encoded)| {
            wire([words(&[0xa2952b54]), input_channel(0xf35aec28, 42, 2042), words(encoded)])
        }).collect();
        (
            "wire booleans on success and RPC failure",
            request(json!({"methods": [MODE], "replies": {(MODE): [updates(&[]), "CHANNEL_INVALID"]}, "actions": actions})),
            json!({"trace": [true, true, true], "payloads": {(MODE): expected}}),
        )
    }).collect();
    check(&cases);
}

fn server_topic(changes: Value) -> Value {
    overlay(
        json!({
            "info": info("Older", None, ICON_COLOR), "author": 11, "creationDate": 110,
            "isOwnedByMe": false, "incomingUnreadCount": 7, "isMarkedUnread": false,
            "maxIncomingReadId": 61, "maxOutgoingReadId": 62, "maxKnownMessageId": 91,
            "isClosed": false, "isHidden": false, "isMessageFeeRemoved": false
        }),
        changes,
    )
}

#[test]
fn forum_page_merges_local_reads_and_stops_at_repeated_boundary() {
    let data = forum_page(
        &[
            forum_topic(11, 120, "Pinned", 0x4e, Some(WIDE_ID)),
            words(&[0x023f109b, 50]),
            forum_topic(9, 110, "Older", 0, Some(0)),
        ],
        &[created_topic_message(9, 110, "Older")],
    );
    let boundary = index(110, 9, 91);
    let pinned = server_topic(json!({
        "info": info("Pinned", Some(WIDE_ID_TEXT), ICON_COLOR), "creationDate": 120,
        "isOwnedByMe": true, "isClosed": true, "isHidden": true
    }));
    let older = server_topic(json!({}));
    let merged = overlay(
        pinned.clone(),
        json!({
            "incomingUnreadCount": 2, "isMarkedUnread": true, "maxIncomingReadId": 80,
            "maxOutgoingReadId": 83, "maxKnownMessageId": 100
        }),
    );
    let items = json!([
        {"thread": 11, "data": pinned, "topMessage": 91, "mentions": 3, "reactions": 4, "pollVotes": 5},
        {"thread": 9, "data": older, "topMessage": 91, "mentions": 3, "reactions": 4, "pollVotes": 5}
    ]);
    let prefix = |flags| wire([words(&[0xc68c219a, flags]), forum_input_peer()]);
    check(&[(
        "filtered page, local merge, repeated page, search and failed search",
        request(json!({
            "channels": [channel(42, 2042, FORUM_FLAG), channel(43, 2043, 0)],
            "topics": [topic_seed(11, 100, false, false), topic_seed(50, 101, false, false)],
            "methods": [TOPICS], "replies": {(TOPICS): [data, data, data, "CHANNEL_INVALID"]},
            "actions": [
                {"op": "page", "peer": FORUM, "query": "ski", "icon": WIDE_ID_TEXT, "limit": 25, "page": "first"},
                {"op": "applyPage", "page": "first", "removed": [50], "fetchStartedAt": 7000},
                {"op": "topics", "peer": FORUM, "threads": [11, 50, 9]},
                {"op": "state", "peer": FORUM},
                {"op": "page", "peer": FORUM, "offset": boundary, "limit": 25},
                {"op": "page", "peer": REGULAR, "limit": 25},
                {"op": "search", "peer": FORUM, "query": "snow"},
                {"op": "search", "peer": FORUM}
            ]
        })),
        json!({
            "trace": [
                {"peer": FORUM, "items": items, "pins": [11], "boundary": boundary, "pts": 77},
                null, [merged, null, older],
                {"pins": ["11"], "boundary": boundary},
                {"peer": FORUM, "items": items, "pins": null, "boundary": index(0, 0, 1), "pts": 77},
                null,
                [
                    {"thread": 11, "title": "Pinned", "icon": WIDE_ID_TEXT, "iconColor": ICON_COLOR},
                    {"thread": 9, "title": "Older", "icon": null, "iconColor": ICON_COLOR}
                ],
                []
            ],
            "payloads": {(TOPICS): [
                wire([prefix(3), text("ski"), long(WIDE_ID), words(&[0, 0, 0, 25])]),
                wire([prefix(0), words(&[110, 91, 9, 25])]),
                wire([prefix(1), text("snow"), words(&[0, 0, 0, 100])]),
                wire([prefix(0), words(&[0, 0, 0, 100])])
            ]}
        }),
    )]);
}

fn saved_thread(changes: Value) -> Value {
    overlay(
        json!({
            "info": info("", None, 0), "author": 17, "creationDate": 0, "isOwnedByMe": true,
            "incomingUnreadCount": 0, "isMarkedUnread": false, "maxIncomingReadId": 0,
            "maxOutgoingReadId": 0, "maxKnownMessageId": 91, "isClosed": false, "isHidden": false,
            "isMessageFeeRemoved": false
        }),
        changes,
    )
}

#[test]
fn saved_and_monoforum_pages_keep_their_distinct_counters_and_fallbacks() {
    let dialogs = [
        wire([words(&[0xbd87cb6c, 4, 0x59511722]), long(17), words(&[91])]),
        wire([
            words(&[0x64407ea7, 0x18, 0x59511722]),
            long(18),
            words(&[92, 65, 66, 7, 3]),
        ]),
    ];
    let users = [
        wire([words(&[0xd3bc4b7a]), long(17)]),
        wire([words(&[0xd3bc4b7a]), long(18)]),
    ];
    let items = json!([
        {"thread": 17, "data": saved_thread(json!({})), "topMessage": 91, "mentions": 0, "reactions": 0, "pollVotes": 0},
        {"thread": 18, "data": saved_thread(json!({
            "author": SELF, "isMarkedUnread": true, "isMessageFeeRemoved": true,
            "incomingUnreadCount": 7, "maxIncomingReadId": 65, "maxOutgoingReadId": 66, "maxKnownMessageId": 92
        })), "topMessage": 92, "mentions": 0, "reactions": 3, "pollVotes": 0}
    ]);
    let boundary = index(1, 17, 91);
    let mono_request = |date, id| {
        wire([
            words(&[0x1e91fc99, 2]),
            input_channel(0x27bcbbfc, 44, 2044),
            words(&[date, id, 0x7f3b18ea, 20]),
            long(0),
        ])
    };
    check(&[(
        "saved, monoforum, not modified, unsupported, and invalid",
        request(json!({
            "channels": [channel(44, 2044, MONOFORUM_FLAG)], "users": [SELF],
            "methods": [SAVED], "replies": {(SAVED): [
                saved_page(&[0xf83ae221], &dialogs, &users), saved_page(&[0x44ba9dd9, 9], &dialogs, &users),
                words(&[0xc01f6fe8, 9]), "SAVED_DIALOGS_UNSUPPORTED", "CHANNEL_INVALID"
            ]},
            "actions": [
                {"op": "page", "peer": SELF, "limit": 30},
                {"op": "page", "peer": MONO, "offset": boundary, "limit": 20},
                {"op": "page", "peer": MONO, "offset": boundary, "limit": 20},
                {"op": "page", "peer": MONO, "limit": 20},
                {"op": "page", "peer": MONO, "limit": 20}
            ]
        })),
        json!({
            "trace": [
                {"peer": SELF, "items": items, "pins": [17], "boundary": boundary, "pts": null},
                {"peer": MONO, "items": items, "pins": null, "boundary": index(0, 0, 1), "pts": null},
                {"peer": MONO, "items": [], "pins": null, "boundary": boundary, "pts": null},
                {"peer": MONO, "items": [], "pins": [], "boundary": index(0, 0, 1), "pts": null},
                null
            ],
            "payloads": {(SAVED): [
                wire([words(&[0x1e91fc99, 0, 0, 0, 0x7f3b18ea, 30]), long(0)]),
                mono_request(1, 91), mono_request(1, 91), mono_request(0, 0), mono_request(0, 0)
            ]}
        }),
    )]);
}

#[test]
fn notification_exceptions_resolve_only_existing_forum_topics() {
    let topic_notify = || wire([words(&[0xbec268ef, 0x226e6308, 0xa2a5371e]), long(42)]);
    let notifications = updates(&[
        wire([topic_notify(), words(&[11, 0x99622c0c, 4, 2_147_483_647])]),
        wire([
            words(&[0xbec268ef, 0x9fd40bd8, 0xa2a5371e]),
            long(42),
            words(&[0x99622c0c, 0]),
        ]),
        words(&[0x3354678f]),
        wire([topic_notify(), words(&[9, 0x99622c0c, 0])]),
    ]);
    let notify_request = wire([words(&[0x53577479, 1, 0xb8bc5b0c]), forum_input_peer()]);
    let by_id = || wire([words(&[0xaf0a4a08]), forum_input_peer()]);
    check(&[(
        "resolved topic, deleted topic, unrelated updates, and error fallback",
        request(json!({
            "methods": [NOTIFY, BY_ID],
            "replies": {
                (NOTIFY): [notifications, "CHANNEL_INVALID"],
                (BY_ID): [
                    forum_page(&[words(&[0x023f109b, 9]), forum_topic(11, 100, "Muted", 0, Some(87))], &[]),
                    "TOPICS_INVALID"
                ]
            },
            "actions": [
                {"op": "exceptions", "peer": FORUM},
                {"op": "exceptions", "peer": FORUM},
                {"op": "exceptions", "peer": MISSING}
            ]
        })),
        json!({
            "trace": [
                [{"thread": 11, "info": info("Muted", Some("87"), ICON_COLOR), "mute": {"kind": "muted", "until": 2_147_483_647}}],
                [], []
            ],
            "payloads": {
                (NOTIFY): [notify_request, notify_request],
                (BY_ID): [wire([by_id(), vector(&[words(&[11]), words(&[9])])]), wire([by_id(), vector(&[])])]
            }
        }),
    )]);
}
