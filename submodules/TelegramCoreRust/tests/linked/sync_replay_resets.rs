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

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32, members: Option<i32>) -> Vec<u8> {
    let mut parts = vec![
        int(1 << 13 | (members.is_some() as i32) << 17 | flags),
        int(0),
        long(id),
        long(7),
        text(title),
        tl(0x37c1011c, &[]),
        int(100),
    ];
    parts.extend(members.map(int));
    tl(0x7ad15240, &parts)
}

fn message(
    id: i32,
    peer: Vec<u8>,
    body: &str,
    media: Option<Vec<u8>>,
    reply: Option<i32>,
) -> Vec<u8> {
    let flags = 1 << 8 | (media.is_some() as i32) << 9 | (reply.is_some() as i32) << 3;
    let mut parts = vec![int(flags), int(0), int(id), peer_user(1001), peer];
    if let Some(reply) = reply {
        parts.push(tl(0xddb5ab75, &[int(1 << 4), int(reply)]));
    }
    parts.push(int(1500));
    parts.push(text(body));
    parts.extend(media);
    tl(0xf901a47e, &parts)
}

fn updates(items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(2000), int(0)],
    ))
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[updates(items)]})
}

fn channel_too_long(id: i64, pts: i32) -> Vec<u8> {
    tl(0x54dec275, &[int(1), long(id), int(pts)])
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_resets",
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

fn seeded(channel_id: i64) -> Vec<Value> {
    let peer = format!("c:{channel_id}");
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann")), hex(user(1002, "Bo"))],"chats":[hex(channel(channel_id, "Group", 1 << 8, None))]}),
        json!({"op":"include","peers":[peer]}),
        json!({"op":"channelState","peer":peer,"pts":100}),
    ]
}

fn peer_dialogs(dialogs: &[Vec<u8>], messages: &[Vec<u8>]) -> String {
    hex(tl(
        0xa749f3e5,
        &[
            int(0),
            list(dialogs),
            list(messages),
            list(&[]),
            list(&[]),
            tl(0xa56c2a3e, &[int(10), int(0), int(1000), int(0), int(0)]),
        ],
    ))
}

