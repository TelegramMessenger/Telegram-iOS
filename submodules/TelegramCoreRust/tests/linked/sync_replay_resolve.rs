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

fn news() -> Vec<u8> {
    channel(400, "News", 1 << 5, 0)
}

fn forum() -> Vec<u8> {
    channel(401, "Forum", 1 << 8 | 1 << 30, 0)
}

fn msg(id: i32, from: i64, peer: Vec<u8>, body: &str, fields: &[(i32, Vec<u8>)]) -> Vec<u8> {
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
    let order = [9, 7, 20];
    after.sort_by_key(|(bit, _)| order.iter().position(|item| item == bit).unwrap());
    let mut parts = vec![
        int(flags),
        int(0),
        int(id),
        peer_user(from),
        peer,
        saved,
        reply,
    ];
    parts.push(int(1500));
    parts.push(text(body));
    parts.extend(after.into_iter().map(|(_, value)| value));
    tl(0xf901a47e, &parts)
}

fn reply_to(id: i32) -> (i32, Vec<u8>) {
    (3, tl(0xddb5ab75, &[int(1 << 4), int(id)]))
}

fn topic_reply(topic: i32) -> (i32, Vec<u8>) {
    (3, tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(topic)]))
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

fn new_message(wire: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x1f2b0afd, &[wire, int(pts), int(1)])
}

fn new_channel_message(wire: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x62ba04d9, &[wire, int(pts), int(1)])
}

fn store(wire: &[Vec<u8>], forum: bool) -> Value {
    json!({"op":"messages","forum":forum,"wire":hexes(wire)})
}

fn seed(users: &[Vec<u8>], chats: &[Vec<u8>], include: &[&str], channels: &[i64]) -> Vec<Value> {
    let mut steps = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":hexes(users),"chats":hexes(chats)}),
        json!({"op":"include","peers":include}),
    ];
    for id in channels {
        steps.push(json!({"op":"channelState","peer":format!("c:{id}"),"pts":1}));
    }
    steps
}

fn input_peer_user(id: i64) -> Vec<u8> {
    tl(0xdde8a54c, &[long(id), long(9)])
}

fn input_peer_channel(id: i64) -> Vec<u8> {
    tl(0x27bcbbfc, &[long(id), long(7)])
}

fn input_channel(id: i64) -> Vec<u8> {
    tl(0xf35aec28, &[long(id), long(7)])
}

fn get_messages_for_reply(id: i32) -> String {
    hex(tl(0x63c66506, &[list(&[tl(0xbad88395, &[int(id)])])]))
}

fn get_channel_messages_for_reply(channel: i64, id: i32) -> String {
    hex(tl(
        0xad8c9a23,
        &[input_channel(channel), list(&[tl(0xbad88395, &[int(id)])])],
    ))
}

fn get_topics(peer: Vec<u8>, ids: &[i32]) -> String {
    hex(tl(0xaf0a4a08, &[peer, ints(ids)]))
}

