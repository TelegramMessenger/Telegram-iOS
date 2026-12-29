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

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn linked_channel(id: i64, title: &str, community: i64) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | 1 << 8),
            int(1 << 20),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
            long(community),
        ],
    )
}

fn community(id: i64, title: &str, collapsed: bool) -> Vec<u8> {
    tl(
        0x65efe954,
        &[
            int(1 << 13),
            int((collapsed as i32) << 20),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn private(id: i32, from: i64, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(0),
            int(id),
            peer_user(from),
            peer_user(from),
            int(1500),
            text(body),
        ],
    )
}

fn answering(id: i32, from: i64, body: &str, target: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 3),
            int(0),
            int(id),
            peer_user(from),
            peer_user(from),
            tl(0xddb5ab75, &[int(1 << 4), int(target)]),
            int(1500),
            text(body),
        ],
    )
}

fn reportable(id: i32, from: i64, body: &str, until: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(1 << 5),
            int(id),
            peer_user(from),
            peer_user(from),
            int(1500),
            text(body),
            int(until),
        ],
    )
}

fn with_media(id: i32, from: i64, media: Vec<u8>) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 9),
            int(0),
            int(id),
            peer_user(from),
            peer_user(from),
            int(1500),
            text(""),
            media,
        ],
    )
}

fn post(id: i32, channel: i64, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 14),
            int(0),
            int(id),
            peer_channel(channel),
            int(1500),
            text(body),
        ],
    )
}

fn photo(id: i64, sizes: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0xfb197a65,
        &[
            int(0),
            long(id),
            long(5),
            text(""),
            int(1000),
            list(sizes),
            int(2),
        ],
    )
}

fn cached_size() -> Vec<u8> {
    tl(0x021e1ad6, &[text("x"), int(10), int(10), vec![3, 1, 2, 3]])
}

fn photo_media(id: i64) -> Vec<u8> {
    tl(0xe216eb63, &[int(1), photo(id, &[cached_size()])])
}

fn story_media(peer: i64, id: i32, caption: &str) -> Vec<u8> {
    let story = tl(
        0x53a1f8f1,
        &[
            int(1),
            int(id),
            int(1400),
            int(2_100_000_000),
            text(caption),
            photo_media(901),
        ],
    );
    tl(0x68cb6283, &[int(1), peer_user(peer), int(id), story])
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
            int(id),
            int(id),
            int(id),
            int(0),
            int(0),
            int(0),
            int(0),
            peer_user(1001),
            tl(0x99622c0c, &[int(0)]),
        ],
    )
}

fn new_message(message: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x1f2b0afd, &[message, int(pts), int(1)])
}

fn service_notice(date: i32, body: &str) -> Vec<u8> {
    tl(
        0xebe46819,
        &[
            int(1 << 1),
            int(date),
            text("notice"),
            text(body),
            tl(0x3ded6320, &[]),
            list(&[]),
        ],
    )
}

fn encrypted(chat: i32) -> Vec<u8> {
    let mut bytes = vec![8, 1, 2, 3, 4, 5, 6, 7, 8];
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    tl(
        0xed18c118,
        &[long(77), int(chat), int(1600), bytes, tl(0xc21f497e, &[])],
    )
}

#[derive(Default)]
struct Difference {
    topics: Option<Vec<Vec<u8>>>,
    messages: Vec<Vec<u8>>,
    encrypted: Vec<Vec<u8>>,
    updates: Vec<Vec<u8>>,
    chats: Vec<Vec<u8>>,
    users: Vec<Vec<u8>>,
    slice: bool,
}

impl Difference {
    fn wire(&self, state: [i32; 4]) -> String {
        let mut parts = vec![int(self.topics.is_some() as i32)];
        if let Some(topics) = &self.topics {
            parts.push(list(topics));
        }
        parts.extend([
            list(&self.messages),
            list(&self.encrypted),
            list(&self.updates),
            list(&self.chats),
            list(&self.users),
            tl(
                0xa56c2a3e,
                &[
                    int(state[0]),
                    int(state[1]),
                    int(state[2]),
                    int(state[3]),
                    int(0),
                ],
            ),
        ]);
        hex(tl(if self.slice { 0x07c52f53 } else { 0xb78fca40 }, &parts))
    }
}

fn seeded() -> Vec<Value> {
    let users = vec![
        user(1000, "Me"),
        user(1001, "Ann"),
        user(777000, "Telegram"),
    ];
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":hexes(&users)}),
        json!({"op":"include","peers":["u:1001","u:777000"]}),
    ]
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_snapshot",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn answer(wire: String) -> Value {
    json!({"op":"answer","wire":wire})
}

