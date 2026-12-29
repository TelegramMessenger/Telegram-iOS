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

fn data(value: &[u8]) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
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

fn online_user(id: i64, name: &str, expires: i32) -> Vec<u8> {
    tl(
        0xb1b8cc83,
        &[
            int(3 | 1 << 6),
            int(0),
            long(id),
            long(9),
            text(name),
            tl(0xedb93949, &[int(expires)]),
        ],
    )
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

fn photo_media(id: i64) -> Vec<u8> {
    let size = tl(0x021e1ad6, &[text("x"), int(10), int(10), data(&[1, 2, 3])]);
    let photo = tl(
        0xfb197a65,
        &[
            int(0),
            long(id),
            long(4),
            text(""),
            int(1000),
            list(&[size]),
            int(2),
        ],
    );
    tl(0xe216eb63, &[int(1), photo])
}

fn story_media(user: i64, id: i32, inline: Option<i64>) -> Vec<u8> {
    let mut parts = vec![int(inline.is_some() as i32), peer_user(user), int(id)];
    parts.extend(inline.map(|photo| story(id, photo)));
    tl(0x68cb6283, &parts)
}

fn story(id: i32, photo: i64) -> Vec<u8> {
    tl(
        0x53a1f8f1,
        &[
            int(0),
            int(id),
            int(1300),
            int(2_000_000_000),
            photo_media(photo),
        ],
    )
}

fn stories(items: &[Vec<u8>]) -> String {
    hex(tl(
        0x63c3dd0a,
        &[
            int(0),
            int(items.len() as i32),
            list(items),
            list(&[]),
            list(&[]),
        ],
    ))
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
        "linked-sync_replay_recovery",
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

#[test]
fn a_recovered_channel_difference_carries_its_media_stories_members_and_presences() {
    let mut setup = seeded(401);
    setup.push(
        json!({"op":"messages","wire":[hex(message(1, peer_channel(401), "old", None, None))]}),
    );
    setup.push(json!({"op":"slowMode","peer":"c:401","timeout":30}));
    let peer = || peer_channel(401);
    let difference = hex(tl(
        0xd29de13d,
        &[
            int(1),
            int(150),
            list(&[
                message(2, peer(), "photo", Some(photo_media(91)), None),
                message(
                    3,
                    peer(),
                    "story",
                    Some(story_media(1001, 7, Some(92))),
                    None,
                ),
                message(4, peer(), "mention", Some(story_media(1002, 8, None)), None),
            ]),
            list(&[
                tl(
                    0x1b3f4df7,
                    &[
                        message(1, peer(), "edited", Some(photo_media(93)), None),
                        int(140),
                        int(1),
                    ],
                ),
                tl(
                    0x1b3f4df7,
                    &[
                        message(
                            2,
                            peer(),
                            "with story",
                            Some(story_media(1001, 9, Some(94))),
                            None,
                        ),
                        int(141),
                        int(1),
                    ],
                ),
                tl(0xb23fc698, &[long(401), int(1)]),
            ]),
            list(&[channel(401, "Group", 1 << 8, Some(25))]),
            list(&[
                online_user(1003, "Cy", 2_000_000_000),
                tl(0xd3bc4b7a, &[long(1004)]),
            ]),
        ],
    ));
    let fetched = stories(&[story(8, 95)]);
    let results = run(
        json!({
            "updates.getChannelDifference":[difference],
            "stories.getStoriesByID":[fetched],
        }),
        setup,
        vec![
            push(&[channel_too_long(401, 150)]),
            observe(json!([
                query("messages", "c:401"),
                {"kind":"story","peer":"u:1001","id":7},
                {"kind":"story","peer":"u:1001","id":9},
                {"kind":"story","peer":"u:1002","id":8},
                query("memberCount", "c:401"),
                query("cached", "c:401"),
                query("presence", "u:1003"),
                query("channelState", "c:401"),
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:401/0/2", "c:401/0/3", "c:401/0/4"],
                "typing": ["c:401 global u:1001 none", "c:401 thread(1) u:1001 none"]
            }),
            json!([
                [
                    {
                        "attrs": ["entities:", "pts:150"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/2",
                        "media": ["TelegramMediaStory"],
                        "text": "with story",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:150"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/3",
                        "media": ["TelegramMediaStory"],
                        "text": "story",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:150"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/4",
                        "media": ["TelegramMediaStory"],
                        "text": "mention",
                        "thread": 1
                    }
                ],
                "item 7 1300 2000000000  image:92",
                "item 9 1300 2000000000  image:94",
                "item 8 1300 2000000000  image:95",
                25,
                {
                    "autoremove": "unknown",
                    "bots": [],
                    "call": null,
                    "channel": true,
                    "migration": null,
                    "minAvailable": "c:401/0/1",
                    "requests": null,
                    "slowUntil": null,
                    "status": null,
                    "theme": null
                },
                "present(until: 2000000000) activity=0",
                [150, null, 4]
            ]),
        ]
    );
}

#[test]
fn a_recovered_too_long_answer_carries_its_media_and_stories() {
    let peer = || peer_channel(402);
    let dialog = tl(
        0xfc89f7f3,
        &[
            int(1),
            peer_channel(402),
            int(20),
            int(0),
            int(0),
            int(2),
            int(0),
            int(0),
            int(0),
            tl(0x99622c0c, &[int(0)]),
            int(300),
        ],
    );
    let too_long = hex(tl(
        0x15b37781,
        &[
            int(1 | 1 << 1),
            int(3),
            dialog,
            list(&[
                message(18, peer(), "photo", Some(photo_media(96)), None),
                message(
                    19,
                    peer(),
                    "story",
                    Some(story_media(1001, 7, Some(97))),
                    None,
                ),
                message(
                    20,
                    peer(),
                    "mention",
                    Some(story_media(1002, 8, None)),
                    None,
                ),
            ]),
            list(&[channel(402, "Group", 1 << 8, Some(9))]),
            list(&[]),
        ],
    ));
    let results = run(
        json!({
            "updates.getChannelDifference":[too_long],
            "stories.getStoriesByID":[stories(&[story(8, 98)])],
        }),
        seeded(402),
        vec![
            push(&[channel_too_long(402, 300)]),
            observe(json!([
                query("messages", "c:402"),
                {"kind":"story","peer":"u:1001","id":7},
                {"kind":"story","peer":"u:1002","id":8},
                query("holes", "c:402"),
                query("channelState", "c:402"),
                query("memberCount", "c:402"),
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:402/0/20"],
                "typing": ["c:402 global u:1001 none", "c:402 thread(1) u:1001 none"]
            }),
            json!([
                [
                    {
                        "attrs": ["entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/18",
                        "media": ["image:96"],
                        "tags": 257,
                        "text": "photo",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/19",
                        "media": ["TelegramMediaStory"],
                        "text": "story",
                        "thread": 1
                    },
                    {
                        "attrs": ["entities:", "pts:300"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/20",
                        "media": ["TelegramMediaStory"],
                        "text": "mention",
                        "thread": 1
                    }
                ],
                "item 7 1300 2000000000  image:97",
                "item 8 1300 2000000000  image:98",
                [[1, 19]],
                [300, 300, 20],
                9
            ]),
        ]
    );
}
