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

fn data(value: &[u8]) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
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

fn body_text(value: &str) -> (i32, Vec<u8>) {
    (-1, value.as_bytes().to_vec())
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

fn photo(id: i64, sizes: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0xfb197a65,
        &[
            int(0),
            long(id),
            long(3),
            text("ref"),
            int(100),
            list(sizes),
            int(2),
        ],
    )
}

fn photo_media(id: i64, sizes: &[Vec<u8>]) -> Vec<u8> {
    tl(0xe216eb63, &[int(1), photo(id, sizes)])
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_content", &[json!({"steps":all_steps})]);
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
fn polls_and_reactions_update_stored_messages_and_count_unstored_ones() {
    let question = |value: &str| tl(0x751f3146, &[text(value), list(&[])]);
    let answer =
        |value: &str, option: u8| tl(0x4b7d786a, &[int(0), question(value), data(&[option])]);
    let poll = |flags: i32, title: &str| {
        tl(
            0x966e2dbf,
            &[
                long(500),
                int(flags),
                question(title),
                list(&[answer("a", 1), answer("b", 2)]),
                long(0),
            ],
        )
    };
    let voters = |option: u8, count: i32| {
        tl(
            0x3645230a,
            &[int(1 << 2), data(&[option]), int(count), list(&[])],
        )
    };
    let results = |flags: i32, total: Option<i32>, voters: Option<Vec<Vec<u8>>>| {
        let mut flags = flags;
        let mut parts = Vec::new();
        if let Some(voters) = voters {
            flags |= 1 << 1;
            parts.push(list(&voters));
        }
        if let Some(total) = total {
            flags |= 1 << 2;
            parts.push(int(total));
        }
        let mut all = vec![int(flags)];
        all.extend(parts);
        tl(0xba7bb15e, &all)
    };
    let update_poll = |target: Option<(i64, i32)>, poll: Option<Vec<u8>>, results: Vec<u8>| {
        let mut parts = vec![int((target.is_some() as i32) << 1 | poll.is_some() as i32)];
        if let Some((user, id)) = target {
            parts.push(peer_user(user));
            parts.push(int(id));
        }
        parts.push(long(500));
        parts.extend(poll);
        parts.push(results);
        tl(0xd64c522b, &parts)
    };
    let heart = tl(0x1b2286b8, &[text("x")]);
    let count = tl(0xa3d1cb80, &[int(0), heart.clone(), int(2)]);
    let recent = tl(
        0x8c79b63c,
        &[int(1 << 1), peer_user(1002), int(1500), heart.clone()],
    );
    let reactions = |flags: i32, recent_items: Option<Vec<Vec<u8>>>| {
        let mut parts = vec![
            int(flags | (recent_items.is_some() as i32) << 1),
            list(&[count.clone()]),
        ];
        if let Some(items) = recent_items {
            parts.push(list(&items));
        }
        tl(0x0a339f0b, &parts)
    };
    let react = |id: i32, topic: Option<i32>, saved: Option<i64>, value: Vec<u8>| {
        let mut parts = vec![
            int(topic.is_some() as i32 | (saved.is_some() as i32) << 1),
            peer_user(1001),
            int(id),
        ];
        parts.extend(topic.map(int));
        parts.extend(saved.map(peer_user));
        parts.push(value);
        tl(0x1e297bfa, &parts)
    };
    let poll_media = tl(
        0x773f4e66,
        &[int(0), poll(0, "Which?"), results(0, None, None)],
    );
    let mut setup = seeded();
    setup.push(store(
        &[
            msg(
                0,
                60,
                1001,
                peer_user(1001),
                &[media(poll_media), body_text("")],
            ),
            msg(1 << 1, 61, 1000, peer_user(1001), &[]),
        ],
        false,
    ));
    setup.push(json!({"op":"counter","peer":"u:1001","kind":"reaction","count":0}));
    setup.push(json!({"op":"counter","peer":"u:1001","kind":"pollVote","count":0}));
    let seen = observe(json!([
        query("messages", "u:1001"),
        query("counters", "u:1001")
    ]));
    let results = run(
        setup,
        vec![
            push(&[update_poll(
                Some((1001, 60)),
                Some(poll(
                    1 | 1 << 1 | 1 << 2 | 1 << 3 | 1 << 6 | 1 << 7 | 1 << 8 | 1 << 9,
                    "Closed?",
                )),
                results(0, Some(5), Some(vec![voters(1, 3), voters(2, 2)])),
            )]),
            seen.clone(),
            push(&[
                update_poll(Some((1001, 60)), None, results(1 | 1 << 6, Some(6), None)),
                update_poll(Some((1001, 99)), None, results(1 << 6, Some(1), None)),
                update_poll(None, Some(poll(0, "Again")), results(0, Some(7), None)),
            ]),
            seen.clone(),
            push(&[
                react(61, Some(3), None, reactions(0, Some(vec![recent.clone()]))),
                react(
                    98,
                    None,
                    Some(1002),
                    reactions(0, Some(vec![recent.clone()])),
                ),
                react(97, None, None, reactions(1, None)),
            ]),
            seen.clone(),
            push(&[
                react(61, None, None, reactions(0, Some(vec![recent]))),
                react(61, None, None, reactions(1, None)),
            ]),
            seen,
        ],
    );
    let poll = |media: &str| json!({"attrs":["entities:"],"author":"u:1001","date":1500,"flags":68,"id":"0/60","media":[format!("poll:500:{media}")],"tags":16384,"text":""});
    let own = |reactions: Option<&str>| {
        let mut value = json!({"attrs":["entities:"],"author":"u:1000","date":1500,"flags":64,"id":"0/61","text":"hi"});
        if let Some(reactions) = reactions {
            value["attrs"] = json!(["entities:", reactions]);
        }
        value
    };
    let counters = |reactions: i32, votes: i32| {
        json!([
            format!("- MessageCounterKind(rawValue: 2) count={reactions} confirmed=true"),
            format!("- MessageCounterKind(rawValue: 4) count={votes} confirmed=true")
        ])
    };
    let again = poll("Again:closed=false:total=7:voters=-:unseen=false");
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                [
                    poll("Closed?:closed=true:total=5:voters=1=3,2=2:unseen=false"),
                    own(None)
                ],
                counters(0, 0)
            ]),
            json!({}),
            json!([[again, own(None)], counters(0, 1)]),
            json!({}),
            json!([
                [again, own(Some("reactions:x=2:unseen=true"))],
                counters(2, 1)
            ]),
            json!({}),
            json!([
                [again, own(Some("reactions:x=2:unseen=false"))],
                counters(1, 1)
            ]),
        ]
    );
}