#[test]
fn replies_of_scheduled_and_quick_messages_and_unknown_chats_are_read() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1000, "Me")), hex(user(1001, "Ann"))]}),
        json!({"op":"include","peers":["u:1001"]}),
        json!({"op":"messages","wire":[
            hex(message(5, peer_user(1001), "five", None, None)),
            hex(message(6, peer_user(1000), "six", None, None)),
        ]}),
    ];
    let scheduled = tl(
        0x39a51dfb,
        &[message(3, peer_user(1001), "later", None, Some(5))],
    );
    let quick_message = tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 3 | 1 << 30),
            int(0),
            int(4),
            peer_user(1001),
            peer_user(1000),
            tl(0xddb5ab75, &[int(1 << 4), int(6)]),
            int(1500),
            text("shortcut"),
            int(12),
        ],
    );
    let quick = tl(0x3e050d0f, &[quick_message]);
    let reactions = tl(
        0x1e297bfa,
        &[
            int(0),
            peer_user(1001),
            int(5),
            tl(
                0x0a339f0b,
                &[
                    int(0),
                    list(&[tl(
                        0xa3d1cb80,
                        &[int(0), tl(0x1b2286b8, &[text("+")]), int(2)],
                    )]),
                ],
            ),
        ],
    );
    let legacy = tl(0x36c6019a, &[long(301)]);
    let difference = hex(tl(
        0x07c52f53,
        &[
            int(0),
            list(&[
                message(1, peer_channel(405), "topic", None, None),
                message(7, legacy, "gone", None, None),
            ]),
            list(&[]),
            list(&[reactions]),
            list(&[
                channel(405, "Forum", 1 << 8 | 1 << 30, None),
                tl(0x29562865, &[long(301)]),
            ]),
            list(&[]),
            tl(0xa56c2a3e, &[int(10), int(0), int(1001), int(0), int(0)]),
        ],
    ));
    let no_topics = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(0),
            list(&[]),
            list(&[]),
            list(&[]),
            list(&[]),
            int(300),
        ],
    ));
    let mut results = run(
        json!({
            "messages.getPeerDialogs":[peer_dialogs(&[], &[]), peer_dialogs(&[], &[])],
            "messages.getForumTopicsByID":[no_topics.clone(), no_topics.clone(), no_topics],
        }),
        setup,
        vec![
            push(&[scheduled, quick]),
            observe(json!([
                query("messages", "u:1001"),
                query("messages", "u:1000")
            ])),
            json!({"op":"difference","wire":difference}),
            observe(json!([
                query("messages", "u:1001"),
                query("messages", "c:405"),
                query("messages", "g:301"),
                query("counters", "u:1001"),
                {"kind":"payloads","method":"messages.getForumTopicsByID"},
                {"kind":"payloads","method":"messages.getPeerDialogs"},
            ])),
        ],
    );
    let asked = results[3][5][1].take();
    let legacy = tl(0xfcaafeb7, &[tl(0x35a95cb9, &[long(301)])]);
    let forum = tl(0xfcaafeb7, &[tl(0x27bcbbfc, &[long(405), long(7)])]);
    let either = [[legacy.clone(), forum.clone()], [forum, legacy]]
        .map(|peers| json!(hex(tl(0xe470bcfd, &[list(&peers)]))));
    assert!(either.contains(&asked), "{asked}");
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/5",
                        "text": "five"
                    },
                    {
                        "attrs": ["reply:u:1001/0/5", "entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "3/3",
                        "text": "later"
                    }
                ],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/6",
                        "text": "six"
                    },
                    {
                        "attrs": ["reply:u:1000/0/6", "entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "5/4",
                        "text": "shortcut",
                        "thread": 12
                    }
                ]
            ]),
            json!({
                "added": ["g:301/0/7"],
                "inlineResets": ["c:405 -"],
                "typing": ["g:301 global u:1001 none"]
            }),
            json!([
                [
                    {
                        "attrs": ["entities:", "reactions:+=2:unseen=false"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/5",
                        "text": "five"
                    },
                    {
                        "attrs": ["reply:u:1001/0/5", "entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "3/3",
                        "text": "later"
                    }
                ],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "topic",
                        "thread": 1
                    }
                ],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/7",
                        "text": "gone"
                    }
                ],
                [],
                [
                    "084a0aaffcbbbc279501000000000000070000000000000015c4b51c0100000001000000",
                    "084a0aaffcbbbc279501000000000000070000000000000015c4b51c0100000001000000",
                    "084a0aaffcbbbc279501000000000000070000000000000015c4b51c0100000001000000"
                ],
                [
                    "fdbc70e415c4b51c01000000b7feaafcfcbbbc2795010000000000000700000000000000",
                    null
                ]
            ]),
        ]
    );
}

