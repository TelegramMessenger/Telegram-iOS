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

fn get_stories(peer: Vec<u8>, ids: &[i32]) -> String {
    hex(tl(0x5774ca74, &[peer, ints(ids)]))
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
        "linked-sync_replay_media",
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
fn monoforum_threads_are_fetched_as_saved_dialogs_with_drafts() {
    let users = vec![user(1000, "Me"), user(1001, "Ann"), user(1002, "Bob")];
    let setup = seed(&users, &[direct()], &["c:402"], &[402]);
    let saved = |user: i64| (28, peer_user(user));
    let answer = || {
        saved_dialogs(
            &[
                monoforum_dialog(1001, 55, Some(draft("typed", 1600))),
                tl(0xbd87cb6c, &[int(0), peer_user(1002), int(1)]),
            ],
            &[msg(55, 1001, peer_channel(402), "top", &[saved(1001)])],
        )
    };
    let results = run(
        json!({
            "messages.getSavedDialogsByID":[
                answer(), answer(),
                {"error":"PEER_BROKEN"}, {"error":"PEER_BROKEN"}
            ]
        }),
        setup,
        vec![
            push(&[new_channel_message(
                msg(60, 1001, peer_channel(402), "ask", &[saved(1001)]),
                2,
            )]),
            push(&[new_channel_message(
                msg(61, 1002, peer_channel(402), "other", &[saved(1002)]),
                3,
            )]),
            observe(json!([
                payloads("messages.getSavedDialogsByID"),
                thread("c:402", 1001),
                thread("c:402", 1002),
                {"kind":"draft","peer":"c:402","thread":1001},
                {"kind":"pendingTopics"},
                query("messages", "c:402")
            ])),
        ],
    );
    let in_thread = |id: i32, user: i64| {
        added(
            &[&format!("c:402/0/{id}")],
            &[
                &format!("c:402 global u:{user} none"),
                &format!("c:402 thread({user}) u:{user} none"),
            ],
        )
    };
    assert_eq!(
        results,
        vec![
            in_thread(60, 1001),
            in_thread(61, 1002),
            json!([
                [
                    get_saved(402, 1001),
                    get_saved(402, 1001),
                    get_saved(402, 1002),
                    get_saved(402, 1002)
                ],
                {"title":"","icon":null,"color":0,"created":0,"author":"u:1000","owned":true,
                    "closed":false,"hidden":false,"mute":"unmuted","feeRemoved":true,"marked":true,
                    "unread":4,"maxIn":52,"maxKnown":55,"maxOut":53},
                null,
                ["typed 1600", 1600],
                ["c:402 1002 refresh=false"],
                [
                    threaded(55, 1001, "top", 1001, &["entities:"]),
                    threaded(60, 1001, "ask", 1001, &["entities:", "pts:2"]),
                    threaded(61, 1002, "other", 1002, &["entities:", "pts:3"])
                ]
            ])
        ]
    );
}

#[test]
fn stories_shown_or_replied_to_are_fetched_until_stored() {
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
    let setup = seed(&users, &[], &["u:1001"], &[]);
    let story_reply = |id: i32| (3, tl(0x0e5af939, &[peer_user(1001), int(id)]));
    let results = run(
        json!({
            "stories.getStoriesByID":[stories(&[story(5, "cap")]), stories(&[])]
        }),
        setup,
        vec![
            push(&[
                new_message(
                    msg(50, 1001, peer_user(1001), "", &[story_media(1001, 5)]),
                    11,
                ),
                new_message(msg(51, 1001, peer_user(1001), "re", &[story_reply(6)]), 12),
            ]),
            push(&[
                new_message(
                    msg(52, 1001, peer_user(1001), "", &[story_media(1001, 5)]),
                    13,
                ),
                new_message(msg(53, 1001, peer_user(1001), "re", &[story_reply(6)]), 14),
            ]),
            observe(json!([
                payloads("stories.getStoriesByID"),
                {"kind":"story","peer":"u:1001","id":5},
                {"kind":"story","peer":"u:1001","id":6},
                {"kind":"story","peer":"u:1001","id":7}
            ])),
        ],
    );
    let pair = |first: i32, second: i32| {
        added(
            &[&format!("u:1001/0/{first}"), &format!("u:1001/0/{second}")],
            &["u:1001 global u:1001 none"],
        )
    };
    assert_eq!(
        results,
        vec![
            pair(50, 51),
            pair(52, 53),
            json!([
                [
                    get_stories(input_peer_user(1001), &[5, 6]),
                    get_stories(input_peer_user(1001), &[6])
                ],
                "item 5 1300 2000000000 cap TelegramMediaMap",
                "missing",
                null
            ])
        ]
    );
}

#[test]
fn unknown_custom_emoji_of_messages_and_reactions_are_fetched_once() {
    let users = vec![user(1000, "Me"), user(1001, "Ann")];
    let setup = seed(&users, &[], &["u:1001"], &[]);
    let emoji = |id: i64| (7, list(&[tl(0xc8cf05f8, &[int(0), int(2), long(id)])]));
    let document = tl(
        0x8fd4c4d8,
        &[
            int(0),
            long(777),
            long(3),
            text("ref"),
            int(100),
            text("video/webm"),
            long(64),
            int(2),
            list(&[]),
        ],
    );
    let custom = tl(0x8935fc73, &[long(778)]);
    let reactions = tl(
        0x1e297bfa,
        &[
            int(0),
            peer_user(1001),
            int(50),
            tl(
                0x0a339f0b,
                &[int(0), list(&[tl(0xa3d1cb80, &[int(0), custom, int(1)])])],
            ),
        ],
    );
    let own_reactions = tl(
        0x0a339f0b,
        &[
            int(0),
            list(&[
                tl(0xa3d1cb80, &[int(0), tl(0x8935fc73, &[long(779)]), int(1)]),
                tl(0xa3d1cb80, &[int(0), tl(0x1b2286b8, &[text("x")]), int(2)]),
            ]),
        ],
    );
    let page = tl(
        0xe89c45b2,
        &[
            int(1 << 12),
            long(600),
            text("u"),
            text("u"),
            int(0),
            list(&[tl(0x7781fe18, &[long(780)])]),
        ],
    );
    let linked = tl(0xddf10c3b, &[int(0), page]);
    let results = run(
        json!({
            "messages.getCustomEmojiDocuments":[
                {"error":"INTERNAL","code":500},
                hex(list(&[document])),
                {"error":"DOCUMENT_INVALID"},
                hex(list(&[])),
                hex(list(&[]))
            ]
        }),
        setup,
        vec![
            push(&[new_message(
                msg(50, 1001, peer_user(1001), "ab", &[emoji(777)]),
                11,
            )]),
            push(&[new_message(
                msg(51, 1001, peer_user(1001), "cd", &[emoji(777)]),
                12,
            )]),
            push(&[reactions]),
            push(&[new_message(
                msg(52, 1001, peer_user(1001), "ef", &[(20, own_reactions)]),
                13,
            )]),
            push(&[new_message(
                msg(53, 1001, peer_user(1001), "gh", &[(9, linked)]),
                14,
            )]),
            observe(json!([
                payloads("messages.getCustomEmojiDocuments"),
                {"kind":"file","id":777},
                {"kind":"file","id":778},
                query("messages", "u:1001")
            ])),
        ],
    );
    let documents = |id: i64| hex(tl(0xd9ab0f54, &[list(&[long(id)])]));
    let entity = "entities:0-2 CustomEmoji(stickerPack: nil, fileId: 777)";
    let mut preview = stored(
        53,
        1001,
        "gh",
        &["WebpagePreviewMessageAttribute", "entities:"],
    );
    preview["media"] = json!(["webpage:600:loaded:u:"]);
    preview["tags"] = json!(8);
    assert_eq!(
        results,
        vec![
            added(&["u:1001/0/50"], &["u:1001 global u:1001 none"]),
            added(&["u:1001/0/51"], &["u:1001 global u:1001 none"]),
            json!({}),
            added(&["u:1001/0/52"], &["u:1001 global u:1001 none"]),
            added(&["u:1001/0/53"], &["u:1001 global u:1001 none"]),
            json!([
                [
                    documents(777),
                    documents(777),
                    documents(778),
                    documents(779),
                    documents(780)
                ],
                "777 video/webm 64",
                null,
                [
                    stored(
                        50,
                        1001,
                        "ab",
                        &[entity, "reactions:custom778=1:unseen=false"]
                    ),
                    stored(51, 1001, "cd", &[entity]),
                    stored(
                        52,
                        1001,
                        "ef",
                        &["entities:", "reactions:custom779=1,x=2:unseen=false"]
                    ),
                    preview
                ]
            ])
        ]
    );
}