#[test]
fn a_difference_stores_its_cached_bytes_stories_reports_topics_and_secret_messages() {
    let chats = vec![channel(401, "Forum", 1 << 8 | 1 << 30)];
    let first = Difference {
        topics: Some(vec![topic(7, 401, "Renamed")]),
        messages: vec![
            with_media(5, 1001, photo_media(900)),
            with_media(6, 1001, story_media(1001, 3, "cap")),
            reportable(7, 1001, "report", 2_100_000_000),
            reportable(8, 1001, "expired", 100),
        ],
        encrypted: vec![encrypted(7)],
        chats: chats.clone(),
        ..Default::default()
    };
    let second = Difference {
        topics: Some(vec![topic(7, 401, "Again")]),
        slice: true,
        chats: chats.clone(),
        ..Default::default()
    };
    let mut setup = seeded();
    setup.extend([
        json!({"op":"peers","chats":hexes(&chats)}),
        json!({"op":"messages","forum":true,"wire":hexes(&[tl(0xf901a47e, &[
            int(1 << 3),
            int(0),
            int(30),
            peer_channel(401),
            tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(7)]),
            int(1400),
            text("seed"),
        ])])}),
        json!({"op":"thread","peer":"c:401","thread":7,"value":[2,1,30,1]}),
        json!({"op":"secretChat","peer":"s:7","regular":"u:1001"}),
    ]);
    let secret = observe(json!([{"kind":"operations","peer":"s:7","tag":1}]));
    let title = observe(json!([{"kind":"thread","peer":"c:401","thread":7}]));
    let results = run(
        json!({}),
        setup,
        vec![
            secret.clone(),
            answer(first.wire([15, 1, 2000, 0])),
            secret,
            observe(json!([
                {"kind":"resource","id":"telegram-cloud-photo-size-2-900-x"},
                {"kind":"story","peer":"u:1001","id":3},
            ])),
            title.clone(),
            answer(second.wire([16, 1, 2100, 0])),
            title,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!([0]),
            json!({
                "applied": {
                    "added": ["u:1001/0/5", "u:1001/0/6", "u:1001/0/7", "u:1001/0/8"],
                    "reportDelivery": ["u:1001/0/7"],
                    "typing": ["u:1001 global u:1001 none"]
                },
                "reads": 1,
                "slice": false
            }),
            json!([1]),
            json!(["010203", "item 3 1400 2100000000 cap image:901"]),
            json!([
                {
                    "author": "u:1001",
                    "closed": false,
                    "color": 7322096,
                    "created": 1200,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 1,
                    "maxKnown": 30,
                    "maxOut": 1,
                    "mute": "unmuted",
                    "owned": false,
                    "title": "Renamed",
                    "unread": 2
                }
            ]),
            json!({"applied": {}, "reads": 1, "slice": true}),
            json!([
                {
                    "author": "u:1001",
                    "closed": false,
                    "color": 7322096,
                    "created": 1200,
                    "feeRemoved": false,
                    "hidden": false,
                    "icon": null,
                    "marked": false,
                    "maxIn": 1,
                    "maxKnown": 30,
                    "maxOut": 1,
                    "mute": "unmuted",
                    "owned": false,
                    "title": "Again",
                    "unread": 2
                }
            ]),
        ]
    );
}

