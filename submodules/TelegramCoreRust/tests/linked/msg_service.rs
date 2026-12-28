use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_service";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn d(x: f64) -> B {
    x.to_le_bytes().to_vec()
}
fn y(data: &[u8]) -> B {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        vec![254, data.len() as u8, (data.len() >> 8) as u8, 0]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn v(items: &[B]) -> B {
    cat(&[i(0x1cb5c415), i(items.len() as u32), items.concat()])
}
fn t(id: u32, parts: &[B]) -> B {
    cat(&[i(id), parts.concat()])
}
fn tf(id: u32, flags: u32, parts: &[B]) -> B {
    cat(&[i(id), i(flags), parts.concat()])
}

fn user(id: i64) -> B {
    t(0x59511722, &[l(id)])
}
fn chat(id: i64) -> B {
    t(0x36c6019a, &[l(id)])
}
fn channel(id: i64) -> B {
    t(0xa2a5371e, &[l(id)])
}
fn entity(id: u32, offset: u32, length: u32) -> B {
    t(id, &[i(offset), i(length)])
}

fn service(peer: B, id: u32, extra: u32, action: B, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32); 8] = [
        ("from", 8),
        ("peer", 99),
        ("saved", 28),
        ("reply", 3),
        ("date", 99),
        ("action", 99),
        ("reactions", 20),
        ("ttl", 25),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = extra;
    let mut body = vec![];
    for (name, bit) in order {
        if name == "peer" {
            body.push(peer.clone());
        } else if name == "action" {
            body.push(action.clone());
        } else if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            if bit < 32 {
                flags |= 1 << bit;
            }
            body.push(value.clone());
        } else if name == "date" {
            body.push(i(100));
        }
    }
    cat(&[i(0x7a800e0a), i(flags), i(id), body.concat()])
}

fn header(extra: u32, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32); 11] = [
        ("msg", 4),
        ("peer", 0),
        ("fwd", 5),
        ("media", 8),
        ("top", 1),
        ("quote", 6),
        ("quoteEntities", 7),
        ("offset", 10),
        ("todo", 11),
        ("poll", 12),
        ("rich", 14),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = extra;
    let mut body = vec![];
    for (name, bit) in order {
        if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            flags |= 1 << bit;
            body.push(value.clone());
        }
    }
    cat(&[i(0xddb5ab75), i(flags), body.concat()])
}
fn story_header(peer: B, story: u32) -> B {
    t(0x0e5af939, &[peer, i(story)])
}

fn forward(extra: u32, date: u32, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32); 12] = [
        ("from", 0),
        ("name", 5),
        ("date", 99),
        ("post", 2),
        ("author", 3),
        ("savedPeer", 4),
        ("savedMsg", 4),
        ("savedFrom", 8),
        ("savedName", 9),
        ("savedDate", 10),
        ("psa", 6),
        ("", 99),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = extra;
    let mut body = vec![];
    for (name, bit) in order {
        if name == "date" {
            body.push(i(date));
        } else if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            flags |= 1 << bit;
            body.push(value.clone());
        }
    }
    cat(&[i(0x4e4df4bb), i(flags), body.concat()])
}

