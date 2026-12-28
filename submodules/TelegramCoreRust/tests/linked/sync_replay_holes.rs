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

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn msg(id: i32, out: bool, peer: Vec<u8>, body: &str, reply: Option<Vec<u8>>) -> Vec<u8> {
    let mut flags = 1 << 8 | (out as i32) << 1;
    if reply.is_some() {
        flags |= 1 << 3;
    }
    let mut parts = vec![int(flags), int(0), int(id), peer_user(1001), peer];
    parts.extend(reply);
    parts.push(int(1500));
    parts.push(text(body));
    tl(0xf901a47e, &parts)
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_holes",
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

fn updates(items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(2000), int(0)],
    ))
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[updates(items)]})
}

fn too_long(channel: i64, top: i32, pts: i32, messages: &[Vec<u8>]) -> String {
    let notify = tl(0x99622c0c, &[int(0)]);
    let dialog = tl(
        0xfc89f7f3,
        &[
            int(1),
            peer_channel(channel),
            int(top),
            int(0),
            int(0),
            int(2),
            int(0),
            int(0),
            int(0),
            notify,
            int(pts),
        ],
    );
    hex(tl(
        0x15b37781,
        &[
            int(1 | 1 << 1),
            int(3),
            dialog,
            list(messages),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn holes_of(writes: &str) -> Vec<Value> {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[
            hex(channel(400, "Anchored", 1 << 5)),
            hex(channel(401, "Empty", 1 << 5)),
            hex(channel(402, "Stored", 1 << 5)),
        ]}),
        json!({"op":"include","peers":["c:400","c:401","c:402"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
        json!({"op":"channelState","peer":"c:402","pts":300}),
        json!({"op":"writes","value":writes}),
    ];
    let new_post = tl(
        0x62ba04d9,
        &[
            msg(5, false, peer_channel(400), "five", None),
            int(101),
            int(1),
        ],
    );
    let stored = hex(msg(4, false, peer_channel(402), "four", None));
    let queries = json!([
        query("holes", "c:400"),
        query("anchor", "c:400"),
        query("holes", "c:401"),
        query("anchor", "c:401"),
        query("holes", "c:402"),
        query("anchor", "c:402"),
    ]);
    run(
        json!({"updates.getChannelDifference":[
            too_long(400, 3, 150, &[msg(3, false, peer_channel(400), "three", None)]),
            too_long(401, 10, 250, &[]),
            too_long(402, 10, 350, &[msg(10, false, peer_channel(402), "ten", None)]),
        ]}),
        setup,
        vec![
            push(&[new_post]),
            json!({"op":"messages","wire":[stored]}),
            observe(queries.clone()),
            json!({"op":"poll","peer":"c:400"}),
            json!({"op":"poll","peer":"c:401"}),
            json!({"op":"poll","peer":"c:402"}),
            observe(queries),
        ],
    )
}

#[test]
fn too_long_answers_leave_holes_above_what_was_known_complete() {
    let results = holes_of("swift");
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:400/0/5"],
                "typing": ["c:400 global u:1001 none", "c:400 thread(1) u:1001 none"]
            }),
            json!(null),
            json!([
                [[1, 4]],
                "id(5)",
                [[1, 2147483646]],
                "none",
                [[1, 3]],
                "none"
            ]),
            json!({
                "added": ["c:400/0/3"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:400 global u:1001 none", "c:400 thread(1) u:1001 none"]
            }),
            json!({"poll": "applied", "timeout": 3}),
            json!({
                "added": ["c:402/0/10"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:402 global u:1001 none", "c:402 thread(1) u:1001 none"]
            }),
            json!([
                [[1, 4]],
                "id(5)",
                [[1, 2147483646]],
                "id(10)",
                [[1, 9]],
                "id(10)"
            ]),
        ]
    );
}

#[test]
fn proved_history_writes_leave_the_same_holes() {
    let results = holes_of("lean");
    assert_eq!(
        results,
        vec![
            json!({
                "added": ["c:400/0/5"],
                "typing": ["c:400 global u:1001 none", "c:400 thread(1) u:1001 none"]
            }),
            json!(null),
            json!([
                [[1, 4]],
                "id(5)",
                [[1, 2147483646]],
                "none",
                [[1, 3]],
                "none"
            ]),
            json!({
                "added": ["c:400/0/3"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:400 global u:1001 none", "c:400 thread(1) u:1001 none"]
            }),
            json!({"poll": "applied", "timeout": 3}),
            json!({
                "added": ["c:402/0/10"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:402 global u:1001 none", "c:402 thread(1) u:1001 none"]
            }),
            json!([
                [[1, 4]],
                "id(5)",
                [[1, 2147483646]],
                "id(10)",
                [[1, 9]],
                "id(10)"
            ]),
        ]
    );
}

fn forum_reset(writes: &str) -> Vec<Value> {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[hex(channel(405, "Forum", 1 << 8 | 1 << 30))]}),
        json!({"op":"include","peers":["c:405"]}),
        json!({"op":"channelState","peer":"c:405","pts":100}),
        json!({"op":"messages","forum":true,"wire":[
            hex(msg(2, false, peer_channel(405), "general", None)),
            hex(msg(10, false, peer_channel(405), "nine", Some(tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(9)])))),
        ]}),
        json!({"op":"thread","peer":"c:405","thread":1,"value":[0,2,2,0]}),
        json!({"op":"thread","peer":"c:405","thread":9,"value":[0,8,8,0]}),
        json!({"op":"closeThreadRange","peer":"c:405","thread":1,"from":10}),
        json!({"op":"closeThreadRange","peer":"c:405","thread":9,"from":1}),
        json!({"op":"writes","value":writes}),
    ];
    let forum_list = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(0),
            list(&[]),
            list(&[]),
            list(&[]),
            list(&[]),
            int(400),
        ],
    ));
    let queries = json!([
        {"kind":"threadHoles","peer":"c:405","thread":1},
        {"kind":"threadHoles","peer":"c:405","thread":9},
    ]);
    run(
        json!({
            "updates.getChannelDifference":[too_long(405, 20, 300, &[msg(20, false, peer_channel(405), "twenty", None)])],
            "messages.getForumTopics":[forum_list.clone()],
            "messages.getForumTopicsByID":[forum_list],
        }),
        setup,
        vec![
            observe(queries.clone()),
            json!({"op":"poll","peer":"c:405"}),
            observe(queries),
        ],
    )
}

