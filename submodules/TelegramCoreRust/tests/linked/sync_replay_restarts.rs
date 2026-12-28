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

fn msg(id: i32, peer: Vec<u8>, body: &str, fields: &[(i32, Vec<u8>)]) -> Vec<u8> {
    let mut flags = 1 << 8;
    let mut saved = Vec::new();
    let mut reply = Vec::new();
    let mut after = Vec::new();
    for (bit, value) in fields {
        flags |= 1 << bit;
        match *bit {
            28 => saved = value.clone(),
            3 => reply = value.clone(),
            _ => after.push((*bit, value.clone())),
        }
    }
    let order = [4, 5, 9, 7, 10, 15, 20];
    after.sort_by_key(|(bit, _)| order.iter().position(|item| item == bit).unwrap());
    let mut parts = vec![
        int(flags),
        int(0),
        int(id),
        peer_user(1001),
        peer,
        saved,
        reply,
    ];
    parts.push(int(1500));
    parts.push(text(body));
    parts.extend(after.into_iter().map(|(_, value)| value));
    tl(0xf901a47e, &parts)
}

fn post(id: i32, body: &str) -> Vec<u8> {
    msg(id, peer_channel(400), body, &[])
}

fn topic_reply(topic: i32) -> (i32, Vec<u8>) {
    (3, tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(topic)]))
}

fn notify(mute_until: i32) -> Vec<u8> {
    tl(0x99622c0c, &[int(1 << 2), int(mute_until)])
}

fn topic(id: i32, channel: i64, title: &str) -> Vec<u8> {
    tl(
        0xfcdad815,
        &[
            int(0),
            int(id),
            int(1200),
            peer_channel(channel),
            text(title),
            int(0x6fb9f0),
            int(id + 30),
            int(id + 20),
            int(id + 10),
            int(2),
            int(1),
            int(3),
            int(0),
            peer_user(1001),
            notify(0),
        ],
    )
}

