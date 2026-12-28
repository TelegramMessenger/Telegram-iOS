use crate::common::batch;
use serde_json::{json, Value};

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn ints(values: &[i32]) -> Vec<u8> {
    list(&values.iter().map(|value| int(*value)).collect::<Vec<_>>())
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn hexes(items: &[Vec<u8>]) -> Vec<String> {
    items.iter().map(|item| hex(item.clone())).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32, flags2: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(flags2),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn private(id: i32, from: i64, flags: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | flags),
            int(0),
            int(id),
            peer_user(from),
            peer_user(from),
            int(1500),
            text("hi"),
        ],
    )
}

fn topic_message(id: i32, flags: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 3 | flags),
            int(0),
            int(id),
            peer_user(1001),
            peer_channel(401),
            tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(7)]),
            int(1500),
            text("topic"),
        ],
    )
}

fn saved_message(id: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 28),
            int(0),
            int(id),
            peer_user(1001),
            peer_channel(402),
            peer_user(1001),
            int(1500),
            text("direct"),
        ],
    )
}

fn commented_post(id: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 14 | 1 << 23),
            int(0),
            int(id),
            peer_channel(400),
            int(1500),
            text("post"),
            tl(
                0x83d60fc2,
                &[int(1 | 1 << 2), int(4), int(0), long(403), int(12)],
            ),
        ],
    )
}

fn inbox(peer: Vec<u8>, top: Option<i32>, max: i32, unread: i32, pts: i32) -> Vec<u8> {
    let mut parts = vec![int((top.is_some() as i32) << 1), peer];
    parts.extend(top.map(int));
    parts.extend([int(max), int(unread), int(pts), int(1)]);
    tl(0x9e84bc99, &parts)
}

fn outbox(peer: Vec<u8>, max: i32, pts: i32) -> Vec<u8> {
    tl(0x2f2f21bf, &[peer, int(max), int(pts), int(1)])
}

fn channel_inbox(channel: i64, max: i32, unread: i32, pts: i32) -> Vec<u8> {
    tl(
        0x922e6e10,
        &[int(0), long(channel), int(max), int(unread), int(pts)],
    )
}

fn channel_outbox(channel: i64, max: i32) -> Vec<u8> {
    tl(0xb75f99a9, &[long(channel), int(max)])
}

fn discussion_inbox(channel: i64, top: i32, max: i32, post: Option<(i64, i32)>) -> Vec<u8> {
    let mut parts = vec![
        int(post.is_some() as i32),
        long(channel),
        int(top),
        int(max),
    ];
    if let Some((broadcast, id)) = post {
        parts.push(long(broadcast));
        parts.push(int(id));
    }
    tl(0xd6b19546, &parts)
}

fn discussion_outbox(channel: i64, top: i32, max: i32) -> Vec<u8> {
    tl(0x695c9e7c, &[long(channel), int(top), int(max)])
}

fn direct_inbox(channel: i64, saved: i64, max: i32) -> Vec<u8> {
    tl(0x77b0e372, &[long(channel), peer_user(saved), int(max)])
}

fn direct_outbox(channel: i64, saved: i64, max: i32) -> Vec<u8> {
    tl(0xa4a79376, &[long(channel), peer_user(saved), int(max)])
}

fn unread_mark(dialog: Vec<u8>, unread: bool, saved: Option<i64>) -> Vec<u8> {
    let mut parts = vec![int(unread as i32 | (saved.is_some() as i32) << 1), dialog];
    parts.extend(saved.map(peer_user));
    tl(0xb658f23e, &parts)
}

fn dialog(peer: Vec<u8>) -> Vec<u8> {
    tl(0xe56dbf05, &[peer])
}

fn contents(ids: &[i32]) -> Vec<u8> {
    tl(0xf8227181, &[int(1), ints(ids), int(11), int(1), int(1700)])
}

fn channel_contents(channel: i64, top: Option<i32>, saved: Option<i64>, ids: &[i32]) -> Vec<u8> {
    let mut parts = vec![
        int(top.is_some() as i32 | (saved.is_some() as i32) << 1),
        long(channel),
    ];
    parts.extend(top.map(int));
    parts.extend(saved.map(peer_user));
    parts.push(ints(ids));
    tl(0x25f324f7, &parts)
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(1600), int(0)],
    ))]})
}

fn difference(updates: &[Vec<u8>], pts: i32) -> Value {
    let state = tl(0xa56c2a3e, &[int(pts), int(0), int(1800), int(0), int(0)]);
    let parts = [
        int(0),
        list(&[]),
        list(&[]),
        list(updates),
        list(&[]),
        list(&[]),
        state,
    ];
    json!({"op":"answer","wire":hex(tl(0xb78fca40, &parts))})
}

fn store(wire: &[Vec<u8>], forum: bool) -> Value {
    json!({"op":"messages","forum":forum,"wire":hexes(wire)})
}