#[test]
fn a_reset_forum_reopens_every_stored_thread() {
    let results = forum_reset("swift");
    assert_eq!(
        results,
        vec![
            json!([[[1, 9]], []]),
            json!({
                "added": ["c:405/0/20"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:405 global u:1001 none", "c:405 thread(1) u:1001 none"]
            }),
            json!([[[1, 19], [21, 2147483646]], [[1, 2147483646]]]),
        ]
    );
}

#[test]
fn proved_history_writes_reopen_the_same_threads() {
    let results = forum_reset("lean");
    assert_eq!(
        results,
        vec![
            json!([[[1, 9]], []]),
            json!({
                "added": ["c:405/0/20"],
                "poll": "applied",
                "timeout": 3,
                "typing": ["c:405 global u:1001 none", "c:405 thread(1) u:1001 none"]
            }),
            json!([[[1, 19], [21, 2147483646]], [[1, 2147483646]]]),
        ]
    );
}

#[test]
fn a_possibly_delivered_message_is_deleted_once_its_id_is_confirmed() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))]}),
        json!({"op":"include","peers":["u:1001"]}),
    ];
    let confirmed = |id: i32, random: i64| tl(0x4e90bfd6, &[int(id), long(random)]);
    let sent = |id: i32, body: &str, pts: i32| {
        tl(
            0x1f2b0afd,
            &[msg(id, true, peer_user(1001), body, None), int(pts), int(1)],
        )
    };
    let batch = [
        confirmed(50, 77),
        sent(50, "unwanted", 11),
        confirmed(51, 78),
        sent(51, "wanted", 12),
    ];
    let results = run(
        json!({}),
        setup,
        vec![
            json!({"op":"push","wire":[updates(&batch)],"delivered":[[77,"u:1001"]]}),
            observe(json!([
                query("messages", "u:1001"),
                {"kind":"operations","peer":"u:1001","tag":3},
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"typing": ["u:1001 global u:1001 none"]}),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 64,
                        "id": "0/51",
                        "text": "wanted"
                    }
                ],
                1
            ]),
        ]
    );
}