#[test]
fn service_notices_of_a_difference_are_added_once_and_stored_replies_are_not_refetched() {
    let notices = Difference {
        updates: vec![
            service_notice(1600, "first"),
            service_notice(1700, "second"),
        ],
        ..Default::default()
    };
    let replies = Difference {
        updates: vec![new_message(answering(9, 1001, "reply", 3), 11)],
        slice: true,
        ..Default::default()
    };
    let mut setup = seeded();
    setup.push(json!({"op":"messages","wire":hexes(&[private(3, 1001, "asked")])}));
    let stored = observe(json!([{"kind":"messages","peer":"u:777000"}]));
    let results = run(
        json!({}),
        setup,
        vec![
            answer(notices.wire([10, 0, 1800, 0])),
            stored.clone(),
            answer(notices.wire([10, 0, 1900, 0])),
            stored,
            answer(replies.wire([11, 0, 2000, 0])),
            observe(json!([
                {"kind":"messages","peer":"u:1001"},
                {"kind":"payloads","method":"messages.getMessages"},
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "applied": {"typing": ["u:777000 global u:777000 none"]},
                "reads": 1,
                "slice": false
            }),
            json!([
                [
                    {
                        "author": "u:777000",
                        "date": 1600,
                        "flags": 4,
                        "id": "1/1",
                        "text": "first"
                    },
                    {
                        "author": "u:777000",
                        "date": 1700,
                        "flags": 4,
                        "id": "1/2",
                        "text": "second"
                    }
                ]
            ]),
            json!({"applied": {}, "reads": 1, "slice": false}),
            json!([
                [
                    {
                        "author": "u:777000",
                        "date": 1600,
                        "flags": 4,
                        "id": "1/1",
                        "text": "first"
                    },
                    {
                        "author": "u:777000",
                        "date": 1700,
                        "flags": 4,
                        "id": "1/2",
                        "text": "second"
                    }
                ]
            ]),
            json!({
                "applied": {"added": ["u:1001/0/9"], "typing": ["u:1001 global u:1001 none"]},
                "reads": 1,
                "slice": true
            }),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/3",
                        "text": "asked"
                    },
                    {
                        "attrs": ["reply:u:1001/0/3", "entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/9",
                        "text": "reply"
                    }
                ],
                []
            ]),
        ]
    );
}

#[test]
fn members_without_history_are_polled_and_hidden_chats_keep_their_stored_settings() {
    let chats = vec![
        channel(400, "Quiet", 1 << 5),
        channel(405, "Left", 1 << 5 | 1 << 2),
        linked_channel(406, "Hidden", 407),
        community(407, "Circle", true),
    ];
    let difference = Difference {
        messages: vec![
            post(12, 405, "left"),
            post(13, 406, "hidden"),
            private(14, 1001, "known"),
        ],
        chats: chats.clone(),
        ..Default::default()
    };
    let mut setup = seeded();
    setup.extend([
        json!({"op":"peers","chats":hexes(&chats)}),
        json!({"op":"notifySettings","peers":["c:405","c:406"]}),
        json!({"op":"messages","wire":hexes(&[post(2, 406, "before")])}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"readState","peer":"u:1001","value":[13,13,13,0,0]}),
    ]);
    let dialog = tl(
        0xfc89f7f3,
        &[
            int(1),
            peer_channel(400),
            int(21),
            int(20),
            int(19),
            int(1),
            int(0),
            int(0),
            int(0),
            tl(0x99622c0c, &[int(0)]),
            int(150),
        ],
    );
    let dialogs = hex(tl(
        0xa749f3e5,
        &[
            int(0),
            list(&[dialog]),
            list(&[post(21, 400, "reset top")]),
            list(&[]),
            list(&[]),
            tl(0xa56c2a3e, &[int(17), int(0), int(2500), int(0), int(0)]),
        ],
    ));
    let results = run(
        json!({"messages.getPeerDialogs":[dialogs]}),
        setup,
        vec![
            answer(difference.wire([17, 0, 2500, 0])),
            observe(json!([
                {"kind":"payloads","method":"messages.getPeerDialogs"},
                {"kind":"messages","peer":"c:400"},
                {"kind":"channelState","peer":"c:400"},
                {"kind":"holes","peer":"c:400"},
                {"kind":"messages","peer":"c:405"},
                {"kind":"messages","peer":"c:406"},
                {"kind":"inclusion","peer":"c:406"},
                {"kind":"readState","peer":"u:1001"},
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "applied": {
                    "added": ["c:400/0/21", "u:1001/0/14"],
                    "typing": [
                        "c:400 global c:400 none",
                        "c:400 thread(1) c:400 none",
                        "u:1001 global u:1001 none"
                    ]
                },
                "reads": 1,
                "slice": false
            }),
            json!([
                ["fdbc70e415c4b51c01000000b7feaafcfcbbbc2790010000000000000700000000000000"],
                [
                    {
                        "attrs": ["entities:", "pts:150"],
                        "author": "c:400",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/21",
                        "text": "reset top",
                        "thread": 1
                    }
                ],
                [150, 150, 21],
                [[1, 20]],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "c:405",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/12",
                        "text": "left",
                        "thread": 1
                    }
                ],
                [
                    {
                        "attrs": ["entities:"],
                        "author": "c:406",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/2",
                        "text": "before",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:"],
                        "author": "c:406",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/13",
                        "text": "hidden",
                        "thread": 1
                    }
                ],
                "none",
                [[0, 13, 13, 13, 1, false]]
            ]),
        ]
    );
}