fn photo(id: i64) -> B {
    tf(
        0xfb197a65,
        0,
        &[
            l(id),
            l(1),
            y(&[1, 2]),
            i(3),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn document(id: i64, mime: &str, attributes: &[B]) -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[
            l(id),
            l(1),
            y(&[]),
            i(3),
            s(mime),
            l(9),
            i(2),
            v(attributes),
        ],
    )
}
fn video(flags: u32) -> B {
    tf(0x34b22519, flags, &[d(2.0), i(4), i(5)])
}
fn media_document(flags: u32, opt: &[B]) -> B {
    tf(0x52d8ccd9, flags, opt)
}
fn observe(op: &str, bytes: B, forum: bool) -> Value {
    json!({"op":op,"bytes":bytes,"forum":forum})
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}

fn photo_dump(id: i64) -> String {
    format!("TelegramMediaImage(imageId=m0:{id},representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId={id},accessHash=1,sizeSpec='x',size=30,fileReference=x0102),typeHint=generic)],reference=cloud(imageId={id},accessHash=1,fileReference=x0102),flags=0)")
}
fn expand(text: &str) -> String {
    let mut out = text.to_string();
    for id in [1, 8, 100] {
        out = out.replace(&format!("$P{id};"), &photo_dump(id));
    }
    for id in [2, 5, 200, 201] {
        let head = format!("TelegramMediaFile(fileId=m5:{id},resource=CloudDocumentMediaResource(datacenterId=2,fileId={id},accessHash=1,size=9,fileReference=x),mimeType=");
        out = out.replace(&format!("$F{id};"), &head);
    }
    out
}

fn m(peer: &str, peers: &str, replies: &str, stored: &[&str]) -> Value {
    let stored: Vec<String> = stored.iter().map(|x| expand(x)).collect();
    json!({"peer":peer,"peers":peers,"replies":replies,"stored":stored})
}

fn e(peers: &str, stored: &[&str]) -> Value {
    let stored: Vec<String> = stored.iter().map(|x| expand(x)).collect();
    json!({"peers":peers,"stored":stored})
}
fn cases_c() -> Vec<Value> {
    let u = user(10);
    let c = channel(30);
    let mut list = vec![];
    let pin = i(0x94bd38ed);
    let edit = tf(0xc0944820, 1, &[s("n")]);
    let create = tf(0x0d999256, 0, &[s("t"), i(5)]);
    let svc = |peer: &B, extra: u32, action: &B, opt: &[(&str, B)], forum: bool| {
        observe(
            "message",
            service(peer.clone(), 80, extra, action.clone(), opt),
            forum,
        )
    };
    let head = |opt: &[(&str, B)]| header(0, opt);
    list.push(svc(
        &c,
        0,
        &pin,
        &[
            ("saved", user(17)),
            ("reply", head(&[("msg", i(50)), ("todo", i(2))])),
        ],
        false,
    ));
    list.push(svc(
        &c,
        0,
        &pin,
        &[
            ("saved", user(17)),
            (
                "reply",
                head(&[("msg", i(50)), ("peer", channel(31)), ("poll", y(&[4]))]),
            ),
        ],
        false,
    ));
    list.push(svc(
        &c,
        0,
        &pin,
        &[
            ("saved", user(17)),
            (
                "reply",
                head(&[("fwd", forward(0, 70, &[("name", s("z"))]))]),
            ),
        ],
        false,
    ));
    list.push(svc(
        &c,
        0,
        &pin,
        &[("saved", user(17)), ("reply", story_header(channel(33), 9))],
        false,
    ));
    list.push(svc(
        &u,
        0,
        &pin,
        &[("saved", user(17)), ("reply", head(&[("msg", i(50))]))],
        false,
    ));
    for (peer, action, reply, forum) in [
        (&c, &pin, head(&[("msg", i(50)), ("top", i(40))]), false),
        (
            &c,
            &pin,
            head(&[("msg", i(50)), ("top", i(40)), ("peer", channel(31))]),
            false,
        ),
        (&c, &pin, head(&[("msg", i(50)), ("todo", i(2))]), false),
        (&u, &pin, head(&[("msg", i(50)), ("poll", y(&[4]))]), false),
        (&c, &edit, head(&[("msg", i(50)), ("top", i(40))]), true),
        (
            &c,
            &pin,
            head(&[("fwd", forward(0, 70, &[("name", s("z"))]))]),
            false,
        ),
        (&c, &pin, head(&[("top", i(40))]), true),
        (&c, &pin, head(&[("top", i(40))]), false),
        (&u, &pin, story_header(channel(33), 9), false),
    ] {
        list.push(svc(peer, 0, action, &[("reply", reply)], forum));
    }
    list.push(svc(&c, 0, &create, &[], true));
    list.push(svc(&c, 0, &pin, &[("from", user(11))], false));
    let reactions = tf(0x0a339f0b, 0, &[v(&[])]);
    list.push(svc(
        &u,
        2 | (1 << 4)
            | (1 << 5)
            | (1 << 9)
            | (1 << 13)
            | (1 << 18)
            | (1 << 19)
            | (1 << 26)
            | (1 << 27),
        &pin,
        &[("reactions", reactions), ("ttl", i(60))],
        false,
    ));
    list.push(svc(&u, 1 << 4, &pin, &[], false));
    list.push(svc(&u, 1 << 13, &pin, &[], false));
    list.push(observe("message", t(0x90a6ca84, &[i(0), i(5)]), false));
    list.push(observe(
        "message",
        tf(0x90a6ca84, 1, &[i(5), channel(30)]),
        false,
    ));

    let eph = |flags: u32, parts: &[B]| observe("ephemeral", tf(0xfb9b5858, flags, parts), false);
    list.push(eph(
        1 | 2 | 4 | 8 | 16 | 64 | 128 | 256 | 512 | 1024 | 2048 | 4096,
        &[
            i(9),
            user(10),
            channel(30),
            l(1000),
            i(7),
            i(100),
            s("e"),
            v(&[entity(0x6ed02538, 0, 1)]),
            tf(0xe216eb63, 1 | 4 | 8, &[photo(1), i(60)]),
            tf(0xb2b15770, 0, &[v(&[])]),
            header(
                (1 << 9) | (1 << 13),
                &[
                    ("msg", i(50)),
                    ("fwd", forward(0, 70, &[("name", s("n"))])),
                    ("top", i(40)),
                    ("quote", s("q")),
                    ("todo", i(3)),
                ],
            ),
            tf(0xbaf39d8b, 0, &[v(&[]), v(&[]), v(&[])]),
            l(77),
            i(33),
        ],
    ));
    list.push(eph(
        32 | 512 | 64 | 2048,
        &[
            i(10),
            user(10),
            channel(30),
            l(0),
            i(100),
            s("w"),
            header(0, &[("msg", i(50)), ("peer", chat(21)), ("poll", y(&[2]))]),
            i(34),
        ],
    ));
    list.push(eph(
        8,
        &[
            i(11),
            user(10),
            l(1000),
            i(100),
            s(""),
            media_document(
                1 | 8 | 1024,
                &[document(2, "video/mp4", &[video(0)]), i(12)],
            ),
        ],
    ));
    list.push(eph(
        8,
        &[
            i(12),
            user(10),
            l(1000),
            i(100),
            s(""),
            tf(0xddf10c3b, 16, &[tf(0xb0d13e47, 0, &[l(3), i(4)])]),
        ],
    ));
    list.push(eph(
        64,
        &[
            i(13),
            user(10),
            l(1000),
            i(100),
            s(""),
            story_header(channel(33), 9),
        ],
    ));
    list.push(eph(
        8,
        &[i(14), user(10), l(1000), i(100), s(""), i(0x3ded6320)],
    ));
    list.push(eph(32, &[i(15), user(10), l(1000), i(100), s("")]));
    list.push(json!({"op":"ephemeral","namespace":0,"bytes":tf(0xfb9b5858, 1, &[i(16), user(1000), l(10), i(100), s("")])}));

    list
}

#[test]
fn service_messages_resolve_threads_replies_and_notification_flags() {
    check(
        cases_c().drain(..21).collect(),
        vec![
            m(
                r"c30",
                r"c30 u17",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=17 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,innerSubject=todoItem(2))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30 u17",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c31_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=17 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c31_0_50,innerSubject=pollOption(x04))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30 u17",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=17 author=c30 text=''",
                    r"QuotedReplyMessageAttribute(authorName='z')",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30 u17",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=17 author=c30 text=''",
                    r"ReplyStoryAttribute(storyId=StoryId(peerId=c33,id=9))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10 u17",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={u10_0_50:u10_0_80}) -",
                &[
                    r"u10_0_80 time=100 flags=68 tags=0/0/0 thread=17 author=u10 text=''",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=40 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_40)",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c31_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c31_0_50,threadMessageId=c31_0_40)",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=50 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_50,innerSubject=todoItem(2))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={u10_0_50:u10_0_80}) -",
                &[
                    r"u10_0_80 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ReplyMessageAttribute(messageId=u10_0_50,innerSubject=pollOption(x04))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_80}) -",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=50 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_40)",
                    r"TelegramMediaAction(action=topicEdited(components=[title('n')]))",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"QuotedReplyMessageAttribute(authorName='z')",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=40 author=c30 text=''",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_80 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ReplyStoryAttribute(storyId=StoryId(peerId=c33,id=9))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=80 author=c30 text=''",
                    r"TelegramMediaAction(action=topicCreated(title='t',iconColor=5))",
                ],
            ),
            m(
                r"c30",
                r"c30 u11",
                r"-",
                &[
                    r"c30_0_80 time=100 flags=68 tags=0/0/0 thread=1 author=u11 text=''",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_80 time=100 flags=3776 tags=0/0/0 author=u10 text=''",
                    r"ContentRequiresValidationMessageAttribute()",
                    r"ReactionsMessageAttribute()",
                    r"ConsumablePersonalMentionMessageAttribute()",
                    r"NotificationInfoMessageAttribute(flags=3)",
                    r"AutoremoveTimeoutMessageAttribute(timeout=60,countdownBeginTime=100,automaticTimestampBasedAttribute=(0,160))",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_80 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ConsumablePersonalMentionMessageAttribute(consumed=true)",
                    r"NotificationInfoMessageAttribute(flags=2)",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_80 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"NotificationInfoMessageAttribute(flags=1)",
                    r"TelegramMediaAction(action=pinnedMessageUpdated)",
                ],
            ),
            m(r"-", r"", r"-", &[]),
            m(r"c30", r"", r"-", &[]),
        ],
    );
}

