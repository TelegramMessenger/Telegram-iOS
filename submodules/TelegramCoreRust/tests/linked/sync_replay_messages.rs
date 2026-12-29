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

fn peer_chat(id: i64) -> Vec<u8> {
    tl(0x36c6019a, &[long(id)])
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

const FUTURE: i32 = 2_000_000_000;

#[derive(Default)]
struct Message {
    flags: i32,
    flags2: i32,
    id: i32,
    from: Option<Vec<u8>>,
    peer: Vec<u8>,
    date: i32,
    body: String,
    media: Option<Vec<u8>>,
    edited: Option<i32>,
    report_until: Option<i32>,
}

impl Message {
    fn wire(self) -> Vec<u8> {
        let mut flags = self.flags;
        let mut flags2 = self.flags2;
        if self.from.is_some() {
            flags |= 1 << 8;
        }
        if self.media.is_some() {
            flags |= 1 << 9;
        }
        if self.edited.is_some() {
            flags |= 1 << 15;
        }
        if self.report_until.is_some() {
            flags2 |= 1 << 5;
        }
        let mut parts = vec![int(flags), int(flags2), int(self.id)];
        parts.extend(self.from);
        parts.push(self.peer);
        parts.push(int(self.date));
        parts.push(text(&self.body));
        parts.extend(self.media);
        parts.extend(self.edited.map(int));
        parts.extend(self.report_until.map(int));
        tl(0xf901a47e, &parts)
    }
}

fn message(id: i32, peer: Vec<u8>, from: i64, body: &str) -> Message {
    Message {
        id,
        peer,
        from: Some(peer_user(from)),
        date: 1500,
        body: body.to_string(),
        ..Default::default()
    }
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

fn seeded() -> Vec<Value> {
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[
            hex(user(1000, "Me")),
            hex(user(1001, "Ann")),
            hex(user(1002, "Bob")),
        ],"chats":[
            hex(channel(400, "News", 1 << 5)),
            hex(channel(401, "Forum", 1 << 8 | 1 << 30)),
        ]}),
        json!({"op":"include","peers":["u:1000","u:1001","u:1002","c:400","c:401"]}),
    ]
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_messages", &[json!({"steps":all_steps})]);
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
fn service_notifications_become_local_messages_once_per_date() {
    let notification =
        |flags: i32, date: i32, kind: &str, body: &str, media: Vec<u8>, entities: &[Vec<u8>]| {
            let mut parts = vec![int(flags)];
            if flags & 2 != 0 {
                parts.push(int(date));
            }
            parts.extend([text(kind), text(body), media, list(entities)]);
            tl(0xebe46819, &parts)
        };
    let empty = tl(0x3ded6320, &[]);
    let video = tl(
        0x52d8ccd9,
        &[
            int(1 | 1 << 2 | 1 << 3 | 1 << 4 | 1 << 10),
            document(81, &[]),
            int(7),
            int(30),
        ],
    );
    let page = tl(
        0xddf10c3b,
        &[
            int(1 | 1 << 3 | 1 << 4),
            tl(0xb0d13e47, &[int(0), long(82), int(600)]),
        ],
    );
    let bold = tl(0xbd610bc9, &[int(0), int(3)]);
    let seen = observe(json!([
        query("messages", "u:777000"),
        query("peer", "u:777000")
    ]));
    let results = run(
        seeded(),
        vec![
            push(&[
                notification(1, 0, "AUTH_KEY_DROP_DUPLICATE", "bye", empty.clone(), &[]),
                notification(1, 0, "news", "hello", empty.clone(), &[]),
                notification(0, 0, "news", "nowhere", empty.clone(), &[]),
                notification(2, 500, "auth123_456", "new login", video, &[bold]),
                notification(2, 501, "authbad", "page", page, &[]),
                notification(2, 502, "news", "plain", empty.clone(), &[]),
            ]),
            seen.clone(),
            push(&[
                notification(2, 500, "news", "again", empty.clone(), &[]),
                notification(2, 503, "news", "later", empty, &[]),
            ]),
            seen,
        ],
    );
    let telegram = json!({"emoji":null,"phone":null,"premium":false,"title":"Telegram Notifications","usernames":[]});
    let stored = |id: i32, date: i32, body: &str| json!({"author":"u:777000","date":date,"flags":4,"id":format!("1/{id}"),"text":body});
    let login = json!({"attrs":["entities:0-3 Bold","autoclear:30","ForwardVideoTimestampAttribute","NonPremiumMessageAttribute","MediaSpoilerMessageAttribute","auth:123:456"],"author":"u:777000","date":500,"flags":4,"id":"1/1","media":["file:81"],"text":"new login"});
    let web = json!({"attrs":["WebpagePreviewMessageAttribute"],"author":"u:777000","date":501,"flags":4,"id":"1/2","media":["webpage:82:pending"],"text":"page"});
    let typing = json!({"typing":["u:777000 global u:777000 none"]});
    assert_eq!(
        results,
        vec![
            typing.clone(),
            json!([[login, web, stored(3, 502, "plain")], telegram]),
            typing,
            json!([
                [login, web, stored(3, 502, "plain"), stored(4, 503, "later")],
                telegram
            ]),
        ]
    );
}