fn channel_messages(items: &[Vec<u8>]) -> String {
    hex(tl(
        0xc776ba4e,
        &[
            int(0),
            int(210),
            int(items.len() as i32),
            list(items),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn store(wire: &[Vec<u8>], forum: bool) -> Value {
    json!({"op":"messages","forum":forum,"wire":hexes(wire)})
}

fn seeded() -> Vec<Value> {
    let hashless = tl(
        0x7ad15240,
        &[
            int(1 << 5),
            int(0),
            long(406),
            text("Hashless"),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    );
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
    let chats = vec![
        channel(400, "News", 1 << 5, 0),
        channel(401, "Forum", 1 << 8 | 1 << 30, 0),
        channel(402, "Direct", 1 << 8, 1 << 17),
        hashless,
    ];
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":hexes(&users),"chats":hexes(&chats)}),
        json!({"op":"include","peers":["c:400","c:401","c:402","c:406"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
    ]
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_restarts",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn query(kind: &str, peer: &str) -> Value {
    json!({"kind":kind,"peer":peer})
}

fn payloads(method: &str) -> Value {
    json!({"kind":"payloads","method":method})
}

fn poll(peer: &str) -> Value {
    json!({"op":"poll","peer":peer})
}

fn too_long(timeout: i32, topics: &[Vec<u8>], dialog: Vec<u8>, messages: &[Vec<u8>]) -> String {
    hex(tl(
        0x15b37781,
        &[
            int(1 | 1 << 1 | 1 << 2),
            int(timeout),
            list(topics),
            dialog,
            list(messages),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn dialog(channel: i64, top: i32, pts: i32) -> Vec<u8> {
    tl(
        0xfc89f7f3,
        &[
            int(1 | 1 << 5),
            peer_channel(channel),
            int(top),
            int(top - 2),
            int(top - 3),
            int(2),
            int(1),
            int(3),
            int(0),
            notify(2_000_000_000),
            int(pts),
            int(86400),
        ],
    )
}

#[test]
fn too_long_differences_restart_the_history_and_reload_topic_lists() {
    let mut setup = seeded();
    setup.push(store(&[post(1, "old")], false));
    setup.push(store(&[msg(2, peer_channel(401), "general", &[])], true));
    setup.push(json!({"op":"thread","peer":"c:401","thread":1,"value":[0,2,2,0]}));
    let forum_list = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(1),
            list(&[topic(12, 401, "Listed")]),
            list(&[msg(
                42,
                peer_channel(401),
                "listed top",
                &[
                    topic_reply(12),
                    (9, tl(0x68cb6283, &[int(0), peer_user(1001), int(5)])),
                ],
            )]),
            list(&[]),
            list(&[]),
            int(400),
        ],
    ));
    let saved_list = hex(tl(
        0xf83ae221,
        &[
            list(&[tl(
                0x64407ea7,
                &[
                    int(0),
                    peer_user(1001),
                    int(65),
                    int(62),
                    int(63),
                    int(4),
                    int(2),
                ],
            )]),
            list(&[msg(
                65,
                peer_channel(402),
                "saved top",
                &[(28, peer_user(1001))],
            )]),
            list(&[]),
            list(&[]),
        ],
    ));
    let by_id = hex(tl(
        0xf83ae221,
        &[list(&[]), list(&[]), list(&[]), list(&[])],
    ));
    let no_story = hex(tl(
        0x63c3dd0a,
        &[int(0), int(0), list(&[]), list(&[]), list(&[])],
    ));
    let results = run(
        json!({
            "updates.getChannelDifference":[
                too_long(3, &[], dialog(400, 20, 300), &[post(19, "nineteen"), post(20, "twenty")]),
                too_long(4, &[topic(9, 401, "Carried")], dialog(401, 40, 400), &[msg(40, peer_channel(401), "forty", &[topic_reply(9)])]),
                too_long(5, &[], dialog(402, 60, 500), &[msg(60, peer_channel(402), "sixty", &[(28, peer_user(1001))])])
            ],
            "channels.getMessages":[channel_messages(&[msg(9, peer_channel(401), "topic root", &[])])],
            "messages.getForumTopics":[forum_list],
            "messages.getSavedDialogs":[saved_list],
            "messages.getSavedDialogsByID":[by_id],
            "stories.getStoriesByID":[no_story]
        }),
        setup,
        vec![
            poll("c:400"),
            poll("c:401"),
            poll("c:402"),
            observe(json!([
                payloads("messages.getForumTopics"),
                payloads("messages.getSavedDialogs"),
                payloads("stories.getStoriesByID"),
                payloads("messages.getForumTopicsByID"),
                payloads("messages.getSavedDialogsByID"),
                payloads("channels.getMessages"),
                query("messages", "c:400"),
                query("holes", "c:400"),
                query("readState", "c:400"),
                query("counters", "c:400"),
                query("channelState", "c:400"),
                query("cached", "c:400"),
                query("notify", "c:400"),
                {"kind":"thread","peer":"c:401","thread":9},
                {"kind":"thread","peer":"c:401","thread":12},
                {"kind":"thread","peer":"c:402","thread":1001},
                query("messages", "c:401"),
                query("messages", "c:402")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:400/0/20"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:400 global u:1001 none", "c:400 thread(1) u:1001 none"]
            }),
            json!({
                "added": ["c:401/0/40"],
                "poll": "applied",
                "timeout": 4,
                "typing": ["c:401 global u:1001 none", "c:401 thread(9) u:1001 none"]
            }),
            json!({
                "added": ["c:402/0/60"],
                "poll": "applied",
                "timeout": 5,
                "typing": ["c:402 global u:1001 none", "c:402 thread(1001) u:1001 none"]
            }),
            json!([
                [
                    "9a218cc600000000fcbbbc279101000000000000070000000000000000000000000000000000000014000000"
                ],
                [
                    "99fc911e02000000fcbbbc27920100000000000007000000000000000000000000000000ea183b7f140000000000000000000000"
                ],
                ["74ca74574ca5e8dde903000000000000090000000000000015c4b51c0100000005000000"],
                [],
                [
                    "969c6f6f02000000fcbbbc279201000000000000070000000000000015c4b51c010000004ca5e8dde9030000000000000900000000000000"
                ],
                [
                    "239a8cad28ec5af39101000000000000070000000000000015c4b51c010000009583d8ba28000000"
                ],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "old",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/19",
                        "text": "nineteen",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/20",
                        "text": "twenty",
                        "thread": 1
                    }
                ],
                [[1, 19]],
                [[0, 18, 17, 20, 2, false]],
                [
                    "- MessageCounterKind(rawValue: 1) count=1 confirmed=true",
                    "- MessageCounterKind(rawValue: 2) count=3 confirmed=true",
                    "- MessageCounterKind(rawValue: 4) count=0 confirmed=true"
                ],
                [300, 300, 20],
                {
                    "autoremove": "known(Optional(CachedPeerAutoremoveTimeout.Value(peerValue: 86400)))",
                    "bots": [],
                    "call": null,
                    "channel": true,
                    "migration": null,
                    "minAvailable": null,
                    "requests": null,
                    "slowUntil": null,
                    "status": null,
                    "theme": null
                },
                "unmuted default",
                null,
                {
                    "author": "u:1001",
                    "closed": false,
                    "color": 7322096,
                    "created": 1200,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 32,
                    "maxKnown": 42,
                    "maxOut": 22,
                    "mute": "unmuted",
                    "owned": false,
                    "title": "Listed",
                    "unread": 2
                },
                {
                    "author": "u:1000",
                    "closed": false,
                    "color": 0,
                    "created": 0,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 62,
                    "maxKnown": 65,
                    "maxOut": 63,
                    "mute": "unmuted",
                    "owned": true,
                    "title": "",
                    "unread": 4
                },
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/2",
                        "text": "general",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/9",
                        "text": "topic root",
                        "thread": 1
                    },
                    {
                        "attrs": ["reply:c:401/0/9", "entities:", "pts:400"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/40",
                        "text": "forty",
                        "thread": 9
                    },
                    {
                        "attrs": ["reply:c:401/0/12", "entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/42",
                        "media": ["TelegramMediaStory"],
                        "text": "listed top",
                        "thread": 12
                    }
                ],
                [
                    {
                        "attrs": ["entities:", "pts:500"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/60",
                        "text": "sixty",
                        "thread": 1001
                    },
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/65",
                        "text": "saved top",
                        "thread": 1001
                    }
                ]
            ]),
        ]
    );
}