fn seeded() -> Vec<Value> {
    let users = vec![user(1000, "Me"), user(1001, "Ann"), user(1002, "Bea")];
    let chats = vec![
        channel(400, "News", 1 << 5, 0),
        channel(401, "Forum", 1 << 8 | 1 << 30, 0),
        channel(402, "Direct", 1 << 8, 1 << 17),
        channel(403, "Talk", 1 << 8, 0),
    ];
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":hexes(&users),"chats":hexes(&chats)}),
        json!({"op":"include","peers":["u:1001","u:1002","c:400","c:401","c:402","c:403"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
        json!({"op":"channelState","peer":"c:402","pts":300}),
        json!({"op":"channelState","peer":"c:403","pts":400}),
    ]
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_reads", &[json!({"steps":all_steps})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn read_state(peer: &str) -> Value {
    json!({"kind":"readState","peer":peer})
}

#[test]
fn inbox_reads_apply_at_the_matching_pts_and_keep_a_local_mark_ahead() {
    let mut setup = seeded();
    setup.extend([
        store(
            &[
                private(1, 1001, 0),
                private(2, 1001, 0),
                private(3, 1001, 0),
            ],
            false,
        ),
        json!({"op":"readState","peer":"u:1001","value":[1,0,3,2,0]}),
        json!({"op":"readState","peer":"c:400","value":[5,0,9,4,0]}),
    ]);
    let all = observe(json!([
        read_state("u:1001"),
        read_state("u:1002"),
        read_state("c:400"),
    ]));
    let results = run(
        setup,
        vec![
            push(&[
                inbox(peer_user(1001), None, 2, 1, 11),
                inbox(peer_user(1002), None, 7, 3, 12),
                channel_inbox(400, 8, 1, 100),
            ]),
            all.clone(),
            push(&[
                inbox(peer_user(1001), None, 1, 2, 13),
                channel_inbox(400, 6, 2, 100),
            ]),
            all.clone(),
            push(&[channel_inbox(400, 20, 0, 999)]),
            all.clone(),
            push(&[outbox(peer_user(1001), 3, 14), channel_outbox(400, 2)]),
            all.clone(),
            difference(
                &[
                    inbox(peer_user(1001), None, 3, 0, 14),
                    inbox(peer_user(1002), None, 7, 3, 14),
                ],
                20,
            ),
            all.clone(),
            difference(&[inbox(peer_user(1001), None, 1, 2, 20)], 21),
            all,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[[0, 2, 0, 3, 1, false]], null, [[0, 8, 0, 9, 1, false]]]),
            json!({}),
            json!([[[0, 2, 0, 3, 1, false]], null, [[0, 8, 0, 9, 1, false]]]),
            json!({}),
            json!([[[0, 2, 0, 3, 1, false]], null, [[0, 20, 0, 9, 1, false]]]),
            json!({}),
            json!([[[0, 2, 3, 3, 1, false]], null, [[0, 20, 2, 9, 1, false]]]),
            json!({"applied": {}, "reads": 1, "slice": false}),
            json!([
                [[0, 3, 3, 3, 0, false]],
                [[0, 7, 7, 7, 3, false]],
                [[0, 20, 2, 9, 1, false]]
            ]),
            json!({"applied": {}, "reads": 1, "slice": false}),
            json!([
                [[0, 3, 3, 3, 0, false]],
                [[0, 7, 7, 7, 3, false]],
                [[0, 20, 2, 9, 1, false]]
            ]),
        ]
    );
}

#[test]
fn thread_reads_move_topic_counters_and_the_comment_marker_forward_only() {
    let mut setup = seeded();
    setup.extend([
        store(
            &[
                topic_message(30, 0),
                topic_message(31, 0),
                topic_message(32, 0),
                topic_message(33, 0),
            ],
            true,
        ),
        store(&[saved_message(41)], false),
        store(&[commented_post(2)], false),
        json!({"op":"thread","peer":"c:401","thread":7,"value":[3,30,33,1]}),
        json!({"op":"thread","peer":"c:402","thread":1001,"value":[2,40,41,1]}),
    ]);
    let threads = observe(json!([
        {"kind":"thread","peer":"c:401","thread":7},
        {"kind":"thread","peer":"c:402","thread":1001},
        {"kind":"messages","peer":"c:400"},
    ]));
    let results = run(
        setup,
        vec![
            push(&[
                inbox(peer_channel(401), Some(7), 32, 0, 11),
                discussion_outbox(401, 7, 20),
                direct_inbox(402, 1001, 41),
                direct_outbox(402, 1001, 40),
                discussion_inbox(403, 5, 9, Some((400, 2))),
            ]),
            threads.clone(),
            push(&[
                discussion_inbox(401, 7, 33, None),
                discussion_inbox(401, 7, 31, None),
                discussion_outbox(401, 7, 15),
                discussion_inbox(403, 5, 4, Some((400, 2))),
            ]),
            threads,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "threadReadIn": ["c:401 7 32", "c:402 1001 41", "c:403 5 9"],
                "threadReadOut": ["c:401 7 20", "c:402 1001 40"]
            }),
            json!([
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 32,
                    "maxKnown": 33,
                    "maxOut": 20,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 1
                },
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 41,
                    "maxKnown": 41,
                    "maxOut": 40,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 2
                },
                [
                    {
                        "attrs": ["entities:", "thread:4:12:9"],
                        "author": "c:400",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/2",
                        "text": "post",
                        "thread": 1
                    }
                ]
            ]),
            json!({"threadReadIn": ["c:401 7 33", "c:403 5 4"], "threadReadOut": ["c:401 7 15"]}),
            json!([
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 33,
                    "maxKnown": 33,
                    "maxOut": 20,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 0
                },
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 41,
                    "maxKnown": 41,
                    "maxOut": 40,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 2
                },
                [
                    {
                        "attrs": ["entities:", "thread:4:12:9"],
                        "author": "c:400",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/2",
                        "text": "post",
                        "thread": 1
                    }
                ]
            ]),
        ]
    );
}

