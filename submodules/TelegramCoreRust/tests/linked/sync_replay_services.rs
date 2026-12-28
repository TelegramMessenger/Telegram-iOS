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

fn longs(values: &[i64]) -> Vec<u8> {
    list(&values.iter().map(|value| long(*value)).collect::<Vec<_>>())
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

const LIVE: i32 = 2_000_000_000;

fn msg(flags: i32, id: i32, from: i64, peer: Vec<u8>, fields: &[(i32, Vec<u8>)]) -> Vec<u8> {
    let mut flags = flags | 1 << 8;
    let mut before = Vec::new();
    let mut after = Vec::new();
    let mut body = "hi".to_string();
    let mut date = int(1500);
    for (bit, value) in fields {
        match *bit {
            -1 => body = String::from_utf8(value.clone()).unwrap(),
            -2 => date = value.clone(),
            3 => {
                flags |= 1 << 3;
                before.push(value.clone());
            }
            _ => {
                flags |= 1 << bit;
                after.push((*bit, value.clone()));
            }
        }
    }
    let order = [9, 6, 7, 10, 23, 15, 16, 17, 20];
    after.sort_by_key(|(bit, _)| order.iter().position(|item| item == bit).unwrap());
    let mut parts = vec![int(flags), int(0), int(id), peer_user(from), peer];
    parts.extend(before);
    parts.push(date);
    parts.push(text(&body));
    parts.extend(after.into_iter().map(|(_, value)| value));
    tl(0xf901a47e, &parts)
}

fn service(id: i32, from: i64, peer: Vec<u8>, action: Vec<u8>) -> Vec<u8> {
    tl(
        0x7a800e0a,
        &[
            int(1 << 8),
            int(id),
            peer_user(from),
            peer,
            int(1500),
            action,
        ],
    )
}

fn body_text(value: &str) -> (i32, Vec<u8>) {
    (-1, value.as_bytes().to_vec())
}

fn topic_reply(topic: i32) -> (i32, Vec<u8>) {
    (3, tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(topic)]))
}

fn media(value: Vec<u8>) -> (i32, Vec<u8>) {
    (9, value)
}

fn updates_at(date: i32, items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(date), int(0)],
    ))
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[updates_at(2000, items)]})
}

fn push_live(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[updates_at(LIVE, items)]})
}

fn new_message(wire: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x1f2b0afd, &[wire, int(pts), int(1)])
}

fn new_channel_message(wire: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x62ba04d9, &[wire, int(pts), int(1)])
}

fn store(wire: &[Vec<u8>], forum: bool) -> Value {
    json!({"op":"messages","forum":forum,"wire":wire.iter().map(|item| hex(item.clone())).collect::<Vec<_>>()})
}

fn seeded() -> Vec<Value> {
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[
            hex(user(1000, "Me")),
            hex(user(1001, "Ann")),
            hex(user(1002, "Bob")),
        ],"chats":[
            hex(chat(300, "Room")),
            hex(channel(400, "News", 1 << 5)),
            hex(channel(401, "Forum", 1 << 8 | 1 << 22 | 1 << 30)),
        ]}),
        json!({"op":"include","peers":["u:1000","u:1001","u:1002","g:300","c:400","c:401"]}),
        json!({"op":"channelState","peer":"c:400","pts":1}),
        json!({"op":"channelState","peer":"c:401","pts":1}),
    ]
}

fn chat(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x41cbf256,
        &[
            int(0),
            long(id),
            text(title),
            tl(0x37c1011c, &[]),
            int(2),
            int(100),
            int(1),
        ],
    )
}

fn document(id: i64, attributes: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0x8fd4c4d8,
        &[
            int(0),
            long(id),
            long(3),
            text("ref"),
            int(100),
            text("video/mp4"),
            long(64),
            int(2),
            list(attributes),
        ],
    )
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_services", &[json!({"steps":all_steps})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn query(kind: &str, peer: &str) -> Value {
    json!({"kind":kind,"peer":peer})
}