#[test]
fn new_and_edited_messages_report_delivery_and_history_clears() {
    let cached_size = tl(0x021e1ad6, &[text("m"), int(10), int(10), data(&[1, 2, 3])]);
    let story = tl(
        0x53a1f8f1,
        &[
            int(0),
            int(5),
            int(100),
            int(2_100_000_000),
            photo_media(91, &[cached_size.clone()]),
        ],
    );
    let story_media = tl(0x68cb6283, &[int(1), peer_user(1002), int(5), story]);
    let incoming = |id: i32, media: Vec<u8>, until: Option<i32>| {
        let mut value = message(id, peer_user(1001), 1001, "look");
        value.media = Some(media);
        value.report_until = until;
        value.wire()
    };
    let new = |wire: Vec<u8>, pts: i32| tl(0x1f2b0afd, &[wire, int(pts), int(1)]);
    let edit = |wire: Vec<u8>, pts: i32| tl(0xe40370a3, &[wire, int(pts), int(1)]);
    let cleared = tl(
        0x7a800e0a,
        &[
            int(1 << 8),
            int(11),
            peer_user(1001),
            peer_user(1001),
            int(1500),
            tl(0x9fbab604, &[]),
        ],
    );
    let mut edited = message(12, peer_user(1001), 1001, "newer");
    edited.media = Some(photo_media(93, &[cached_size.clone()]));
    edited.edited = Some(1600);
    let mut edited_story = message(13, peer_user(1001), 1001, "newer story");
    edited_story.media = Some(story_media.clone());
    edited_story.edited = Some(1600);
    let results = run(
        seeded(),
        vec![
            json!({"op":"readState","peer":"u:1001","value":[0,0,0,0,0]}),
            push(&[
                new(
                    incoming(11, photo_media(92, &[cached_size]), Some(FUTURE)),
                    11,
                ),
                new(incoming(12, photo_media(93, &[]), Some(1000)), 12),
                new(incoming(13, story_media, None), 13),
            ]),
            observe(json!([
                query("messages", "u:1001"),
                query("readState", "u:1001")
            ])),
            push(&[
                edit(cleared, 14),
                edit(edited.wire(), 15),
                edit(edited_story.wire(), 16),
            ]),
            observe(json!([
                query("messages", "u:1001"),
                query("readState", "u:1001")
            ])),
        ],
    );
    let plain = |id: i32, kind: &str, media: &str| {
        let mut value = json!({"attrs":["ReportDeliveryMessageAttribute","entities:"],"author":"u:1001","date":1500,"flags":68,"id":format!("0/{id}"),"media":[media],"text":"look"});
        if !kind.is_empty() {
            value["tags"] = json!(257);
        }
        value
    };
    let edited = |id: i32, media: &str, body: &str| json!({"attrs":["edited:1600:false","entities:"],"author":"u:1001","date":1500,"flags":68,"id":format!("0/{id}"),"media":[media],"text":body});
    let mut edited_photo = edited(12, "image:93", "newer");
    edited_photo["tags"] = json!(257);
    assert_eq!(
        results,
        vec![
            Value::Null,
            json!({
                "added":["u:1001/0/11","u:1001/0/12","u:1001/0/13"],
                "reportDelivery":["u:1001/0/11"],
                "typing":["u:1001 global u:1001 none"]
            }),
            json!([
                [
                    plain(11, "photo", "image:92"),
                    plain(12, "photo", "image:93"),
                    {"attrs":["entities:"],"author":"u:1001","date":1500,"flags":68,"id":"0/13","media":["TelegramMediaStory"],"text":"look"}
                ],
                [[0, 0, 0, 0, 3, false]]
            ]),
            json!({}),
            json!([
                [
                    {"author":"u:1001","date":1500,"flags":68,"id":"0/11","media":["action:historyCleared"],"text":""},
                    edited_photo,
                    edited(13, "TelegramMediaStory", "newer story")
                ],
                [[0, 11, 0, 0, 2, false]]
            ]),
        ]
    );
}