#[test]
fn field_updates_rewrite_views_pins_transcriptions_media_and_widgets() {
    let preview = tl(0xad628cc8, &[int(1 | 1 << 2), int(30), int(20), int(9)]);
    let full = tl(0xee479c64, &[photo_media(95, &[])]);
    let invoice = tl(
        0xf6a548d3,
        &[
            int(1 << 4),
            text("Ticket"),
            text(""),
            text("XTR"),
            long(5),
            text(""),
            preview.clone(),
        ],
    );
    let paid = tl(
        0xa8852491,
        &[long(25), list(&[preview.clone(), preview.clone()])],
    );
    let widget = tl(
        0x2238f214,
        &[
            int(1 << 3 | 1 << 4),
            int(0),
            int(0),
            data(b"w"),
            text("a"),
            long(1),
            text("b"),
        ],
    );
    let pending = tl(
        0xddf10c3b,
        &[int(0), tl(0xb0d13e47, &[int(0), long(83), int(600)])],
    );
    let loaded = tl(
        0xe89c45b2,
        &[
            int(1 << 2),
            long(83),
            text("u"),
            text("u"),
            int(0),
            text("Done"),
        ],
    );
    let gone = tl(0x211a1788, &[int(0), long(84)]);
    let web = |page: Vec<u8>, pts: i32| tl(0x7f891213, &[page, int(pts), int(1)]);
    let pin = |pinned: i32, ids: &[i32], pts: i32| {
        tl(
            0xed85eab5,
            &[int(pinned), peer_user(1001), ints(ids), int(pts), int(1)],
        )
    };
    let views = |id: i32, count: i32| tl(0xf226ac08, &[long(400), int(id), int(count)]);
    let transcription = |id: i32, pending: bool, value: &str, timed: bool| {
        let mut parts = vec![
            int(pending as i32 | (timed as i32) << 1),
            peer_user(1001),
            int(id),
            long(777),
            text(value),
        ];
        if timed {
            parts.push(list(&[tl(0x0c1032f2, &[int(0), int(100)])]));
        }
        tl(0xefbae50e, &parts)
    };
    let extended =
        |id: i32, items: Vec<Vec<u8>>| tl(0xd5a41724, &[peer_user(1001), int(id), list(&items)]);
    let widget_data = |id: i32, public: Option<&str>, chat_data: Option<&str>, pts: i32| {
        let mut parts = vec![
            int(public.is_some() as i32 | (chat_data.is_some() as i32) << 1),
            peer_user(1001),
            int(id),
        ];
        if let Some(public) = public {
            parts.push(text(public));
            parts.push(long(2));
        }
        if let Some(chat_data) = chat_data {
            parts.push(text(chat_data));
        }
        parts.extend([int(pts), int(1)]);
        tl(0xbbb078dd, &parts)
    };
    let mut setup = seeded();
    setup.push(store(
        &[
            msg(
                0,
                70,
                1002,
                peer_channel(400),
                &[(10, [int(2), int(0)].concat())],
            ),
            msg(0, 71, 1001, peer_user(1001), &[]),
            msg(0, 72, 1001, peer_user(1001), &[media(invoice)]),
            msg(0, 73, 1001, peer_user(1001), &[media(paid)]),
            msg(0, 74, 1001, peer_user(1001), &[media(widget)]),
            msg(0, 75, 1001, peer_user(1001), &[media(pending)]),
        ],
        false,
    ));
    let seen = observe(json!([
        query("messages", "u:1001"),
        query("messages", "c:400")
    ]));
    let results = run(
        setup,
        vec![
            seen.clone(),
            push(&[
                pin(1, &[71, 72, 999], 11),
                pin(1, &[71], 12),
                pin(0, &[72, 73], 13),
                views(70, 9),
                views(70, 3),
                transcription(71, true, "partial", false),
                extended(72, vec![full.clone()]),
                extended(73, vec![full.clone(), preview.clone()]),
                widget_data(74, Some("new"), Some(""), 14),
                widget_data(71, Some("x"), None, 15),
                web(loaded, 16),
                web(gone, 17),
            ]),
            seen.clone(),
            push(&[
                transcription(71, false, "final", true),
                extended(72, vec![preview.clone()]),
                extended(73, vec![preview]),
                widget_data(74, Some("new"), None, 18),
                widget_data(74, None, Some("c"), 19),
            ]),
            seen,
        ],
    );
    let entry = |id: i32, media: Option<&str>, attrs: &[&str], tags: i32| {
        let mut value = json!({"attrs":attrs,"author":"u:1001","date":1500,"flags":68,"id":format!("0/{id}"),"text":"hi"});
        if let Some(media) = media {
            value["media"] = json!([media]);
        }
        if tags != 0 {
            value["tags"] = json!(tags);
        }
        value
    };
    let plain: &[&str] = &["entities:"];
    let page: &[&str] = &["WebpagePreviewMessageAttribute", "entities:"];
    let post = |views: i32| json!([{"attrs":[format!("views:{views}"),"forwards:0","entities:"],"author":"u:1002","date":1500,"flags":68,"id":"0/70","text":"hi","thread":1}]);
    let updated = |transcription: &str, widget: &str| {
        json!([
            [
                entry(71, None, &["entities:", transcription], 1024),
                entry(72, Some("invoice:Ticket:full image:95"), plain, 0),
                entry(73, Some("paid:25:full image:95,preview 30x20 9"), plain, 0),
                entry(74, Some(widget), plain, 0),
                entry(75, Some("webpage:83:loaded:u:Done"), page, 8)
            ],
            post(9)
        ])
    };
    assert_eq!(
        results,
        vec![
            json!([
                [
                    entry(71, None, plain, 0),
                    entry(72, Some("invoice:Ticket:preview 30x20 9"), plain, 0),
                    entry(
                        73,
                        Some("paid:25:preview 30x20 9,preview 30x20 9"),
                        plain,
                        0
                    ),
                    entry(74, Some("widget:a:1:b"), plain, 0),
                    entry(75, Some("webpage:83:pending"), page, 0)
                ],
                post(2)
            ]),
            json!({"webpages":["83 webpage:83:loaded:u:Done","84 removed"]}),
            updated("transcription:777:partial:true", "widget:new:2:-"),
            json!({}),
            updated("transcription:777:final:false", "widget:new:2:c"),
        ]
    );
}