fn channel_messages(items: &[Vec<u8>]) -> String {
    hex(tl(
        0xc776ba4e,
        &[
            int(0),
            int(2),
            int(items.len() as i32),
            list(items),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn notify(mute_until: Option<i32>) -> Vec<u8> {
    let mut parts = vec![int((mute_until.is_some() as i32) << 2)];
    parts.extend(mute_until.map(int));
    tl(0x99622c0c, &parts)
}

fn topic(flags: i32, id: i32, channel: i64, title: &str) -> Vec<u8> {
    tl(
        0xfcdad815,
        &[
            int(flags),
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
            notify(None),
        ],
    )
}

fn forum_topics(topics: &[Vec<u8>], items: &[Vec<u8>]) -> String {
    hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(topics.len() as i32),
            list(topics),
            list(items),
            list(&[]),
            list(&[]),
            int(5),
        ],
    ))
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_resolve",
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

fn thread(peer: &str, id: i64) -> Value {
    json!({"kind":"thread","peer":peer,"thread":id})
}

fn stored(id: i32, author: i64, body: &str, attrs: &[&str]) -> Value {
    json!({"id":format!("0/{id}"),"author":format!("u:{author}"),"date":1500,"flags":68,"text":body,"attrs":attrs})
}

fn threaded(id: i32, author: i64, body: &str, thread: i64, attrs: &[&str]) -> Value {
    let mut value = stored(id, author, body, attrs);
    value["thread"] = json!(thread);
    value
}

fn added(ids: &[&str], typing: &[&str]) -> Value {
    json!({"added":ids,"typing":typing})
}

#[test]
fn reply_targets_are_fetched_from_the_peer_and_retried_after_transient_errors() {
    let user_chat = || vec![user(1000, "Me"), user(1001, "Ann")];
    let mut setup = seed(&user_chat(), &[news()], &["u:1001", "c:400"], &[400]);
    setup.push(store(&[msg(20, 1001, peer_user(1001), "kept", &[])], false));
    let target = msg(40, 1001, peer_user(1001), "target", &[]);
    let with_peers = |items: &[Vec<u8>], chats: &[Vec<u8>], users: &[Vec<u8>]| {
        hex(tl(
            0x1d73e7ea,
            &[list(items), list(&[]), list(chats), list(users)],
        ))
    };
    let channel_target = msg(30, 1001, peer_channel(400), "post", &[]);
    let results = run(
        json!({
            "messages.getMessages":[
                {"error":"INTERNAL","code":500},
                with_peers(&[target], &[channel(407, "Cited", 1 << 5, 0)], &[user(1002, "Bob")])
            ],
            "channels.getMessages":[channel_messages(&[channel_target])]
        }),
        setup,
        vec![
            push(&[
                new_message(msg(50, 1001, peer_user(1001), "reply", &[reply_to(40)]), 11),
                new_message(msg(51, 1001, peer_user(1001), "known", &[reply_to(20)]), 12),
                new_channel_message(
                    msg(60, 1001, peer_channel(400), "answer", &[reply_to(30)]),
                    2,
                ),
            ]),
            observe(json!([
                payloads("messages.getMessages"),
                payloads("channels.getMessages"),
                query("messages", "u:1001"),
                query("messages", "c:400"),
                query("holes", "u:1001"),
                {"kind":"state"},
                query("peer", "u:1002"),
                query("peer", "c:407")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            added(
                &["c:400/0/60", "u:1001/0/50", "u:1001/0/51"],
                &[
                    "c:400 global u:1001 none",
                    "c:400 thread(30) u:1001 none",
                    "u:1001 global u:1001 none"
                ]
            ),
            json!([
                [get_messages_for_reply(50), get_messages_for_reply(50)],
                [get_channel_messages_for_reply(400, 60)],
                [
                    stored(20, 1001, "kept", &["entities:"]),
                    stored(40, 1001, "target", &["entities:"]),
                    stored(50, 1001, "reply", &["reply:u:1001/0/40", "entities:"]),
                    stored(51, 1001, "known", &["reply:u:1001/0/20", "entities:"])
                ],
                [
                    threaded(30, 1001, "post", 1, &["entities:"]),
                    threaded(
                        60,
                        1001,
                        "answer",
                        30,
                        &["reply:c:400/0/30", "entities:", "pts:2"]
                    )
                ],
                [[1, 49]],
                [12, 0, 1000, 0],
                {"title":"Bob","phone":null,"usernames":[],"emoji":null,"premium":false},
                {"title":"Cited","banned":null,"participation":"member"}
            ])
        ]
    );
}

#[test]
fn definite_and_empty_answers_end_reply_target_requests() {
    let users = vec![
        user(1000, "Me"),
        user(1001, "Ann"),
        user(1002, "Bob"),
        user(1003, "Cy"),
    ];
    let setup = seed(
        &users,
        &[news()],
        &["u:1001", "u:1002", "u:1003", "c:400"],
        &[400],
    );
    let slice = hex(tl(
        0x5f206716,
        &[
            int(0),
            int(1),
            list(&[msg(41, 1002, peer_user(1002), "sliced", &[])]),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ));
    let not_modified = hex(tl(0x74535f21, &[int(0)]));
    let results = run(
        json!({
            "messages.getMessages":[not_modified, slice],
            "channels.getMessages":[{"error":"CHANNEL_PRIVATE"}]
        }),
        setup,
        vec![
            push(&[new_message(
                msg(50, 1001, peer_user(1001), "one", &[reply_to(40)]),
                11,
            )]),
            push(&[new_message(
                msg(51, 1002, peer_user(1002), "two", &[reply_to(41)]),
                12,
            )]),
            push(&[new_channel_message(
                msg(60, 1001, peer_channel(400), "three", &[reply_to(30)]),
                2,
            )]),
            observe(json!([
                payloads("messages.getMessages"),
                payloads("channels.getMessages"),
                query("messages", "u:1001"),
                query("messages", "u:1002"),
                query("messages", "c:400")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            added(&["u:1001/0/50"], &["u:1001 global u:1001 none"]),
            added(&["u:1002/0/51"], &["u:1002 global u:1002 none"]),
            added(
                &["c:400/0/60"],
                &["c:400 global u:1001 none", "c:400 thread(30) u:1001 none"]
            ),
            json!([
                [get_messages_for_reply(50), get_messages_for_reply(51)],
                [get_channel_messages_for_reply(400, 60)],
                [stored(50, 1001, "one", &["reply:u:1001/0/40", "entities:"])],
                [
                    stored(41, 1002, "sliced", &["entities:"]),
                    stored(51, 1002, "two", &["reply:u:1002/0/41", "entities:"])
                ],
                [threaded(
                    60,
                    1001,
                    "three",
                    30,
                    &["reply:c:400/0/30", "entities:", "pts:2"]
                )]
            ])
        ]
    );
}

#[test]
fn unknown_topics_of_forums_and_bots_are_fetched_and_failures_are_queued() {
    let bot = tl(
        0xb1b8cc83,
        &[
            int(3 | 1 << 14),
            int(1 << 16),
            long(1003),
            long(9),
            text("Bot"),
            int(1),
        ],
    );
    let users = vec![user(1000, "Me"), user(1001, "Ann"), bot];
    let hashless = tl(
        0x7ad15240,
        &[
            int(1 << 8 | 1 << 30),
            int(0),
            long(406),
            text("Hashless"),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    );
    let mut setup = seed(
        &users,
        &[forum(), hashless],
        &["u:1003", "c:401", "c:406"],
        &[401, 406],
    );
    setup.push(store(
        &[
            msg(7, 1001, peer_channel(401), "root", &[]),
            msg(11, 1001, peer_channel(401), "root", &[]),
            msg(13, 1001, peer_channel(401), "root", &[]),
        ],
        true,
    ));
    setup.push(store(&[msg(9, 1003, peer_user(1003), "root", &[])], false));
    let seven = || {
        forum_topics(
            &[topic(1 << 1, 7, 401, "Seven")],
            &[msg(37, 1001, peer_channel(401), "top", &[topic_reply(7)])],
        )
    };
    let nine = || forum_topics(&[tl(0x023f109b, &[int(9)])], &[]);
    let results = run(
        json!({
            "messages.getForumTopicsByID":[
                seven(), seven(),
                nine(), nine(),
                {"error":"TOPIC_BROKEN"}, {"error":"TOPIC_BROKEN"}
            ]
        }),
        setup,
        vec![
            push(&[new_channel_message(
                msg(60, 1001, peer_channel(401), "in seven", &[topic_reply(7)]),
                2,
            )]),
            push(&[new_message(
                msg(61, 1003, peer_user(1003), "in nine", &[topic_reply(9)]),
                11,
            )]),
            push(&[new_channel_message(
                msg(62, 1001, peer_channel(401), "in eleven", &[topic_reply(11)]),
                3,
            )]),
            push(&[new_channel_message(
                msg(63, 1001, peer_channel(401), "again", &[topic_reply(7)]),
                4,
            )]),
            push(&[new_channel_message(
                msg(64, 1001, peer_channel(406), "unaskable", &[topic_reply(3)]),
                2,
            )]),
            observe(json!([
                payloads("messages.getForumTopicsByID"),
                thread("c:401", 7),
                thread("u:1003", 9),
                thread("c:401", 11),
                {"kind":"pendingTopics"},
                query("messages", "c:401"),
                query("messages", "u:1003")
            ])),
        ],
    );
    let in_forum = |id: i32, thread: i32| {
        added(
            &[&format!("c:401/0/{id}")],
            &[
                "c:401 global u:1001 none",
                &format!("c:401 thread({thread}) u:1001 none"),
            ],
        )
    };
    let seven_payload = || get_topics(input_peer_channel(401), &[7]);
    let nine_payload = || get_topics(input_peer_user(1003), &[9]);
    let eleven_payload = || get_topics(input_peer_channel(401), &[11]);
    assert_eq!(
        results,
        vec![
            in_forum(60, 7),
            added(
                &["u:1003/0/61"],
                &["u:1003 global u:1003 none", "u:1003 thread(9) u:1003 none"]
            ),
            in_forum(62, 11),
            in_forum(63, 7),
            added(
                &["c:406/0/64"],
                &["c:406 global u:1001 none", "c:406 thread(3) u:1001 none"]
            ),
            json!([
                [
                    seven_payload(),
                    seven_payload(),
                    nine_payload(),
                    nine_payload(),
                    eleven_payload(),
                    eleven_payload()
                ],
                {"title":"Seven","icon":null,"color":0x6fb9f0,"created":1200,"author":"u:1001","owned":true,
                    "closed":false,"hidden":false,"mute":"default","feeRemoved":false,"marked":false,
                    "unread":3,"maxIn":27,"maxKnown":63,"maxOut":17},
                null,
                null,
                ["c:401 11 refresh=false"],
                [
                    threaded(7, 1001, "root", 1, &["entities:"]),
                    threaded(11, 1001, "root", 1, &["entities:"]),
                    threaded(13, 1001, "root", 1, &["entities:"]),
                    threaded(37, 1001, "top", 7, &["reply:c:401/0/7", "entities:"]),
                    threaded(60, 1001, "in seven", 7, &["reply:c:401/0/7", "entities:", "pts:2"]),
                    threaded(62, 1001, "in eleven", 11, &["reply:c:401/0/11", "entities:", "pts:3"]),
                    threaded(63, 1001, "again", 7, &["reply:c:401/0/7", "entities:", "pts:4"])
                ],
                [
                    stored(9, 1003, "root", &["entities:"]),
                    threaded(61, 1003, "in nine", 9, &["reply:u:1003/0/9", "entities:"])
                ]
            ])
        ]
    );
}