#[test]
fn service_actions_and_sent_media_update_cached_data_and_recents() {
    let theme = |value: &str| tl(0xb91bbd3a, &[tl(0xc3dffc04, &[text(value)])]);
    let wallpaper = tl(0x5060a3f4, &[int(0), tl(0xe0804116, &[long(31), int(0)])]);
    let protect = |on: bool| {
        tl(
            0xbf7d6572,
            &[
                tl(0xbc799737, &[]),
                tl(if on { 0x997275b5 } else { 0xbc799737 }, &[]),
            ],
        )
    };
    let sticker = |id: i64| {
        let attribute = tl(
            0x6319d612,
            &[int(0), text("s"), tl(0x9de7a269, &[long(5), long(6)])],
        );
        media(tl(0x52d8ccd9, &[int(1), document(id, &[attribute])]))
    };
    let gif = |id: i64| {
        media(tl(
            0x52d8ccd9,
            &[int(1), document(id, &[tl(0x11b58939, &[])])],
        ))
    };
    let out = 1 << 1;
    let guest = {
        let parts = [
            int(1 << 8),
            int(1 << 19),
            int(90),
            peer_user(1002),
            peer_channel(401),
            peer_user(1000),
            int(1500),
            text("guest"),
        ];
        tl(0xf901a47e, &parts)
    };
    let create = tl(0x0d999256, &[int(0), text("Fresh"), int(5)]);
    let rename = tl(0xc0944820, &[int(1), text("Edited")]);
    let migrate_to = tl(0xe1037f92, &[long(401)]);
    let migrate_from = tl(0xea3948e9, &[text("Room"), long(300)]);
    let group_create = tl(0xbd47cbad, &[text("Room"), longs(&[1001])]);
    let topic_service = |id: i32, action: Vec<u8>| {
        tl(
            0x7a800e0a,
            &[
                int(1 << 8 | 1 << 3),
                int(id),
                peer_user(1001),
                peer_channel(401),
                tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(5)]),
                int(1500),
                action,
            ],
        )
    };
    let mut setup = seeded();
    setup.push(json!({"op":"slowMode","peer":"c:401","timeout":30}));
    setup.push(store(
        &[
            msg(0, 4, 1001, peer_channel(401), &[]),
            msg(0, 5, 1001, peer_channel(401), &[topic_reply(5)]),
        ],
        true,
    ));
    setup.push(json!({"op":"thread","peer":"c:401","thread":1,"value":[0,0,0,0]}));
    setup.push(json!({"op":"thread","peer":"c:401","thread":5,"value":[0,0,0,0]}));
    let cached = observe(json!([
        query("cached", "u:1001"),
        query("cached", "c:400"),
        query("cached", "c:401"),
        query("cached", "g:300"),
    ]));
    let recents = observe(json!([
        {"kind":"items","collection":0},
        {"kind":"items","collection":1},
        {"kind":"items","collection":3},
        {"kind":"thread","peer":"c:401","thread":5},
    ]));
    let results = run(
        setup,
        vec![
            push(&[
                new_message(service(11, 1001, peer_user(1001), theme("t")), 11),
                new_message(service(12, 1000, peer_user(1001), wallpaper), 12),
                new_message(service(13, 1001, peer_user(1001), protect(true)), 13),
                new_message(msg(out, 14, 1000, peer_user(1001), &[sticker(71)]), 14),
                new_message(msg(out, 15, 1000, peer_user(1002), &[sticker(72)]), 15),
                new_message(msg(out, 16, 1000, peer_user(1002), &[gif(73)]), 16),
                new_message(msg(out, 17, 1000, peer_user(1002), &[sticker(72)]), 17),
                new_message(msg(out, 18, 1000, peer_user(1002), &[gif(73)]), 18),
                new_message(msg(out, 19, 1000, peer_user(1002), &[gif(74)]), 19),
                new_channel_message(service(2, 1001, peer_channel(400), theme("c")), 2),
                new_channel_message(topic_service(6, create), 2),
                new_channel_message(topic_service(7, rename), 3),
                new_channel_message(guest, 4),
                new_channel_message(msg(out, 91, 1000, peer_channel(401), &[topic_reply(5)]), 5),
                new_channel_message(service(92, 1001, peer_channel(401), migrate_from), 6),
                new_message(
                    service(20, 1001, tl(0x36c6019a, &[long(300)]), migrate_to),
                    20,
                ),
                new_message(
                    service(21, 1001, tl(0x36c6019a, &[long(300)]), group_create),
                    21,
                ),
            ]),
            cached.clone(),
            recents.clone(),
            push(&[
                new_message(service(22, 1001, peer_user(1001), protect(false)), 22),
                new_message(service(23, 1001, peer_user(1001), theme("")), 23),
                new_message(msg(out, 24, 1000, peer_user(1001), &[sticker(75)]), 24),
                new_message(
                    service(25, 1001, tl(0x36c6019a, &[long(300)]), theme("g")),
                    25,
                ),
            ]),
            cached,
            recents,
        ],
    );
    let user = |flags: i32, theme: Value| json!({"autoremove":"unknown","blocked":false,"commands":null,"flags":flags,"menu":null,"status":null,"stories":false,"theme":theme,"user":true,"wallpaper":"color(16777215)"});
    let channel = |migration: Value, slow: Value, theme: Value| json!({"autoremove":"unknown","bots":[],"call":null,"channel":true,"migration":migration,"minAvailable":null,"requests":null,"slowUntil":slow,"status":null,"theme":theme});
    let news = channel(Value::Null, Value::Null, json!("emoticon(\"c\")"));
    let forum = channel(json!("g:300/0/20"), json!(1530), Value::Null);
    let thread = json!({"author":"u:1000","closed":false,"color":7,"created":100,"feeRemoved":false,"hidden":false,"icon":null,"marked":false,"maxIn":0,"maxKnown":0,"maxOut":0,"mute":"unmuted","owned":true,"title":"Edited","unread":0});
    let item = |id: u8| format!("05000000{id:02x}00000000000000");
    let bots = json!(["ea03000000000000"]);
    let gifs = json!([item(74), item(73)]);
    assert_eq!(
        results,
        vec![
            json!({
                "added":["c:400/0/2","c:401/0/6","c:401/0/7","c:401/0/90","c:401/0/92","g:300/0/20","g:300/0/21","u:1001/0/11","u:1001/0/12","u:1001/0/13"],
                "typing":["c:400 global u:1001 none","c:400 thread(1) u:1001 none","c:401 global u:1000 none","c:401 global u:1001 none","c:401 global u:1002 none","c:401 thread(1) u:1001 none","c:401 thread(1) u:1002 none","c:401 thread(5) u:1000 none","c:401 thread(5) u:1001 none","g:300 global u:1001 none","u:1001 global u:1000 none","u:1001 global u:1001 none","u:1002 global u:1000 none"]
            }),
            json!([user(512, json!("emoticon(\"t\")")), news, forum, null]),
            json!([[item(72)], gifs, bots, thread]),
            json!({
                "added":["g:300/0/25","u:1001/0/22","u:1001/0/23"],
                "typing":["g:300 global u:1001 none","u:1001 global u:1000 none","u:1001 global u:1001 none"]
            }),
            json!([
                user(0, Value::Null),
                news,
                forum,
                {"autoremove":"unknown","bots":[],"call":null,"group":true,"participants":null,"requests":null,"status":null,"theme":"emoticon(\"g\")","version":null}
            ]),
            json!([[item(75), item(72)], gifs, bots, thread]),
        ]
    );
}