#[test]
fn deletions_and_available_minimum_drop_stored_history() {
    let photo_at = |id: i64| {
        media(photo_media(
            id,
            &[tl(0x75c78e60, &[text("m"), int(10), int(10), int(100)])],
        ))
    };
    let mut setup = seeded();
    setup.push(store(
        &[
            msg(0, 1, 1002, peer_channel(400), &[photo_at(61)]),
            msg(0, 2, 1002, peer_channel(400), &[]),
            msg(0, 3, 1002, peer_channel(400), &[]),
        ],
        false,
    ));
    setup.push(store(
        &[
            msg(0, 80, 1001, peer_user(1001), &[photo_at(62)]),
            msg(0, 81, 1001, peer_user(1001), &[]),
        ],
        false,
    ));
    let available = |min: i32| tl(0xb23fc698, &[long(400), int(min)]);
    let delete = |ids: &[i32], pts: i32| tl(0xa20db0e5, &[ints(ids), int(pts), int(1)]);
    let seen = observe(json!([
        query("messages", "c:400"),
        query("inclusion", "c:400"),
        query("messages", "u:1001"),
    ]));
    let results = run(
        setup,
        vec![
            push(&[available(2)]),
            seen.clone(),
            push(&[available(9), delete(&[80, 80, 500], 11)]),
            seen,
        ],
    );
    let post = json!({"attrs":["entities:"],"author":"u:1002","date":1500,"flags":68,"id":"0/3","text":"hi","thread":1});
    let photo = json!({"attrs":["entities:"],"author":"u:1001","date":1500,"flags":68,"id":"0/80","media":["image:62"],"tags":257,"text":"hi"});
    let kept = json!({"attrs":["entities:"],"author":"u:1001","date":1500,"flags":68,"id":"0/81","text":"hi"});
    let inclusion = json!([0, null, 1500]);
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[post], inclusion, [photo, kept]]),
            json!({"deleted":["global:80","global:80","global:500"]}),
            json!([[], inclusion, [kept]]),
        ]
    );
}