#[test]
fn server_drafts_apply_only_over_older_local_drafts() {
    let style =
        |flags: i32, tone: &str| tl(0xa82101f0, &[int(flags | 1), tl(0x1fe9a9bf, &[text(tone)])]);
    let draft = |date: i32, body: &str, style: Option<Vec<u8>>| {
        let mut parts = vec![
            int(if style.is_some() { 1 << 10 } else { 0 }),
            text(body),
            int(date),
        ];
        parts.extend(style);
        tl(0x9cb1d4fa, &parts)
    };
    let cleared = |date: Option<i32>, style: Option<Vec<u8>>| {
        let mut parts = vec![int(date.is_some() as i32 | (style.is_some() as i32) << 1)];
        parts.extend(date.map(int));
        parts.extend(style);
        tl(0x22c44bc8, &parts)
    };
    let update = |peer: Vec<u8>, topic: Option<i32>, saved: Option<Vec<u8>>, draft: Vec<u8>| {
        let mut parts = vec![
            int(topic.is_some() as i32 | (saved.is_some() as i32) << 1),
            peer,
        ];
        parts.extend(topic.map(int));
        parts.extend(saved);
        parts.push(draft);
        tl(0xedfc111e, &parts)
    };
    let seen = observe(json!([
        query("draft", "u:1001"),
        query("composeStyle", "u:1001"),
        {"kind":"draft","peer":"c:401","thread":5},
        {"kind":"draft","peer":"u:1000","thread":1002},
    ]));
    let topic = hex(tl(
        0xf901a47e,
        &[
            int(1 << 3 | 1 << 8),
            int(0),
            int(50),
            peer_user(1001),
            peer_channel(401),
            tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(5)]),
            int(1500),
            text("in topic"),
        ],
    ));
    let mut setup = seeded();
    setup.push(json!({"op":"messages","forum":true,"wire":[topic]}));
    setup.push(json!({"op":"thread","peer":"c:401","thread":5,"value":[0,0,0,0]}));
    let results = run(
        setup,
        vec![
            push(&[
                update(
                    peer_user(1001),
                    None,
                    None,
                    draft(3000, "first", Some(style(1 << 2, "formal"))),
                ),
                update(
                    peer_channel(401),
                    Some(5),
                    None,
                    draft(3000, "topic", Some(style(0, "ignored"))),
                ),
                update(
                    peer_user(1000),
                    None,
                    Some(peer_user(1002)),
                    draft(3000, "saved", None),
                ),
            ]),
            seen.clone(),
            push(&[update(
                peer_user(1001),
                None,
                None,
                draft(2000, "older", None),
            )]),
            seen.clone(),
            push(&[update(
                peer_user(1001),
                None,
                None,
                cleared(None, Some(style(1 << 3, "casual"))),
            )]),
            seen.clone(),
            push(&[update(
                peer_user(1001),
                None,
                None,
                cleared(Some(3500), None),
            )]),
            seen.clone(),
            push(&[update(
                peer_user(1001),
                None,
                None,
                draft(3400, "stale", None),
            )]),
            seen.clone(),
            push(&[update(
                peer_user(1001),
                None,
                None,
                draft(3600, "fresh", None),
            )]),
            seen,
        ],
    );
    let drafts = |first: Value, style: Value| {
        json!([first, style, ["topic 3000", 3000], ["saved 3000", 3000]])
    };
    let first = json!(["first 3000", 3000]);
    let formal = json!("AiComposeChatStyle(tone: Optional(AiComposeChatStyle.Tone.standard(\"formal\")), toLanguage: nil, emojify: true, proofread: false)");
    let casual = json!("AiComposeChatStyle(tone: Optional(AiComposeChatStyle.Tone.standard(\"casual\")), toLanguage: nil, emojify: false, proofread: true)");
    assert_eq!(
        results,
        vec![
            json!({}),
            drafts(first.clone(), formal),
            json!({}),
            drafts(first.clone(), Value::Null),
            json!({}),
            drafts(first, casual),
            json!({}),
            drafts(json!([null, 3500]), Value::Null),
            json!({}),
            drafts(json!([null, 3500]), Value::Null),
            json!({}),
            drafts(json!(["fresh 3600", 3600]), Value::Null),
        ]
    );
}

