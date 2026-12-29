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

fn direct() -> Vec<u8> {
    channel(402, "Direct", 1 << 8, 1 << 17)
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

fn get_topics(peer: Vec<u8>, ids: &[i32]) -> String {
    hex(tl(0xaf0a4a08, &[peer, ints(ids)]))
}

fn get_saved(channel: i64, user: i64) -> String {
    hex(tl(
        0x6f6f9c96,
        &[
            int(2),
            input_peer_channel(channel),
            list(&[input_peer_user(user)]),
        ],
    ))
}

fn get_saved_none(channel: i64) -> String {
    hex(tl(
        0x6f6f9c96,
        &[int(2), input_peer_channel(channel), list(&[])],
    ))
}

fn get_stories(peer: Vec<u8>, ids: &[i32]) -> String {
    hex(tl(0x5774ca74, &[peer, ints(ids)]))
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

fn draft(body: &str, date: i32) -> Vec<u8> {
    tl(0x9cb1d4fa, &[int(0), text(body), int(date)])
}

fn monoforum_dialog(user: i64, top: i32, draft_value: Option<Vec<u8>>) -> Vec<u8> {
    let mut parts = vec![
        int(1 << 3 | 1 << 4 | (draft_value.is_some() as i32) << 1),
        peer_user(user),
        int(top),
        int(top - 3),
        int(top - 2),
        int(4),
        int(2),
    ];
    parts.extend(draft_value);
    tl(0x64407ea7, &parts)
}

fn saved_dialogs(dialogs: &[Vec<u8>], items: &[Vec<u8>]) -> String {
    hex(tl(
        0xf83ae221,
        &[list(dialogs), list(items), list(&[]), list(&[])],
    ))
}

fn story(id: i32, caption: &str) -> Vec<u8> {
    let point = tl(
        0xb2a2f663,
        &[
            int(0),
            1.5f64.to_le_bytes().to_vec(),
            2.5f64.to_le_bytes().to_vec(),
            long(11),
        ],
    );
    tl(
        0x53a1f8f1,
        &[
            int(1),
            int(id),
            int(1300),
            int(LATER),
            text(caption),
            tl(0x56e0d474, &[point]),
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

fn story_media(user: i64, id: i32) -> (i32, Vec<u8>) {
    (9, tl(0x68cb6283, &[int(0), peer_user(user), int(id)]))
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_fills",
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

#[test]
fn history_fill_threads_are_resolved_for_known_and_answered_forums() {
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
    let unstored = channel(405, "Unstored", 1 << 8 | 1 << 30, 0);
    let setup = seed(&users, &[forum(), direct(), news()], &[], &[]);
    let forum_answer = forum_topics(
        &[
            topic(1 << 2 | 1 << 6, 19, 401, "Closed"),
            tl(0x023f109b, &[int(20)]),
        ],
        &[msg(
            49,
            1001,
            peer_channel(401),
            "shown",
            &[topic_reply(19), story_media(1001, 8)],
        )],
    );
    let direct_answer = saved_dialogs(
        &[
            monoforum_dialog(1001, 45, Some(draft("direct", 1700))),
            tl(0xbd87cb6c, &[int(0), peer_user(1000), int(1)]),
        ],
        &[msg(
            45,
            1001,
            peer_channel(402),
            "top",
            &[(28, peer_user(1001))],
        )],
    );
    let threads = |ids: Value| json!({"op":"threads","ids":ids,"chats":[hex(unstored.clone())],"users":[hex(user(1002, "Bob"))]});
    let slice = hex(tl(
        0x44ba9dd9,
        &[
            int(1),
            list(&[monoforum_dialog(1002, 25, None)]),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ));
    let not_modified = hex(tl(0xc01f6fe8, &[int(0)]));
    let results = run(
        json!({
            "messages.getForumTopicsByID":[forum_answer, {"error":"TOPIC_BROKEN"}],
            "messages.getSavedDialogsByID":[direct_answer, {"error":"PEER_BROKEN"}, slice, not_modified],
            "stories.getStoriesByID":[stories(&[story(8, "shown")])]
        }),
        setup,
        vec![
            threads(json!([])),
            threads(json!([["c:400", 1], ["c:405", 3]])),
            threads(json!([["c:401", 19], ["c:402", 1001]])),
            threads(json!([["c:401", 19], ["c:402", 1001]])),
            threads(json!([["c:401", 21]])),
            threads(json!([["c:402", 1000]])),
            threads(json!([["c:402", 1002], ["c:402", 4000]])),
            threads(json!([["c:402", 4001]])),
            observe(json!([
                payloads("messages.getForumTopicsByID"),
                payloads("messages.getSavedDialogsByID"),
                payloads("stories.getStoriesByID"),
                thread("c:401", 19),
                thread("c:402", 1001),
                thread("c:402", 1002),
                {"kind":"draft","peer":"c:402","thread":1001},
                {"kind":"counters","peer":"c:402"},
                {"kind":"story","peer":"u:1001","id":8},
                query("messages", "c:401"),
                query("messages", "c:402"),
                {"kind":"pendingTopics"}
            ])),
        ],
    );
    let mut shown = threaded(49, 1001, "shown", 19, &["reply:c:401/0/19", "entities:"]);
    shown["media"] = json!(["TelegramMediaStory"]);
    assert_eq!(
        results,
        vec![
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!([
                [
                    get_topics(input_peer_channel(401), &[19]),
                    get_topics(input_peer_channel(401), &[21])
                ],
                [
                    get_saved(402, 1001),
                    get_saved(402, 1000),
                    get_saved(402, 1002),
                    get_saved_none(402)
                ],
                [get_stories(input_peer_user(1001), &[8])],
                {"title":"Closed","icon":null,"color":0x6fb9f0,"created":1200,"author":"u:1001","owned":false,
                    "closed":true,"hidden":true,"mute":"default","feeRemoved":false,"marked":false,
                    "unread":2,"maxIn":39,"maxKnown":49,"maxOut":29},
                {"title":"","icon":null,"color":0,"created":0,"author":"u:1000","owned":true,
                    "closed":false,"hidden":false,"mute":"unmuted","feeRemoved":true,"marked":true,
                    "unread":4,"maxIn":42,"maxKnown":45,"maxOut":43},
                null,
                ["direct 1700", 1700],
                ["1001 MessageCounterKind(rawValue: 2) count=2 confirmed=true",
                    "1002 MessageCounterKind(rawValue: 2) count=2 confirmed=true"],
                "item 8 1300 2000000000 shown TelegramMediaMap",
                [shown],
                [threaded(45, 1001, "top", 1001, &["entities:"])],
                ["c:401 21 refresh=false", "c:402 1000 refresh=false"]
            ])
        ]
    );
}

#[test]
fn chat_list_page_takes_topics_from_the_answer_or_requests_them() {
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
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
    let bot_less = vec![hex(forum()), hex(direct()), hex(news()), hex(hashless)];
    let people = vec![hex(user(1001, "Ann"))];
    let setup = seed(&users, &[forum(), direct(), news()], &[], &[]);
    let page = |wire: &[Vec<u8>], answered: &[Vec<u8>]| json!({"op":"chatListThreads","chats":bot_less,"users":people,"wire":hexes(wire),"answered":hexes(answered)});
    let results = run(
        json!({
            "messages.getForumTopicsByID":[
                forum_topics(
                    &[topic(1 << 1, 25, 401, "Asked"), tl(0x023f109b, &[int(26)])],
                    &[msg(55, 1001, peer_channel(401), "asked top", &[topic_reply(25)])],
                ),
                {"error":"TOPIC_BROKEN"}
            ],
            "messages.getSavedDialogsByID":[
                saved_dialogs(
                    &[
                        monoforum_dialog(1001, 65, Some(draft("page", 1800))),
                        tl(0xbd87cb6c, &[int(0), peer_user(1000), int(1)]),
                    ],
                    &[msg(65, 1001, peer_channel(402), "direct top", &[(28, peer_user(1001))])],
                ),
                {"error":"PEER_BROKEN"}
            ]
        }),
        setup,
        vec![
            page(&[msg(69, 1001, peer_channel(400), "only", &[])], &[]),
            page(
                &[
                    msg(70, 1001, peer_channel(400), "broadcast", &[]),
                    msg(76, 1001, peer_channel(406), "hashless", &[topic_reply(29)]),
                ],
                &[],
            ),
            page(
                &[msg(
                    71,
                    1001,
                    peer_channel(401),
                    "answered",
                    &[topic_reply(23)],
                )],
                &[topic(0, 23, 401, "Answered")],
            ),
            page(
                &[
                    msg(72, 1001, peer_channel(401), "asked", &[topic_reply(25)]),
                    msg(
                        73,
                        1001,
                        peer_channel(402),
                        "direct",
                        &[(28, peer_user(1001))],
                    ),
                ],
                &[],
            ),
            page(
                &[
                    msg(74, 1001, peer_channel(401), "broken", &[topic_reply(27)]),
                    msg(
                        75,
                        1001,
                        peer_channel(402),
                        "broken",
                        &[(28, peer_user(1000))],
                    ),
                    msg(
                        77,
                        1001,
                        peer_channel(402),
                        "unknown",
                        &[(28, peer_user(4000))],
                    ),
                ],
                &[],
            ),
            observe(json!([
                payloads("messages.getForumTopicsByID"),
                payloads("messages.getSavedDialogsByID"),
                {"kind":"pendingTopics"}
            ])),
        ],
    );
    let empty = json!({"infos":[],"topMessages":[],"drafts":[]});
    assert_eq!(
        results,
        vec![
            empty.clone(),
            empty.clone(),
            json!({
                "infos":["c:401 23 Answered unread=2 marked=false read=43/33/53 top=53 counters=1/3/0 free=false"],
                "topMessages":[],
                "drafts":[]
            }),
            json!({
                "infos":[
                    "c:401 25 Asked unread=2 marked=false read=45/35/55 top=55 counters=1/3/0 free=false",
                    "c:402 1001  unread=4 marked=true read=62/63/65 top=65 counters=0/2/0 free=true"
                ],
                "topMessages":["c:401/0/55 asked top","c:402/0/65 direct top"],
                "drafts":["c:402 1001 page 1800"]
            }),
            empty,
            json!([
                [
                    get_topics(input_peer_channel(401), &[25]),
                    get_topics(input_peer_channel(401), &[27])
                ],
                [get_saved(402, 1001), get_saved(402, 1000)],
                [
                    "c:401 27 refresh=false",
                    "c:402 1000 refresh=false",
                    "c:402 4000 refresh=false"
                ]
            ])
        ]
    );
}