#[test]
fn a_difference_resets_a_forum_from_its_dialogs_and_stores_before_references() {
    let mut setup = seeded(406);
    setup[1] = json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[
        hex(channel(406, "Forum", 1 << 8 | 1 << 30, None)),
        hex(channel(407, "Outside", 1 << 5, None)),
    ]});
    setup.push(json!({"op":"channelState","peer":"c:407","pts":5}));
    let draft = tl(0x9cb1d4fa, &[int(0), text("unsent"), int(1900)]);
    let dialog = tl(
        0xfc89f7f3,
        &[
            int(1 | 1 << 1),
            peer_channel(406),
            int(30),
            int(29),
            int(28),
            int(1),
            int(0),
            int(0),
            int(0),
            tl(0x99622c0c, &[int(0)]),
            int(300),
            draft,
        ],
    );
    let community = tl(0xf78a0973, &[int(0), long(900), tl(0x99622c0c, &[int(0)])]);
    let dialogs = peer_dialogs(
        &[community, dialog],
        &[message(30, peer_channel(406), "top", None, Some(29))],
    );
    let replied = hex(tl(
        0xc776ba4e,
        &[
            int(0),
            int(300),
            int(1),
            list(&[message(29, peer_channel(406), "replied", None, None)]),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ));
    let topics = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(0),
            list(&[]),
            list(&[]),
            list(&[]),
            list(&[]),
            int(300),
        ],
    ));
    let difference = hex(tl(
        0x07c52f53,
        &[
            int(0),
            list(&[]),
            list(&[]),
            list(&[channel_too_long(406, 300)]),
            list(&[]),
            list(&[]),
            tl(0xa56c2a3e, &[int(10), int(0), int(1001), int(0), int(0)]),
        ],
    ));
    let empty = hex(tl(0x3e11affb, &[int(1), int(6), int(3)]));
    let results = run(
        json!({
            "messages.getPeerDialogs":[dialogs],
            "channels.getMessages":[replied],
            "messages.getForumTopics":[topics.clone()],
            "messages.getForumTopicsByID":[topics.clone(), topics],
            "updates.getChannelDifference":[empty],
        }),
        setup,
        vec![
            json!({"op":"difference","wire":difference,"references":"storeFirst"}),
            observe(json!([
                query("messages", "c:406"),
                query("draft", "c:406"),
                query("notify", "c:900"),
                query("channelState", "c:406"),
                {"kind":"payloads","method":"channels.getMessages"},
                {"kind":"payloads","method":"messages.getForumTopics"},
            ])),
            json!({"op":"poll","peer":"c:407"}),
            observe(json!([
                query("channelState", "c:407"),
                query("inclusion", "c:407")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:406/0/30"],
                "inlineResets": ["c:406 300"],
                "typing": ["c:406 global u:1001 none", "c:406 thread(1) u:1001 none"]
            }),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/29",
                        "text": "replied",
                        "thread": 1
                    },
                    {
                        "attrs": ["reply:c:406/0/29", "entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/30",
                        "text": "top",
                        "thread": 1
                    }
                ],
                ["unsent 1900", 1900],
                "default default",
                [300, 300, 30],
                [
                    "239a8cad28ec5af39601000000000000070000000000000015c4b51c010000009583d8ba1e000000"
                ],
                [
                    "9a218cc600000000fcbbbc279601000000000000070000000000000000000000000000000000000014000000"
                ]
            ]),
            json!({"poll": "applied"}),
            json!([[6, null, null], [0, null, 100]]),
        ]
    );
}

#[test]
fn an_inline_once_difference_asks_for_an_unknown_topic_once_less() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))]}),
    ];
    let difference = hex(tl(
        0x07c52f53,
        &[
            int(0),
            list(&[message(1, peer_channel(405), "topic", None, None)]),
            list(&[]),
            list(&[]),
            list(&[channel(405, "Forum", 1 << 8 | 1 << 30, None)]),
            list(&[]),
            tl(0xa56c2a3e, &[int(10), int(0), int(1001), int(0), int(0)]),
        ],
    ));
    let no_topics = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(0),
            list(&[]),
            list(&[]),
            list(&[]),
            list(&[]),
            int(300),
        ],
    ));
    let results = run(
        json!({
            "messages.getPeerDialogs":[peer_dialogs(&[], &[]), peer_dialogs(&[], &[])],
            "messages.getForumTopicsByID":[no_topics.clone(), no_topics.clone(), no_topics],
        }),
        setup,
        vec![
            json!({"op":"difference","wire":difference,"references":"once"}),
            observe(json!([
                query("messages", "c:405"),
                {"kind":"payloads","method":"messages.getForumTopicsByID"},
                {"kind":"payloads","method":"messages.getPeerDialogs"},
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"inlineResets": ["c:405 -"]}),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/1",
                        "text": "topic",
                        "thread": 1
                    }
                ],
                [
                    "084a0aaffcbbbc279501000000000000070000000000000015c4b51c0100000001000000",
                    "084a0aaffcbbbc279501000000000000070000000000000015c4b51c0100000001000000"
                ],
                [
                    "fdbc70e415c4b51c01000000b7feaafcfcbbbc2795010000000000000700000000000000",
                    "fdbc70e415c4b51c01000000b7feaafcfcbbbc2795010000000000000700000000000000"
                ]
            ]),
        ]
    );
}