#[test]
fn scheduled_and_quick_reply_messages_replace_and_delete_by_id() {
    let scheduled = |id: i32, body: &str| {
        tl(
            0x39a51dfb,
            &[message(id, peer_user(1001), 1000, body).wire()],
        )
    };
    let quick = |id: i32, body: &str| {
        let mut value = message(id, peer_user(1000), 1000, body);
        value.flags |= 1 << 30;
        let mut wire = value.wire();
        wire.extend(int(4));
        tl(0x3e050d0f, &[wire])
    };
    let delete_scheduled = |ids: &[i32], sent: Option<&[i32]>| {
        let mut parts = vec![int(sent.is_some() as i32), peer_user(1001), ints(ids)];
        parts.extend(sent.map(ints));
        tl(0xf2a71983, &parts)
    };
    let delete_quick = tl(0x566fe7cd, &[int(4), ints(&[31])]);
    let id = tl(0x4e90bfd6, &[int(70), long(99)]);
    let seen = observe(json!([
        query("messages", "u:1001"),
        query("messages", "u:1000")
    ]));
    let results = run(
        seeded(),
        vec![
            push(&[
                scheduled(21, "soon"),
                scheduled(22, "later"),
                quick(31, "hi"),
                quick(32, "bye"),
            ]),
            seen.clone(),
            push(&[scheduled(21, "sooner"), quick(31, "hey")]),
            seen.clone(),
            push(&[
                delete_scheduled(&[21], Some(&[41])),
                delete_scheduled(&[22], None),
                delete_quick,
                id,
            ]),
            seen,
        ],
    );
    let entry = |id: &str, body: &str, thread: Option<i64>| {
        let mut value = json!({"attrs":["entities:"],"author":"u:1000","date":1500,"flags":68,"id":id,"text":body});
        if let Some(thread) = thread {
            value["thread"] = json!(thread);
        }
        value
    };
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                [entry("3/21", "soon", None), entry("3/22", "later", None)],
                [entry("5/31", "hi", Some(4)), entry("5/32", "bye", Some(4))]
            ]),
            json!({}),
            json!([
                [entry("3/21", "sooner", None), entry("3/22", "later", None)],
                [entry("5/31", "hey", Some(4)), entry("5/32", "bye", Some(4))]
            ]),
            json!({
                "deleted":["u:1001/3/21","u:1001/3/22","u:1000/5/31"],
                "sentScheduled":["u:1001/0/41"]
            }),
            json!([[], [entry("5/32", "bye", Some(4))]]),
        ]
    );
}

#[test]
fn ephemeral_messages_replace_their_anchor_until_deleted() {
    let ephemeral = |id: i32, anchor: Option<i32>, body: &str| {
        let mut flags = 1 << 9;
        if anchor.is_some() {
            flags |= 1 << 11;
        }
        let mut parts = vec![
            int(flags),
            int(id),
            peer_user(1001),
            peer_channel(401),
            long(1000),
            int(1500),
            text(body),
        ];
        parts.extend(anchor.map(int));
        tl(0xfb9b5858, &parts)
    };
    let new = |wire: Vec<u8>| tl(0x20bcbba1, &[wire]);
    let edit = |wire: Vec<u8>| tl(0x4bbb8f01, &[wire]);
    let delete = |ids: &[i32]| tl(0x56dbfcf8, &[peer_channel(401), ints(ids)]);
    let seen = observe(json!([query("messages", "c:401")]));
    let mut setup = seeded();
    setup.push(json!({"op":"messages","wire":[hex(message(50, peer_channel(401), 1001, "anchor").wire())]}));
    let results = run(
        setup,
        vec![
            push(&[
                new(ephemeral(1, Some(50), "one")),
                new(ephemeral(2, None, "loose")),
                new(ephemeral(3, Some(99), "orphan")),
            ]),
            seen.clone(),
            push(&[
                new(ephemeral(4, Some(50), "two")),
                edit(ephemeral(4, Some(50), "two edited")),
                edit(ephemeral(2, None, "loose edited")),
                edit(ephemeral(5, None, "never stored")),
            ]),
            seen.clone(),
            push(&[delete(&[4])]),
            seen.clone(),
            push(&[new(ephemeral(4, Some(50), "again"))]),
            seen.clone(),
            push(&[new(ephemeral(6, Some(50), "three")), delete(&[2, 77])]),
            seen,
        ],
    );
    let anchor = |state: &str, id: i32| json!({"attrs":["entities:",format!("replacement:{state}:c:401/8/{id}")],"author":"u:1001","date":1500,"flags":68,"id":"0/50","text":"anchor","thread":1});
    let replacement = |id: &str, body: &str| json!({"attrs":["EphemeralMessageAttribute","entities:"],"author":"u:1001","date":1501,"flags":4,"id":id,"text":body});
    let loose = replacement("7/2", "loose edited");
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[
                anchor("active", 1),
                replacement("7/2", "loose"),
                replacement("8/1", "one")
            ]]),
            json!({}),
            json!([[anchor("active", 4), loose, replacement("8/4", "two edited")]]),
            json!({}),
            json!([[anchor("reverted", 4), loose]]),
            json!({}),
            json!([[anchor("reverted", 4), loose]]),
            json!({}),
            json!([[anchor("active", 6), replacement("8/6", "three")]]),
        ]
    );
}
