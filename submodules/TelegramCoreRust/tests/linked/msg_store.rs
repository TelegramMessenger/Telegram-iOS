use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_store";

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
fn twe(text: &str, entities: &[B]) -> B {
    t(0x751f3146, &[s(text), v(entities)])
}

fn message(peer: B, id: u32, extra: u32, extra2: u32, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32, u32); 35] = [
        ("from", 0, 8),
        ("boosts", 0, 29),
        ("rank", 1, 12),
        ("peer", 9, 0),
        ("saved", 0, 28),
        ("fwd", 0, 2),
        ("via", 0, 11),
        ("biz", 1, 0),
        ("guest", 1, 19),
        ("reply", 0, 3),
        ("date", 9, 0),
        ("text", 9, 0),
        ("media", 0, 9),
        ("markup", 0, 6),
        ("entities", 0, 7),
        ("views", 0, 10),
        ("replies", 0, 23),
        ("edit", 0, 15),
        ("author", 0, 16),
        ("group", 0, 17),
        ("reactions", 0, 20),
        ("restriction", 0, 22),
        ("ttl", 0, 25),
        ("quick", 0, 30),
        ("effect", 1, 2),
        ("fact", 1, 3),
        ("report", 1, 5),
        ("paid", 1, 6),
        ("suggested", 1, 7),
        ("repeat", 1, 10),
        ("summary", 1, 11),
        ("rich", 1, 13),
        ("", 9, 0),
        ("", 9, 0),
        ("", 9, 0),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = [extra, extra2];
    let mut body = vec![];
    for (name, word, bit) in order {
        if name == "peer" {
            body.push(peer.clone());
        } else if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            if word < 2 {
                flags[word as usize] |= 1 << bit;
            }
            body.push(value.clone());
        } else if name == "date" {
            body.push(i(100));
        } else if name == "text" {
            body.push(s(""));
        }
    }
    cat(&[
        i(0xf901a47e),
        i(flags[0]),
        i(flags[1]),
        i(id),
        body.concat(),
    ])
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