#[test]
fn thread_counters_reply_statistics_and_draft_takeover_follow_new_messages() {
    let replies = tl(0x83d60fc2, &[int(0), int(1), int(1)]);
    let entities_text = |value: &str| tl(0x751f3146, &[text(value), list(&[])]);
    let draft = |id: i64, value: &str| tl(0x3630b85a, &[int(1), long(id), entities_text(value)]);
    let typing = |user: i64, action: Vec<u8>| tl(0x2a17bf5c, &[int(0), long(user), action]);
    let mut setup = seeded();
    setup.push(store(
        &[
            msg(0, 4, 1001, peer_channel(401), &[]),
            msg(
                0,
                5,
                1001,
                peer_channel(401),
                &[topic_reply(5), (23, replies)],
            ),
        ],
        true,
    ));
    setup.push(json!({"op":"thread","peer":"c:401","thread":5,"value":[0,2,5,0]}));
    let reply = |id: i32, pts: i32| {
        new_channel_message(msg(0, id, 1001, peer_channel(401), &[topic_reply(5)]), pts)
    };
    let seen = observe(json!([
        {"kind":"thread","peer":"c:401","thread":5},
        query("messages", "c:401"),
    ]));
    let drafts = observe(json!([
        query("liveDraft", "u:1002"),
        query("messages", "u:1002"),
    ]));
    let results = run(
        setup,
        vec![
            push(&[reply(8, 2), reply(9, 3)]),
            seen.clone(),
            push(&[tl(0xc32d5b12, &[long(401), ints(&[9]), int(4), int(1)])]),
            seen,
            push_live(&[typing(1002, draft(51, "he"))]),
            drafts.clone(),
            push_live(&[new_message(
                msg(
                    0,
                    30,
                    1002,
                    peer_user(1002),
                    &[body_text("hello"), (-2, int(LIVE))],
                ),
                11,
            )]),
            drafts.clone(),
            push_live(&[
                typing(1002, draft(52, "se")),
                new_message(
                    msg(
                        0,
                        31,
                        1002,
                        peer_user(1002),
                        &[body_text("second"), (-2, int(LIVE))],
                    ),
                    12,
                ),
            ]),
            drafts.clone(),
            push_live(&[typing(1002, draft(53, "other"))]),
            push_live(&[
                typing(1002, draft(53, "other!")),
                new_message(
                    msg(
                        1 << 1,
                        32,
                        1000,
                        peer_user(1002),
                        &[body_text("mine"), (-2, int(LIVE))],
                    ),
                    13,
                ),
            ]),
            drafts,
        ],
    );
    let topic = |unread: i32| json!({"author":"u:1000","closed":false,"color":7,"created":100,"feeRemoved":false,"hidden":false,"icon":null,"marked":false,"maxIn":2,"maxKnown":9,"maxOut":0,"mute":"unmuted","owned":true,"title":"Seed","unread":unread});
    let general = json!({"attrs":["entities:"],"author":"u:1001","date":1500,"flags":68,"id":"0/4","text":"hi","thread":1});
    let root = |count: i32| json!({"attrs":["reply:c:401/0/5","entities:",format!("thread:{count}:9:-1")],"author":"u:1001","date":1500,"flags":68,"id":"0/5","text":"hi","thread":5});
    let comment = |id: i32, pts: i32| json!({"attrs":["reply:c:401/0/5","entities:",format!("pts:{pts}")],"author":"u:1001","date":1500,"flags":68,"id":format!("0/{id}"),"text":"hi","thread":5});
    let private = |id: i32, author: &str, flags: i32, body: &str| json!({"attrs":["entities:"],"author":author,"date":LIVE,"flags":flags,"id":format!("0/{id}"),"text":body});
    let hello = private(30, "u:1002", 68, "hello");
    let second = private(31, "u:1002", 68, "second");
    let draft = |id: i64, body: &str| json!({"attrs":[format!("draft:{id}:stop=true:keep=false:stopped=false"),"entities:"],"author":"u:1002","date":LIVE,"id":id,"text":body});
    let arrived = |id: i32| json!({"added":[format!("u:1002/0/{id}")],"typing":["u:1002 global u:1002 none"]});
    assert_eq!(
        results,
        vec![
            json!({
                "added":["c:401/0/8","c:401/0/9"],
                "typing":["c:401 global u:1001 none","c:401 thread(5) u:1001 none"]
            }),
            json!([topic(2), [general, root(3), comment(8, 2), comment(9, 3)]]),
            json!({"deleted":["c:401/0/9"]}),
            json!([topic(2), [general, root(2), comment(8, 2)]]),
            json!({}),
            json!([draft(51, "he"), []]),
            arrived(30),
            json!([null, [hello]]),
            arrived(31),
            json!([draft(52, "se"), [hello, second]]),
            json!({}),
            json!({"typing":["u:1002 global u:1000 none"]}),
            json!([null, [hello, second, private(32, "u:1000", 64, "mine")]]),
        ]
    );
}
