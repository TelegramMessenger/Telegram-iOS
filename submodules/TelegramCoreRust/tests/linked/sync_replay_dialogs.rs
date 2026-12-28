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

fn forum() -> Vec<u8> {
    channel(401, "Forum", 1 << 8 | 1 << 30, 0)
}

const LATER: i32 = 2_000_000_000;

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

fn get_dialogs(peer: Vec<u8>) -> String {
    hex(tl(0xe470bcfd, &[list(&[tl(0xfcaafeb7, &[peer])])]))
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

fn draft(body: &str, date: i32) -> Vec<u8> {
    tl(0x9cb1d4fa, &[int(0), text(body), int(date)])
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_dialogs",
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

fn dialog(peer: Vec<u8>, top: i32, flags: i32, fields: &[Vec<u8>], before: Option<i32>) -> Vec<u8> {
    let mut parts = vec![
        int(flags),
        peer,
        int(top),
        int(top - 5),
        int(top - 10),
        int(3),
        int(1),
        int(2),
        int(0),
        notify(Some(LATER)),
    ];
    parts.extend(before.map(int));
    parts.extend_from_slice(fields);
    tl(0xfc89f7f3, &parts)
}

fn peer_dialogs(
    topics: &[Vec<u8>],
    dialogs: &[Vec<u8>],
    items: &[Vec<u8>],
    chats: &[Vec<u8>],
) -> String {
    hex(tl(
        0xa749f3e5,
        &[
            int(1),
            list(topics),
            list(dialogs),
            list(items),
            list(chats),
            list(&[]),
            tl(0xa56c2a3e, &[int(10), int(0), int(1000), int(0), int(0)]),
        ],
    ))
}

#[test]
fn unlisted_private_chat_takes_its_dialog_from_the_server() {
    let users = vec![user(1000, "Me"), user(1001, "Ann"), user(1002, "Bob")];
    let mut setup = seed(&users, &[forum()], &["c:401"], &[401]);
    setup.push(store(
        &[
            msg(45, 1001, peer_channel(401), "a", &[topic_reply(15)]),
            msg(46, 1001, peer_channel(401), "b", &[topic_reply(16)]),
            msg(47, 1001, peer_channel(401), "c", &[topic_reply(17)]),
            msg(48, 1001, peer_channel(401), "d", &[topic_reply(18)]),
        ],
        true,
    ));
    for id in [16, 18] {
        setup.push(json!({"op":"thread","peer":"c:401","thread":id,"value":[9,8,7,6]}));
    }
    let answer = peer_dialogs(
        &[
            topic(0, 15, 401, "Full"),
            topic(1 << 5, 16, 401, "Short"),
            topic(1 << 7, 17, 401, "Untitled"),
            tl(0x023f109b, &[int(18)]),
        ],
        &[
            dialog(
                peer_user(1002),
                50,
                1 << 1 | 1 << 4 | 1 << 5 | 1 << 7,
                &[draft("server draft", 1400), int(1), int(86400)],
                None,
            ),
            tl(0xf78a0973, &[int(0), long(500), notify(Some(LATER))]),
        ],
        &[
            msg(50, 1002, peer_user(1002), "from server", &[]),
            msg(58, 1001, peer_channel(401), "gone", &[topic_reply(18)]),
        ],
        &[],
    );
    let results = run(
        json!({"messages.getPeerDialogs":[{"error":"INTERNAL","code":500}, answer]}),
        setup,
        vec![
            push(&[new_message(
                msg(50, 1002, peer_user(1002), "pushed", &[]),
                11,
            )]),
            observe(json!([
                payloads("messages.getPeerDialogs"),
                query("inclusion", "u:1002"),
                query("readState", "u:1002"),
                query("notify", "u:1002"),
                query("notify", "c:500"),
                query("draft", "u:1002"),
                query("counters", "u:1002"),
                query("cached", "u:1002"),
                query("messages", "u:1002"),
                query("holes", "u:1002"),
                thread("c:401", 15),
                thread("c:401", 16),
                thread("c:401", 17),
                thread("c:401", 18)
            ])),
        ],
    );
    let data = |title: &str, max_in: i32, max_known: i32, max_out: i32, unread: i32, mute: &str| {
        json!({"title":title,"icon":null,"color":0x6fb9f0,"created":1200,"author":"u:1001","owned":false,
            "closed":false,"hidden":false,"mute":mute,"feeRemoved":false,"marked":false,
            "unread":unread,"maxIn":max_in,"maxKnown":max_known,"maxOut":max_out})
    };
    let asked = get_dialogs(input_peer_user(1002));
    assert_eq!(
        results,
        vec![
            added(
                &["u:1002/0/50", "u:1002/0/50"],
                &["u:1002 global u:1002 none"]
            ),
            json!([
                [asked, asked],
                [1, null, null],
                [[0, 45, 40, 50, 3, false]],
                "muted(until: 2000000000) default",
                "muted(until: 2000000000) default",
                ["server draft 1400", 1400],
                [
                    "- MessageCounterKind(rawValue: 1) count=1 confirmed=true",
                    "- MessageCounterKind(rawValue: 2) count=2 confirmed=true",
                    "- MessageCounterKind(rawValue: 4) count=0 confirmed=true"
                ],
                {"user":true,"blocked":false,"stories":false,"theme":null,"wallpaper":null,
                    "autoremove":"known(Optional(CachedPeerAutoremoveTimeout.Value(peerValue: 86400)))",
                    "status":"512","flags":0,"commands":null,"menu":null},
                [stored(50, 1002, "from server", &["entities:"])],
                [[1, 49]],
                data("Full", 35, 45, 25, 2, "default"),
                data("Short", 8, 7, 6, 9, "unmuted"),
                null,
                null
            ])
        ]
    );
}

#[test]
fn chats_left_or_deactivated_stay_unlisted_and_members_are_listed() {
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
    let left = channel(403, "Left", 1 << 8 | 1 << 2, 0);
    let member = channel(404, "Member", 1 << 8, 0);
    let group = |id: i64, flags: i32| {
        tl(
            0x41cbf256,
            &[
                int(flags),
                long(id),
                text("Group"),
                tl(0x37c1011c, &[]),
                int(2),
                int(100),
                int(1),
            ],
        )
    };
    let setup = seed(
        &users,
        &[
            left.clone(),
            member.clone(),
            group(301, 1 << 5),
            group(302, 1 << 2),
            group(303, 0),
        ],
        &[],
        &[403, 404],
    );
    let channel_answer = |id: i64, chat: Vec<u8>| {
        peer_dialogs(
            &[],
            &[dialog(peer_channel(id), 60, 1, &[], Some(9))],
            &[msg(60, 1001, peer_channel(id), "top", &[])],
            &[chat],
        )
    };
    let group_answer = |id: i64, chat: Vec<u8>| {
        peer_dialogs(
            &[],
            &[dialog(tl(0x36c6019a, &[long(id)]), 20, 0, &[], None)],
            &[],
            &[chat],
        )
    };
    let group_message =
        |id: i64, message: i32| msg(message, 1001, tl(0x36c6019a, &[long(id)]), "group", &[]);
    let results = run(
        json!({"messages.getPeerDialogs":[
            channel_answer(403, left),
            channel_answer(404, member),
            group_answer(301, group(301, 1 << 5)),
            group_answer(302, group(302, 1 << 2)),
            group_answer(303, group(303, 0))
        ]}),
        setup,
        vec![
            push(&[new_channel_message(
                msg(61, 1001, peer_channel(403), "left", &[]),
                2,
            )]),
            push(&[new_channel_message(
                msg(61, 1001, peer_channel(404), "member", &[]),
                2,
            )]),
            push(&[new_message(group_message(301, 70), 11)]),
            push(&[new_message(group_message(302, 71), 12)]),
            push(&[new_message(group_message(303, 72), 13)]),
            observe(json!([
                payloads("messages.getPeerDialogs"),
                query("inclusion", "c:403"),
                query("inclusion", "c:404"),
                query("inclusion", "g:301"),
                query("inclusion", "g:302"),
                query("inclusion", "g:303"),
                query("channelState", "c:403"),
                query("channelState", "c:404"),
                query("messages", "c:404"),
                query("readState", "g:301")
            ])),
        ],
    );
    let channel_push = |id: i64| {
        added(
            &[&format!("c:{id}/0/60"), &format!("c:{id}/0/61")],
            &[
                &format!("c:{id} global u:1001 none"),
                &format!("c:{id} thread(1) u:1001 none"),
            ],
        )
    };
    let group_peer = |id: i64| get_dialogs(tl(0x35a95cb9, &[long(id)]));
    assert_eq!(
        results,
        vec![
            channel_push(403),
            channel_push(404),
            added(&["g:301/0/70"], &["g:301 global u:1001 none"]),
            added(&["g:302/0/71"], &["g:302 global u:1001 none"]),
            added(&["g:303/0/72"], &["g:303 global u:1001 none"]),
            json!([
                [
                    get_dialogs(input_peer_channel(403)),
                    get_dialogs(input_peer_channel(404)),
                    group_peer(301),
                    group_peer(302),
                    group_peer(303)
                ],
                "none",
                [0, null, 100],
                "none",
                "none",
                [0, null, null],
                [2, null, 61],
                [2, null, 61],
                [
                    threaded(60, 1001, "top", 1, &["entities:", "pts:9"]),
                    threaded(61, 1001, "member", 1, &["entities:", "pts:2"])
                ],
                [[0, 15, 10, 20, 3, false]]
            ])
        ]
    );
}

#[test]
fn chat_info_that_cannot_be_asked_or_is_refused_keeps_the_messages_unlisted() {
    let no_hash = tl(0xb1b8cc83, &[int(2), int(0), long(1005), text("Min")]);
    let users = vec![user(1000, "Me"), user(1001, "Ann"), no_hash];
    let setup = seed(&users, &[], &[], &[]);
    let results = run(
        json!({"messages.getPeerDialogs":[{"error":"PEER_ID_INVALID"}]}),
        setup,
        vec![
            push(&[new_message(
                msg(80, 1005, peer_user(1005), "no hash", &[]),
                11,
            )]),
            push(&[new_message(
                msg(81, 1001, peer_user(1001), "refused", &[]),
                11,
            )]),
            observe(json!([
                payloads("messages.getPeerDialogs"),
                query("inclusion", "u:1001"),
                query("messages", "u:1001"),
                query("messages", "u:1005")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"flags":["poll","discard"]}),
            added(&["u:1001/0/81"], &["u:1001 global u:1001 none"]),
            json!([
                [get_dialogs(input_peer_user(1001))],
                "none",
                [stored(81, 1001, "refused", &["entities:"])],
                []
            ])
        ]
    );
}
