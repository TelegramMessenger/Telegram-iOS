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

fn web_page(id: i64, title: &str) -> Vec<u8> {
    tl(
        0xe89c45b2,
        &[
            int(1 << 2),
            long(id),
            text("u"),
            text("u"),
            int(0),
            text(title),
        ],
    )
}

fn linked(id: i64, title: &str) -> (i32, Vec<u8>) {
    (9, tl(0xddf10c3b, &[int(0), web_page(id, title)]))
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

fn difference(
    pts: i32,
    timeout: i32,
    topics: &[Vec<u8>],
    new: &[Vec<u8>],
    other: &[Vec<u8>],
) -> String {
    hex(tl(
        0xd29de13d,
        &[
            int(1 | 1 << 1 | 1 << 2),
            int(pts),
            int(timeout),
            list(topics),
            list(new),
            list(other),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn empty_difference(pts: i32, timeout: Option<i32>) -> String {
    let mut parts = vec![int((timeout.is_some() as i32) << 1), int(pts)];
    parts.extend(timeout.map(int));
    hex(tl(0x3e11affb, &parts))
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

fn get_difference(channel: i64, pts: i32) -> String {
    hex(tl(
        0x03173d78,
        &[
            int(0),
            tl(0xf35aec28, &[long(channel), long(7)]),
            tl(0x94d42ee7, &[]),
            int(pts),
            int(2),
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
        "linked-sync_replay_polling",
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

fn stored(id: i32, body: &str, attrs: &[&str]) -> Value {
    json!({"id":format!("0/{id}"),"author":"u:1001","date":1500,"flags":68,"text":body,"attrs":attrs})
}

fn threaded(id: i32, body: &str, thread: i64, attrs: &[&str]) -> Value {
    let mut value = stored(id, body, attrs);
    value["thread"] = json!(thread);
    value
}

const CONSUMED: [&str; 3] = [
    "entities:",
    "mention:consumed=true:pending=false",
    "NotificationInfoMessageAttribute",
];

#[test]
fn polled_difference_applies_messages_edits_deletions_and_channel_updates() {
    let mut setup = seeded();
    setup.push(store(
        &[
            post(1, "one"),
            post(2, "two"),
            post(3, "three"),
            msg(4, peer_channel(400), "mention", &[(4, vec![]), (5, vec![])]),
            msg(5, peer_channel(400), "page", &[linked(900, "old")]),
            msg(6, peer_channel(400), "gone page", &[linked(901, "old")]),
        ],
        false,
    ));
    let delete = tl(0xc32d5b12, &[long(400), ints(&[2]), int(103), int(1)]);
    let edit = tl(
        0x1b3f4df7,
        &[
            msg(3, peer_channel(400), "edited", &[(15, int(1600))]),
            int(104),
            int(1),
        ],
    );
    let foreign_edit = tl(
        0x1b3f4df7,
        &[
            msg(3, peer_channel(401), "elsewhere", &[]),
            int(104),
            int(1),
        ],
    );
    let pin = tl(
        0x5bb98608,
        &[int(1), long(400), ints(&[3]), int(105), int(1)],
    );
    let read = tl(0x25f324f7, &[int(0), long(400), ints(&[4])]);
    let views = tl(0xf226ac08, &[long(400), int(1), int(50)]);
    let page = tl(
        0x2f2ba99f,
        &[long(400), web_page(900, "new"), int(106), int(1)],
    );
    let gone = tl(
        0x2f2ba99f,
        &[
            long(400),
            tl(0x211a1788, &[int(0), long(901)]),
            int(107),
            int(1),
        ],
    );
    let available = tl(0xb23fc698, &[long(400), int(1)]);
    let ignored = tl(0x1f2b0afd, &[post(99, "ignored"), int(1), int(1)]);
    let results = run(
        json!({"updates.getChannelDifference":[difference(
            110,
            25,
            &[],
            &[post(10, "ten")],
            &[delete, edit, foreign_edit, pin, read, views, page, gone, available, ignored]
        )]}),
        setup,
        vec![
            poll("c:400"),
            observe(json!([
                payloads("updates.getChannelDifference"),
                query("messages", "c:400"),
                query("channelState", "c:400"),
                query("cached", "c:400")
            ])),
        ],
    );
    let mut edit_stored = threaded(
        3,
        "edited",
        1,
        &["edited:1600:false", "entities:", "pts:110"],
    );
    edit_stored["tags"] = json!(1024);
    let web = |id: i32, body: &str| {
        let mut value = threaded(
            id,
            body,
            1,
            &["WebpagePreviewMessageAttribute", "entities:"],
        );
        if id == 5 {
            value["media"] = json!(["webpage:900:loaded:u:new"]);
            value["tags"] = json!(8);
        }
        value
    };
    assert_eq!(
        results,
        vec![
            json!({
                "poll":"applied",
                "timeout":25,
                "added":["c:400/0/10"],
                "deleted":["c:400/0/2"],
                "typing":["c:400 global u:1001 none","c:400 thread(1) u:1001 none"],
                "webpages":["900 webpage:900:loaded:u:new","901 removed"]
            }),
            json!([
                [get_difference(400, 100)],
                [
                    edit_stored,
                    threaded(4, "mention", 1, &CONSUMED),
                    web(5, "page"),
                    web(6, "gone page"),
                    threaded(10, "ten", 1, &["entities:", "pts:110"])
                ],
                [110, null, 10],
                {"channel":true,"status":null,"requests":null,"autoremove":"unknown","theme":null,
                    "bots":[],"call":null,"minAvailable":"c:400/0/1","migration":null,"slowUntil":null}
            ])
        ]
    );
}

#[test]
fn forum_and_monoforum_differences_refresh_topics_and_read_thread_contents() {
    let mut setup = seeded();
    setup.push(store(&[msg(7, peer_channel(401), "root", &[])], true));
    setup.push(store(
        &[msg(
            8,
            peer_channel(401),
            "unread",
            &[topic_reply(7), (4, vec![]), (5, vec![])],
        )],
        true,
    ));
    setup.push(store(
        &[msg(
            20,
            peer_channel(402),
            "direct",
            &[(28, peer_user(1001)), (4, vec![]), (5, vec![])],
        )],
        false,
    ));
    setup.push(json!({"op":"thread","peer":"c:401","thread":7,"value":[1,7,8,6]}));
    let forum_read = tl(0x25f324f7, &[int(1), long(401), int(7), ints(&[8])]);
    let direct_read = tl(
        0x25f324f7,
        &[int(2), long(402), peer_user(1001), ints(&[20])],
    );
    let forum_edit = tl(
        0x1b3f4df7,
        &[
            msg(
                8,
                peer_channel(401),
                "fixed",
                &[topic_reply(7), (4, vec![]), (5, vec![]), (15, int(1600))],
            ),
            int(202),
            int(1),
        ],
    );
    let target = channel_messages(&[msg(7, peer_channel(401), "root", &[])]);
    let general = hex(tl(
        0xa9ce6e95,
        &[
            int(0),
            int(1),
            list(&[tl(0x023f109b, &[int(1)])]),
            list(&[]),
            list(&[]),
            list(&[]),
            int(210),
        ],
    ));
    let results = run(
        json!({"channels.getMessages":[target],"messages.getForumTopicsByID":[general],"updates.getChannelDifference":[
            difference(
                210,
                0,
                &[topic(7, 401, "Renamed")],
                &[msg(9, peer_channel(401), "nine", &[topic_reply(7)])],
                &[forum_edit, forum_read]
            ),
            difference(60, 0, &[], &[], &[direct_read])
        ]}),
        setup,
        vec![
            poll("c:401"),
            poll("c:402"),
            observe(json!([
                payloads("updates.getChannelDifference"),
                payloads("channels.getMessages"),
                payloads("messages.getForumTopicsByID"),
                {"kind":"thread","peer":"c:401","thread":7},
                query("messages", "c:401"),
                query("messages", "c:402"),
                query("channelState", "c:401"),
                query("channelState", "c:402")
            ])),
        ],
    );
    let reply = "reply:c:401/0/7";
    assert_eq!(
        results,
        vec![
            json!({
                "poll":"applied",
                "timeout":0,
                "added":["c:401/0/9"],
                "typing":["c:401 global u:1001 none","c:401 thread(7) u:1001 none"]
            }),
            json!({"poll":"applied","timeout":0}),
            json!([
                [get_difference(401, 200), get_difference(402, 1)],
                [hex(tl(0xad8c9a23, &[
                    tl(0xf35aec28, &[long(401), long(7)]),
                    list(&[tl(0xbad88395, &[int(9)])])
                ]))],
                [hex(tl(0xaf0a4a08, &[tl(0x27bcbbfc, &[long(401), long(7)]), ints(&[1])]))],
                {"title":"Renamed","icon":null,"color":0x6fb9f0,"created":1200,"author":"u:1001",
                    "owned":false,"closed":false,"hidden":false,"mute":"unmuted","feeRemoved":false,
                    "marked":false,"unread":2,"maxIn":7,"maxKnown":9,"maxOut":6},
                [
                    threaded(7, "root", 1, &["entities:"]),
                    threaded(8, "fixed", 7, &[
                        reply,
                        "edited:1600:false",
                        "entities:",
                        "mention:consumed=true:pending=false",
                        "NotificationInfoMessageAttribute",
                        "pts:210"
                    ]),
                    threaded(9, "nine", 7, &[reply, "entities:", "pts:210"])
                ],
                [threaded(20, "direct", 1001, &CONSUMED)],
                [210, null, 9],
                [60, null, null]
            ])
        ]
    );
}

#[test]
fn empty_unavailable_and_unaskable_polls_leave_messages_alone() {
    let results = run(
        json!({"updates.getChannelDifference":[
            empty_difference(120, Some(5)),
            empty_difference(121, None),
            {"error":"CHANNEL_PRIVATE"},
            {"error":"CHANNEL_INVALID"},
            {"error":"INTERNAL","code":500},
            empty_difference(130, None)
        ]}),
        seeded(),
        vec![
            poll("c:400"),
            poll("c:400"),
            poll("c:400"),
            poll("c:400"),
            poll("c:400"),
            poll("c:406"),
            poll("c:499"),
            observe(json!([
                payloads("updates.getChannelDifference"),
                query("channelState", "c:400")
            ])),
        ],
    );
    let applied = |timeout: Option<i32>| match timeout {
        Some(value) => json!({"poll":"applied","timeout":value}),
        None => json!({"poll":"applied"}),
    };
    assert_eq!(
        results,
        vec![
            applied(Some(5)),
            applied(None),
            json!({"poll":"unavailable"}),
            json!({"poll":"unavailable"}),
            applied(None),
            json!({"poll":"noInput"}),
            json!({"noState":true}),
            json!([
                [
                    get_difference(400, 100),
                    get_difference(400, 120),
                    get_difference(400, 121),
                    get_difference(400, 121),
                    get_difference(400, 121),
                    get_difference(400, 121)
                ],
                [130, null, null]
            ])
        ]
    );
}

#[test]
fn single_polls_replay_through_the_state_manager_and_report_the_timeout() {
    let results = run(
        json!({"updates.getChannelDifference":[
            difference(101, 7, &[], &[post(10, "once")], &[]),
            empty_difference(102, None),
            difference(103, 0, &[], &[post(11, "standalone")], &[]),
            empty_difference(104, Some(0)),
            empty_difference(105, Some(600))
        ]}),
        seeded(),
        vec![
            json!({"op":"pollOnce","peer":"c:400"}),
            json!({"op":"pollOnce","peer":"c:400","delay":true,"values":1}),
            json!({"op":"pollOnce","peer":"c:400","standalone":true}),
            json!({"op":"pollOnce","peer":"c:499"}),
            json!({"op":"pollOnce","peer":"c:499","delay":true,"values":0}),
            json!({"op":"pollOnce","peer":"c:499","standalone":true}),
            json!({"op":"keepPolling","peer":"c:400","count":2}),
            observe(json!([
                payloads("updates.getChannelDifference"),
                query("messages", "c:400"),
                query("channelState", "c:400")
            ])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"timeouts":[7],"completed":true}),
            json!({"timeouts":[30],"completed":false}),
            json!(null),
            json!({"timeouts":[],"completed":true}),
            json!({"timeouts":[],"completed":false}),
            json!(null),
            json!([0, 600]),
            json!([
                (100..105)
                    .map(|pts| get_difference(400, pts))
                    .collect::<Vec<_>>(),
                [
                    threaded(10, "once", 1, &["entities:", "pts:101"]),
                    threaded(11, "standalone", 1, &["entities:", "pts:103"])
                ],
                [105, null, 11]
            ])
        ]
    );
}