fn geo() -> B {
    tf(0xb2a2f663, 0, &[d(2.5), d(-1.5), l(77)])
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
fn cases_a() -> Vec<Value> {
    let u = user(10);
    let g = chat(20);
    let c = channel(30);
    let msg = |p: &B, id: u32, extra: u32, extra2: u32, opt: &[(&str, B)], forum: bool| {
        observe("message", message(p.clone(), id, extra, extra2, opt), forum)
    };
    let mut list = vec![];
    let entities = v(&[
        entity(0xbb92ba95, 0, 1),
        entity(0xfa04579d, 1, 1),
        entity(0x6f635b0d, 2, 1),
        entity(0x6cef8ac7, 3, 1),
        entity(0x6ed02538, 4, 1),
        entity(0x64e475c2, 5, 1),
        entity(0xbd610bc9, 6, 1),
        entity(0x826f8b60, 7, 1),
        entity(0x28a20571, 8, 1),
        t(0x73924be0, &[i(9), i(1), s("rs")]),
        t(0x76a6d327, &[i(10), i(1), s("u.test")]),
        t(0xdc7b1140, &[i(11), i(1), l(41)]),
        entity(0x9b69e34b, 12, 1),
        entity(0x4c4e743f, 13, 1),
        entity(0x9c4e7e8b, 14, 1),
        entity(0xbf0693d4, 15, 1),
        entity(0x761e6af4, 16, 1),
        entity(0x32ca960f, 17, 1),
        t(0xc8cf05f8, &[i(18), i(1), l(555)]),
        tf(0xf1ccaaac, 1, &[i(19), i(1)]),
        tf(0xf1ccaaac, 0, &[i(20), i(1)]),
        entity(0xfdabbfcd, 21, 2),
        entity(0xfdabbfcd, 23, 0),
        tf(0x904ac7c7, 0, &[i(24), i(1), i(5)]),
        tf(0x904ac7c7, 1, &[i(25), i(1), i(6)]),
        tf(0x904ac7c7, 2 | 8 | 32, &[i(26), i(1), i(7)]),
        tf(0x904ac7c7, 4 | 16, &[i(27), i(1), i(8)]),
        tf(0x904ac7c7, 32, &[i(28), i(1), i(9)]),
        entity(0x71777116, 29, 1),
        entity(0x652c1c5, 30, 1),
        t(0xc6c1e5a7, &[i(31), i(1), s("o")]),
    ]);
    list.push(msg(
        &u,
        1,
        0,
        0,
        &[("text", s("t")), ("entities", entities)],
        false,
    ));
    list.push(msg(
        &g,
        2,
        (1 << 1) | (1 << 21) | (1 << 24),
        1 << 8,
        &[
            ("from", user(11)),
            ("boosts", i(3)),
            ("rank", s("boss")),
            ("via", l(12)),
            ("biz", l(13)),
            ("guest", user(14)),
            ("views", cat(&[i(15), i(16)])),
            ("edit", i(200)),
            ("author", s("sig")),
            ("group", l(99)),
            (
                "restriction",
                v(&[t(0xd072acb4, &[s("ios"), s("porn"), s("no")])]),
            ),
            ("ttl", i(86400)),
            ("effect", l(17)),
            ("fact", tf(0xb89bfccf, 1, &[l(18)])),
            ("report", i(19)),
            ("paid", l(20)),
            ("suggested", tf(0x0e8e37e5, 2, &[])),
            ("repeat", i(21)),
            ("summary", s("fr")),
        ],
        false,
    ));
    list.push(msg(
        &c,
        3,
        (1 << 4) | (1 << 5) | (1 << 13) | (1 << 18) | (1 << 19) | (1 << 26) | (1 << 27),
        (1 << 1) | (1 << 4) | (1 << 9),
        &[
            (
                "replies",
                tf(
                    0x83d60fc2,
                    1 | 2 | 4 | 8,
                    &[i(5), i(6), v(&[user(11), channel(31)]), l(32), i(8), i(9)],
                ),
            ),
            (
                "markup",
                tf(
                    0x85dd99d1,
                    0,
                    &[v(&[t(
                        0x77608b83,
                        &[v(&[tf(0x2f67a72f, 0, &[s("k"), i(0xc9dd90e9)])])],
                    )])],
                ),
            ),
            (
                "fact",
                tf(
                    0xb89bfccf,
                    2,
                    &[s("ae"), twe("f", &[entity(0xbd610bc9, 0, 1)]), l(22)],
                ),
            ),
            (
                "reactions",
                tf(
                    0x0a339f0b,
                    4,
                    &[v(&[tf(0xa3d1cb80, 0, &[t(0x1b2286b8, &[s("+")]), i(2)])])],
                ),
            ),
        ],
        false,
    ));
    list.push(msg(
        &g,
        4,
        0,
        0,
        &[
            (
                "markup",
                tf(
                    0xb2b15770,
                    0,
                    &[v(&[t(
                        0x19420af6,
                        &[v(&[tf(
                            0x11c1a322,
                            0,
                            &[s("i"), tf(0x2955bc38, 0, &[y(&[7])])],
                        )])],
                    )])],
                ),
            ),
            ("replies", tf(0x83d60fc2, 0, &[i(1), i(2)])),
        ],
        false,
    ));
    let replies = tf(0x83d60fc2, 0, &[i(1), i(2)]);
    list.push(
        json!({"op":"message","namespace":3,"forum":false,"bytes":message(c.clone(), 5, 0, 0, &[
        ("views", cat(&[i(1), i(2)])), ("boosts", i(2)), ("replies", replies)])}),
    );
    list.push(msg(
        &c,
        6,
        0,
        0,
        &[("quick", i(44)), ("views", cat(&[i(1), i(2)]))],
        false,
    ));
    let top = |extra: u32, id: u32| header(extra, &[("msg", i(50)), ("top", i(id))]);
    for (peer, forum, reply) in [
        (&c, true, top(8, 40)),
        (&c, true, top(0, 40)),
        (&c, false, top(0, 40)),
        (
            &g,
            false,
            header(0, &[("msg", i(50)), ("peer", channel(31)), ("top", i(40))]),
        ),
        (&c, false, header(0, &[("msg", i(50))])),
        (&c, true, header(8, &[("msg", i(50))])),
        (&c, true, header(0, &[("msg", i(50))])),
        (&u, true, header(8, &[("msg", i(50)), ("todo", i(3))])),
        (&u, true, header(0, &[("msg", i(50)), ("poll", y(&[9, 8]))])),
    ] {
        list.push(msg(peer, 60, 0, 0, &[("reply", reply)], forum));
    }
    list.push(msg(
        &u,
        61,
        0,
        0,
        &[(
            "reply",
            header(
                1 << 9,
                &[
                    ("msg", i(51)),
                    (
                        "fwd",
                        forward(0, 70, &[("from", user(15)), ("name", s("n"))]),
                    ),
                    ("media", t(0x56e0d474, &[geo()])),
                    ("quote", s("q")),
                    ("quoteEntities", v(&[entity(0x826f8b60, 0, 1)])),
                    ("offset", i(2)),
                ],
            ),
        )],
        false,
    ));
    list.push(msg(
        &u,
        62,
        0,
        0,
        &[(
            "reply",
            header(0, &[("fwd", forward(0, 70, &[("name", s("z"))]))]),
        )],
        false,
    ));
    list.push(msg(
        &u,
        63,
        0,
        0,
        &[("reply", story_header(channel(33), 9))],
        false,
    ));
    for fwd in [
        forward(
            1 << 7,
            70,
            &[
                ("from", channel(31)),
                ("post", i(8)),
                ("author", s("pa")),
                ("psa", s("psa")),
            ],
        ),
        forward(
            1 << 11,
            71,
            &[
                ("from", user(15)),
                ("savedPeer", chat(22)),
                ("savedMsg", i(5)),
                ("savedFrom", user(16)),
                ("savedName", s("sn")),
                ("savedDate", i(6)),
            ],
        ),
        forward(0, 72, &[("name", s("hidden"))]),
        forward(0, 73, &[("from", channel(31))]),
        forward(0, 74, &[]),
    ] {
        list.push(msg(&u, 64, 0, 0, &[("fwd", fwd)], false));
    }
    list.push(msg(
        &u,
        65,
        0,
        0,
        &[("saved", user(17)), ("quick", i(45))],
        false,
    ));
    list.push(msg(&u, 66, 0, 0, &[("saved", user(17))], false));
    list
}

#[test]
fn entities_attributes_reply_threads_and_forward_headers_become_exact_store_messages() {
    check(
        cases_a(),
        vec![
            m(
                r"u10",
                r"u10 u41",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=8/0/0 author=u10 text='t'",
                    r"TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=1..2,type=Mention),MessageTextEntity(range=2..3,type=Hashtag),MessageTextEntity(range=3..4,type=BotCommand),MessageTextEntity(range=4..5,type=Url),MessageTextEntity(range=5..6,type=Email),MessageTextEntity(range=6..7,type=Bold),MessageTextEntity(range=7..8,type=Italic),MessageTextEntity(range=8..9,type=Code),MessageTextEntity(range=9..10,type=Pre(language='rs')),MessageTextEntity(range=10..11,type=TextUrl(url='u.test')),MessageTextEntity(range=11..12,type=TextMention(peerId=u41)),MessageTextEntity(range=12..13,type=PhoneNumber),MessageTextEntity(range=13..14,type=Hashtag),MessageTextEntity(range=14..15,type=Underline),MessageTextEntity(range=15..16,type=Strikethrough),MessageTextEntity(range=16..17,type=BankCard),MessageTextEntity(range=17..18,type=Spoiler),MessageTextEntity(range=18..19,type=CustomEmoji(fileId=555)),MessageTextEntity(range=19..20,type=BlockQuote(isCollapsed=true)),MessageTextEntity(range=20..21,type=BlockQuote()),MessageTextEntity(range=21..23,type=TonAddress),MessageTextEntity(range=24..25,type=FormattedDate(date=5)),MessageTextEntity(range=25..26,type=FormattedDate(format=relative,date=6)),MessageTextEntity(range=26..27,type=FormattedDate(format=full(timeFormat=short,dateFormat=short,dayOfWeek=true),date=7)),MessageTextEntity(range=27..28,type=FormattedDate(format=full(timeFormat=long,dateFormat=long),date=8)),MessageTextEntity(range=28..29,type=FormattedDate(format=full(dayOfWeek=true),date=9))])",
                ],
            ),
            m(
                r"g20",
                r"g20 u11 u12 u13",
                r"-",
                &[
                    r"g20_0_2 time=100 flags=64 tags=1024/0/0 group=99 author=u11 text=''",
                    r"AutoremoveTimeoutMessageAttribute(timeout=86400,countdownBeginTime=100,automaticTimestampBasedAttribute=(0,86500))",
                    r"AuthorSignatureMessageAttribute(signature='sig')",
                    r"InlineBotMessageAttribute(peerId=u12)",
                    r"InlineBusinessBotMessageAttribute(peerId=u13)",
                    r"GuestChatMessageAttribute(peerId=u14)",
                    r"ViewCountMessageAttribute(count=15)",
                    r"ForwardCountMessageAttribute(count=16)",
                    r"BoostCountMessageAttribute(count=3)",
                    r"ParticipantRankMessageAttribute(rank='boss')",
                    r"EditedMessageAttribute(date=200,isHidden=true)",
                    r"ReportDeliveryMessageAttribute(untilDate=19)",
                    r"PaidStarsMessageAttribute(stars=StarsAmount(value=20,nanos=0))",
                    r"ScheduledRepeatAttribute(repeatPeriod=21)",
                    r"SummarizationMessageAttribute(fromLang='fr')",
                    r"TextEntitiesMessageAttribute()",
                    r"RestrictedContentMessageAttribute(rules=[RestrictionRule(platform='ios',reason='porn',text='no')])",
                    r"EffectMessageAttribute(id=17)",
                    r"FactCheckMessageAttribute(content=Pending,hash=18)",
                    r"SuggestedPostMessageAttribute(state=accepted)",
                    r"PublishedSuggestedPostMessageAttribute(currency=stars)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_0_3 time=100 flags=2004 tags=0/0/0 thread=1 author=c30 text=''",
                    r"PendingProcessingMessageAttribute(approximateCompletionTime=100)",
                    r"TextEntitiesMessageAttribute()",
                    r"ContentRequiresValidationMessageAttribute()",
                    r"ReactionsMessageAttribute(canViewList=true,reactions=[MessageReaction(value=builtin('+'),count=2)])",
                    r"ReplyThreadMessageAttribute(count=5,latestUsers=[u11,c31],commentsPeerId=c32,maxMessageId=8,maxReadMessageId=9)",
                    r"FactCheckMessageAttribute(content=Loaded(text='f',entities=[MessageTextEntity(range=0..1,type=Bold)],country='ae'),hash=22)",
                    r"PublishedSuggestedPostMessageAttribute(currency=ton)",
                    r"ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='k',action=text)])],flags=0)",
                    r"ConsumablePersonalMentionMessageAttribute()",
                    r"NotificationInfoMessageAttribute(flags=7)",
                ],
            ),
            m(
                r"g20",
                r"g20",
                r"-",
                &[
                    r"g20_0_4 time=100 flags=68 tags=0/0/0 author=g20 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"ReplyThreadMessageAttribute(count=1)",
                    r"ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='i',action=callback(data=x07))])],flags=8)",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_3_5 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"-",
                &[
                    r"c30_5_6 time=100 flags=68 tags=0/0/0 thread=44 author=c30 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=40 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_40)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=40 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_40)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"g20",
                r"g20",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c31_0_50:g20_0_60}) -",
                &[
                    r"g20_0_60 time=100 flags=68 tags=0/0/0 thread=40 author=g20 text=''",
                    r"ReplyMessageAttribute(messageId=c31_0_50,threadMessageId=c31_0_40)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=50 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_50)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=50 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50,threadMessageId=c30_0_50)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"c30",
                r"c30",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={c30_0_50:c30_0_60}) -",
                &[
                    r"c30_0_60 time=100 flags=68 tags=0/0/0 thread=1 author=c30 text=''",
                    r"ReplyMessageAttribute(messageId=c30_0_50)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={u10_0_50:u10_0_60}) -",
                &[
                    r"u10_0_60 time=100 flags=68 tags=0/0/0 thread=50 author=u10 text=''",
                    r"ReplyMessageAttribute(messageId=u10_0_50,threadMessageId=u10_0_50,innerSubject=todoItem(3))",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={u10_0_50:u10_0_60}) -",
                &[
                    r"u10_0_60 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ReplyMessageAttribute(messageId=u10_0_50,innerSubject=pollOption(x0908))",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"ReferencedReplyMessageIds(targetIdsBySourceId={u10_0_51:u10_0_61}) -",
                &[
                    r"u10_0_61 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ReplyMessageAttribute(messageId=u10_0_51,quote=EngineMessageReplyQuote(text='q',offset=2,entities=[MessageTextEntity(range=0..1,type=Italic)],media=TelegramMediaMap(latitude=-1.5,longitude=2.5)),isQuote=true)",
                    r"QuotedReplyMessageAttribute(peerId=u15,authorName='n',quote=EngineMessageReplyQuote(text='q',offset=2,entities=[MessageTextEntity(range=0..1,type=Italic)],media=TelegramMediaMap(latitude=-1.5,longitude=2.5)),isQuote=true)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_62 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"QuotedReplyMessageAttribute(authorName='z')",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 c33",
                r"-",
                &[
                    r"u10_0_63 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"ReplyStoryAttribute(storyId=StoryId(peerId=c33,id=9))",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 c31",
                r"-",
                &[
                    r"u10_0_64 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"StoreMessageForwardInfo(authorId=c31,sourceId=c31,sourceMessageId=c31_0_8,date=70,authorSignature='pa',psaType='psa',flags=1)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 u15 g22 u16",
                r"-",
                &[
                    r"u10_0_64 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"StoreMessageForwardInfo(authorId=u15,date=71,flags=0)",
                    r"SourceReferenceMessageAttribute(messageId=g22_0_5,associatedPeerIds=[g22])",
                    r"SourceAuthorInfoMessageAttribute(originalAuthor=u16,originalAuthorName='sn',orignalDate=6,originalOutgoing=true,associatedPeerIds=[u16])",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_64 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"StoreMessageForwardInfo(date=72,authorSignature='hidden',flags=0)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 c31",
                r"-",
                &[
                    r"u10_0_64 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"StoreMessageForwardInfo(authorId=c31,sourceId=c31,date=73,flags=0)",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_64 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 u17",
                r"-",
                &[
                    r"u10_5_65 time=100 flags=68 tags=0/0/0 thread=45 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10 u17",
                r"-",
                &[
                    r"u10_0_66 time=100 flags=68 tags=0/0/0 thread=17 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
        ],
    );
}