#[test]
fn ephemeral_messages_choose_namespace_author_and_attributes() {
    check(
        cases_c().drain(21..29).collect(),
        vec![
            e(
                r"c30",
                &[
                    r"c30_8_9 time=100 flags=0 tags=0/0/0 thread=7 author=u10 text='e'",
                    r"EphemeralMessageAttribute(receiverId=1000,anchorMessageId=c30_0_33,isForwardingDisabled=true)",
                    r"AutoclearTimeoutMessageAttribute(timeout=60)",
                    r"MediaSpoilerMessageAttribute()",
                    r"ReplyMessageAttribute(messageId=c30_7_50,threadMessageId=c30_0_40,quote=EngineMessageReplyQuote(text='q'),isQuote=true,innerSubject=todoItem(3))",
                    r"QuotedReplyMessageAttribute(authorName='n',quote=EngineMessageReplyQuote(text='q'),isQuote=true)",
                    r"TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..1,type=Url)])",
                    r"ReplyMarkupMessageAttribute(flags=8)",
                    r"RichTextMessageAttribute(instantPage=InstantPage(isComplete=true,url=''))",
                    r"InvertMediaMessageAttribute()",
                    r"$P1;",
                ],
            ),
            e(
                r"c30",
                &[
                    r"c30_9_10 time=101 flags=4 tags=0/0/0 author=c30 text='w'",
                    r"EphemeralMessageAttribute(receiverId=0,isWelcomeTemplate=true)",
                    r"ReplyMessageAttribute(messageId=g21_0_50,innerSubject=pollOption(x02))",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            e(
                r"u10",
                &[
                    r"u10_7_11 time=101 flags=4 tags=0/0/0 author=u10 text=''",
                    r"EphemeralMessageAttribute(receiverId=1000)",
                    r"NonPremiumMessageAttribute()",
                    r"ForwardVideoTimestampAttribute(timestamp=12)",
                    r"TextEntitiesMessageAttribute()",
                    r"$F2;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])",
                ],
            ),
            e(
                r"u10",
                &[
                    r"u10_7_12 time=101 flags=4 tags=0/0/0 author=u10 text=''",
                    r"EphemeralMessageAttribute(receiverId=1000)",
                    r"WebpagePreviewMessageAttribute(isSafe=true)",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWebpage(webpageId=m6:3,content=Pending(4))",
                ],
            ),
            e(
                r"u10",
                &[
                    r"u10_7_13 time=101 flags=4 tags=0/0/0 author=u10 text=''",
                    r"EphemeralMessageAttribute(receiverId=1000)",
                    r"ReplyStoryAttribute(storyId=StoryId(peerId=c33,id=9))",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            e(
                r"u10",
                &[
                    r"u10_7_14 time=101 flags=4 tags=0/0/0 author=u10 text=''",
                    r"EphemeralMessageAttribute(receiverId=1000)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            e(r"", &[]),
            e(
                r"u10",
                &[
                    r"u10_0_16 time=100 flags=0 tags=0/0/0 author=u1000 text=''",
                    r"EphemeralMessageAttribute(receiverId=10)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
        ],
    );
}