#[test]
fn unread_marks_secret_reads_and_content_reads_reach_messages_and_topics() {
    let mut setup = seeded();
    setup.extend([
        store(&[private(1, 1001, 1 << 4 | 1 << 5)], false),
        json!({"op":"readState","peer":"u:1001","value":[1,0,1,0,0]}),
        store(
            &[
                topic_message(31, 1 << 4 | 1 << 5),
                topic_message(32, 1 << 4 | 1 << 5),
            ],
            true,
        ),
        store(&[saved_message(41)], false),
        json!({"op":"thread","peer":"c:402","thread":1001,"value":[0,41,41,0]}),
        json!({"op":"secretChat","peer":"s:7","regular":"u:1001"}),
    ]);
    let all = observe(json!([
        read_state("u:1001"),
        {"kind":"thread","peer":"c:402","thread":1001},
        {"kind":"messages","peer":"c:401"},
        {"kind":"messages","peer":"u:1001"},
    ]));
    let results = run(
        setup,
        vec![
            all.clone(),
            push(&[
                unread_mark(dialog(peer_user(1001)), true, None),
                unread_mark(dialog(peer_channel(402)), true, Some(1001)),
                unread_mark(tl(0x514519e2, &[int(1)]), true, None),
                unread_mark(tl(0x2f65c8e4, &[long(407)]), true, None),
                tl(0x38fe25b7, &[int(7), int(1500), int(1600)]),
                contents(&[1, 999]),
                channel_contents(401, Some(7), None, &[31, 999]),
                channel_contents(402, None, Some(1001), &[41]),
            ]),
            all.clone(),
            push(&[
                unread_mark(dialog(peer_user(1001)), false, None),
                unread_mark(dialog(peer_channel(402)), false, Some(1001)),
                unread_mark(dialog(peer_channel(402)), true, Some(1002)),
                contents(&[1]),
            ]),
            all,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!([
                [[0, 1, 0, 1, 0, false]],
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 41,
                    "maxKnown": 41,
                    "maxOut": 0,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 0
                },
                [
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=false:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/31",
                        "text": "topic",
                        "thread": 7
                    },
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=false:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/32",
                        "text": "topic",
                        "thread": 7
                    }
                ],
                [
                    {
                        "attrs": [
                            "entities:",
                            "mention:consumed=false:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "hi"
                    }
                ]
            ]),
            json!({}),
            json!([
                [[0, 1, 0, 1, 0, true]],
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": true,
                    "maxIn": 41,
                    "maxKnown": 41,
                    "maxOut": 0,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 0
                },
                [
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=true:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/31",
                        "text": "topic",
                        "thread": 7
                    },
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=false:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/32",
                        "text": "topic",
                        "thread": 7
                    }
                ],
                [
                    {
                        "attrs": [
                            "entities:",
                            "mention:consumed=true:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "hi"
                    }
                ]
            ]),
            json!({}),
            json!([
                [[0, 1, 0, 1, 0, false]],
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 7,
                    "created": 100,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 41,
                    "maxKnown": 41,
                    "maxOut": 0,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "Seed",
                    "unread": 0
                },
                [
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=true:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/31",
                        "text": "topic",
                        "thread": 7
                    },
                    {
                        "attrs": [
                            "reply:c:401/0/7",
                            "entities:",
                            "mention:consumed=false:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/32",
                        "text": "topic",
                        "thread": 7
                    }
                ],
                [
                    {
                        "attrs": [
                            "entities:",
                            "mention:consumed=true:pending=false",
                            "NotificationInfoMessageAttribute"
                        ],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "hi"
                    }
                ]
            ]),
        ]
    );
}
