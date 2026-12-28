use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_results";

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

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.into_iter().zip(&expected).enumerate() {
        assert_eq!(&normalize(actual), expected, "case {index}");
    }
}
fn normalize(value: Value) -> Value {
    match value {
        Value::String(mut text) => {
            for marker in ["=m7:", "=m8:"] {
                if let Some(start) = text.find(marker).map(|x| x + marker.len()) {
                    let length = text[start..]
                        .find(|c: char| c != '-' && !c.is_ascii_digit())
                        .unwrap_or(text.len() - start);
                    text.replace_range(start..start + length, "*");
                }
            }
            Value::String(text)
        }
        Value::Array(items) => items.into_iter().map(normalize).collect(),
        other => other,
    }
}
const MARKUP: &str = "ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='b',action=disabled)])],flags=8)";
const ENTITIES: &str =
    "TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..2,type=Bold)])";
fn expected(value: Value) -> Value {
    match value {
        Value::String(text) => json!(text.replace("$M;", MARKUP).replace("$E;", ENTITIES)),
        Value::Array(items) => items.into_iter().map(expected).collect(),
        other => other,
    }
}
fn truth(value: bool) -> B {
    i(if value { 0x997275b5 } else { 0xbc799737 })
}
fn style(flags: u32, parts: &[B]) -> B {
    tf(0x4fdd3430, flags, parts)
}
fn key(text: &str, kind: B) -> B {
    tf(0x2f67a72f, 0, &[s(text), kind])
}
fn styled_key(look: B, text: &str, kind: B) -> B {
    tf(0x2f67a72f, 1 << 10, &[look, s(text), kind])
}
fn button(text: &str, kind: B) -> B {
    tf(0x11c1a322, 0, &[s(text), kind])
}
fn styled_button(look: B, text: &str, kind: B) -> B {
    tf(0x11c1a322, 1 << 10, &[look, s(text), kind])
}
fn keyboard(flags: u32, buttons: &[B], placeholder: Option<&str>) -> B {
    let extra = placeholder.map(s).unwrap_or_default();
    let flags = flags | if placeholder.is_some() { 1 << 3 } else { 0 };
    tf(
        0x85dd99d1,
        flags,
        &[v(&[t(0x77608b83, &[v(buttons)])]), extra],
    )
}
fn inline(flags: u32, buttons: &[B]) -> B {
    tf(0xb2b15770, flags, &[v(&[t(0x19420af6, &[v(buttons)])])])
}
fn rights(flags: u32) -> B {
    tf(0x5fb224d5, flags, &[])
}
fn request(flags: u32, id: u32, kind: B, quantity: u32) -> B {
    tf(flags, 0, &[i(id), kind, i(quantity)])
}
fn web_document(url: &str, mime: &str, attributes: &[B]) -> B {
    t(0x1c570ed1, &[s(url), l(5), i(10), s(mime), v(attributes)])
}
fn plain_document(url: &str, mime: &str, attributes: &[B]) -> B {
    t(0xf9c8bcc6, &[s(url), i(11), s(mime), v(attributes)])
}
fn dimensions(w: u32, h: u32) -> B {
    t(0x6c37c15c, &[i(w), i(h)])
}
fn bold() -> B {
    v(&[t(0xbd610bc9, &[i(0), i(2)])])
}
fn hide() -> B {
    tf(0xa03e5b85, 0, &[])
}
fn auto(text: &str) -> B {
    tf(0x764cf810, 0, &[s(text)])
}
fn auto_full(text: &str, entities: B, markup: B) -> B {
    tf(0x764cf810, 6, &[s(text), entities, markup])
}
fn text_message(flags: u32, text: &str, parts: &[B]) -> B {
    tf(0x8c7f65e2, flags, &[s(text), parts.concat()])
}
fn point(long: f64, lat: f64) -> B {
    tf(0xb2a2f663, 0, &[d(long), d(lat), l(0)])
}
fn geo(flags: u32, parts: &[B]) -> B {
    tf(0x051846fd, flags, &[point(2.5, 1.5), parts.concat()])
}
fn venue(flags: u32, title: &str, parts: &[B]) -> B {
    tf(
        0x8a86659c,
        flags,
        &[
            point(2.5, 1.5),
            s(title),
            s("addr"),
            s("prov"),
            s("vid"),
            s("vtype"),
            parts.concat(),
        ],
    )
}
fn contact(flags: u32, card: &str, parts: &[B]) -> B {
    tf(
        0x18d1cdc2,
        flags,
        &[s("123"), s("Ann"), s("Bee"), s(card), parts.concat()],
    )
}
fn invoice(flags: u32, title: &str, parts: &[B]) -> B {
    let photo = if flags & 1 != 0 {
        web_document("https://a/p.jpg", "image/jpeg", &[])
    } else {
        vec![]
    };
    tf(
        0x354a9b09,
        flags,
        &[s(title), s("desc"), photo, s("USD"), l(500), parts.concat()],
    )
}
fn webpage(flags: u32, text: &str, entities: B, url: &str, markup: B) -> B {
    tf(0x809ad9a6, flags, &[s(text), entities, s(url), markup])
}
fn rich(flags: u32, text: &str, markup: B) -> B {
    let block = t(0x467a0766, &[t(0x744694e0, &[s(text)])]);
    tf(
        0x0a617e7b,
        flags,
        &[markup, tf(0xbaf39d8b, 0, &[v(&[block]), v(&[]), v(&[])])],
    )
}
fn widget(flags: u32, before: &[B], message: &str, after: &[B]) -> B {
    tf(
        0xbaa17834,
        flags,
        &[
            i(100),
            i(50),
            y(&[1, 2, 3]),
            before.concat(),
            s(message),
            after.concat(),
        ],
    )
}
fn inline_message(bytes: B) -> Value {
    json!({"op":"message","bytes":bytes})
}
fn markup(bytes: B) -> Value {
    json!({"op":"markup","bytes":bytes})
}
fn external(flags: u32, kind: &str, parts: &[B], send: B) -> B {
    tf(0x11965f3a, flags, &[s("r"), s(kind), parts.concat(), send])
}
fn media_result(flags: u32, kind: &str, parts: &[B], send: B) -> B {
    tf(0x92c86cf3, flags, &[s("m"), s(kind), parts.concat(), send])
}
fn result_photo() -> B {
    tf(
        0xfb197a65,
        0,
        &[
            l(21),
            l(1),
            y(&[3]),
            i(9),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn result_document() -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[
            l(22),
            l(1),
            y(&[3]),
            i(9),
            s("video/mp4"),
            l(9),
            i(2),
            v(&[]),
        ],
    )
}

fn cases_e() -> Vec<Value> {
    let peer_types = v(&[
        i(0x833c0fac),
        i(0xe3b2d0c),
        i(0x6334ee9a),
        i(0xd766c50a),
        i(0x5ec4be43),
        i(0x3081ed9d),
    ]);
    let user_request = tf(0x5f3b8a00, 3, &[truth(true), truth(false)]);
    let chat_request = tf(
        0xc9f06e1b,
        1 | (1 << 5) | (1 << 3) | (1 << 4) | (1 << 1) | (1 << 2),
        &[truth(true), truth(false), rights(1), rights(2)],
    );
    let channel_request = tf(0x339bef6c, 1 | (1 << 3), &[truth(false)]);
    let bot_request = tf(0x3e81e078, 6, &[s("name"), s("user")]);
    let keys = [
        key("text", i(0xc9dd90e9)),
        styled_key(style(1 | (1 << 3), &[l(44)]), "phone", i(0xdf3d36f9)),
        styled_key(style(2, &[]), "geo", i(0x9beee140)),
        styled_key(style(4, &[]), "poll", tf(0xaacfff84, 0, &[])),
        key("quiz", tf(0xaacfff84, 1, &[truth(true)])),
        key("user", request(0x4f58a237, 1, user_request, 2)),
        key("chat", request(0x4f58a237, 2, chat_request, 1)),
        key("channel", tf(0x3fe268fe, 0, &[i(3), channel_request, i(1)])),
        key("bot", request(0x4f58a237, 4, bot_request, 1)),
        key("web", t(0xc01a597a, &[s("https://w")])),
    ];
    let buttons = [
        button("url", t(0xeca4f8d4, &[s("https://u")])),
        button("auth", tf(0xbfd02da2, 1, &[s("fwd"), s("https://a"), i(7)])),
        button("input auth", tf(0x9961bcb4, 0, &[s("https://i")])),
        button("app", t(0x3bcab5b4, &[s("https://v")])),
        styled_button(style(0, &[]), "call", tf(0x2955bc38, 1, &[y(&[9, 8])])),
        button("game", i(0x5cd3709d)),
        button("buy", i(0x48bad7a5)),
        button("switch", tf(0x93773ff5, 3, &[s("q"), peer_types])),
        button("switch all", tf(0x93773ff5, 0, &[s("")])),
        button("profile", t(0x3fa33fcf, &[l(15)])),
        button("input profile", t(0x53f3ce5a, &[i(0xf7c1b13f)])),
        button("copy", t(0xb41d3272, &[s("c")])),
        button("off", i(0xa438619d)),
    ];
    let small = inline(0, &[button("b", i(0xa438619d))]);
    let messages = [
        auto("cap"),
        auto_full("cap", bold(), small.clone()),
        tf(0x764cf810, 2, &[s("cap"), v(&[])]),
        text_message(1 | 8, "hi", &[]),
        text_message(6, "hi", &[bold(), small.clone()]),
        rich(0, "para", vec![]),
        rich(4, "para", small.clone()),
        geo(0, &[]),
        geo(1 | 2 | 4 | 8, &[i(90), i(60), i(100), small.clone()]),
        venue(0, "venue", &[]),
        venue(4, "venue", &[small.clone()]),
        contact(0, "", &[]),
        contact(4, "VCARD", &[small.clone()]),
        invoice(0, "t", &[]),
        invoice(1 | 2 | 4 | 8, "t", &[small.clone()]),
        webpage(0, "w", vec![], "https://p", vec![]),
        webpage(
            2 | 4 | 8 | 16 | 128 | 256,
            "w",
            bold(),
            "https://p",
            small.clone(),
        ),
        webpage(32, "w", vec![], "https://p", vec![]),
        widget(0, &[], "m", &[]),
        widget(
            1 | 2 | 4 | 8 | 16 | 32,
            &[s("pub"), l(41), s("chat"), small.clone(), l(42)],
            "m",
            &[bold()],
        ),
    ];
    let mut list = vec![
        markup(keyboard(0, &keys, None)),
        markup(keyboard(1 | 2 | 4 | 16 | 32, &[], Some("p"))),
        markup(inline(32, &buttons)),
        markup(tf(0x86b40b08, 0, &[])),
        markup(tf(0x86b40b08, 2 | 4 | 8, &[s("answer")])),
        markup(hide()),
        markup(tf(0xa03e5b85, 4, &[])),
    ];
    list.extend(messages.iter().cloned().map(inline_message));
    list.push(json!({"op":"decode","bytes":cat(&[y_key("_v"), vec![0], i(99)])}));
    list.push(json!({"op":"decode","bytes":cat(&[y_key("_v"), vec![0], i(6), y_key("c"), vec![4], i(1), b"x".to_vec()])}));
    let other = inline(0, &[button("c", i(0xa438619d))]);
    let group = |list: Vec<B>| json!({"op":"equals","list":list});
    list.push(group(vec![
        auto_full("a", bold(), small.clone()),
        auto_full("b", bold(), small.clone()),
        tf(0x764cf810, 4, &[s("a"), small.clone()]),
        auto_full("a", bold(), other.clone()),
        auto_full("a", bold(), small.clone()),
        text_message(0, "a", &[]),
    ]));
    list.push(group(vec![
        text_message(6, "a", &[bold(), small.clone()]),
        text_message(6, "b", &[bold(), small.clone()]),
        text_message(4, "a", &[small.clone()]),
        text_message(7, "a", &[bold(), small.clone()]),
        text_message(14, "a", &[bold(), small.clone()]),
        text_message(6, "a", &[bold(), other.clone()]),
        rich(0, "a", vec![]),
        rich(0, "b", vec![]),
        text_message(6, "a", &[bold(), small.clone()]),
        auto("a"),
    ]));
    list.push(group(vec![
        geo(4, &[small.clone()]),
        geo(0, &[]),
        venue(4, "v", &[small.clone()]),
        geo(4, &[small.clone()]),
        auto("a"),
    ]));
    list.push(group(vec![
        contact(4, "", &[small.clone()]),
        contact(4, "V", &[small.clone()]),
        contact(0, "", &[]),
        contact(4, "", &[small.clone()]),
        auto("a"),
    ]));
    list.push(group(vec![
        invoice(4, "a", &[small.clone()]),
        invoice(4, "b", &[small.clone()]),
        invoice(0, "a", &[]),
        invoice(4, "a", &[small.clone()]),
        auto("a"),
    ]));
    list.push(group(vec![
        webpage(6, "a", bold(), "u", small.clone()),
        webpage(6, "b", bold(), "u", small.clone()),
        webpage(4, "a", vec![], "u", small.clone()),
        webpage(6, "a", bold(), "x", small.clone()),
        webpage(14, "a", bold(), "u", small.clone()),
        webpage(6, "a", bold(), "u", other.clone()),
        webpage(6, "a", bold(), "u", small.clone()),
        auto("a"),
    ]));
    list.push(group(vec![
        widget(4 | 16, &[small.clone()], "a", &[bold()]),
        widget(4 | 16 | 32, &[small.clone()], "a", &[bold()]),
        widget(4 | 16, &[small.clone()], "b", &[bold()]),
        widget(4, &[small.clone()], "a", &[]),
        widget(4 | 16, &[other.clone()], "a", &[bold()]),
        widget(4 | 16, &[small.clone()], "a", &[bold()]),
        auto("a"),
    ]));

    let thumb = web_document("https://a/t.jpg", "image/jpeg", &[dimensions(30, 40)]);
    let bare_thumb = plain_document("https://a/t.mp4", "video/mp4", &[]);
    let first = external(
        2 | 4 | 8 | 16 | 32,
        "photo",
        &[
            s("title"),
            s("about"),
            s("https://page"),
            thumb.clone(),
            bare_thumb.clone(),
        ],
        auto("x"),
    );
    let second = media_result(
        1 | 2 | 4 | 8,
        "file",
        &[result_photo(), result_document(), s("mt"), s("md")],
        auto("y"),
    );
    let third = media_result(
        1 | 2,
        "none",
        &[t(0x2331b22d, &[l(1)]), t(0x36f8c871, &[l(2)])],
        auto("z"),
    );
    let bot_results = |flags: u32, id: i64, parts: &[B], results: &[B], cache: u32| {
        tf(
            0xe021f2f6,
            flags,
            &[l(id), parts.concat(), v(results), i(cache), v(&[])],
        )
    };
    let pm = t(0x3c20629f, &[s("pm"), s("start")]);
    let web = t(0xb57295d5, &[s("web"), s("https://w")]);
    let full = bot_results(
        1 | 2 | 4 | 8,
        5,
        &[s("next"), pm.clone(), web.clone()],
        &[first.clone(), second, third],
        60,
    );
    let plain = bot_results(0, 5, &[], &[], 0);
    let collection = |bytes: B, bot: i64, peer: i64, query: &str, geo: Option<[f64; 2]>| json!({"op":"collection","bytes":bytes,"bot":bot,"peer":peer,"query":query,"geo":geo});
    list.push(collection(full.clone(), 13, 12, "q", Some([1.5, 2.5])));
    list.push(collection(plain.clone(), 13, 12, "", None));
    let entry = |bytes: B, bot: i64, peer: i64, query: &str, geo: Option<[f64; 2]>| json!({"bytes":bytes,"bot":bot,"peer":peer,"query":query,"geo":geo});
    let base = |flags: u32, id: i64, parts: &[B], results: &[B], cache: u32| {
        entry(
            bot_results(flags, id, parts, results, cache),
            13,
            12,
            "q",
            Some([1.5, 2.5]),
        )
    };
    let parts = [s("next"), pm.clone(), web.clone()];
    let one = [first.clone()];
    list.push(json!({"op":"collectionEquals","list":[
        base(14, 5, &parts, &one, 60),
        entry(bot_results(14, 5, &parts, &one, 60), 14, 12, "q", Some([1.5, 2.5])),
        entry(bot_results(14, 5, &parts, &one, 60), 13, 14, "q", Some([1.5, 2.5])),
        base(14, 6, &parts, &one, 60),
        entry(bot_results(14, 5, &parts, &one, 60), 13, 12, "r", Some([1.5, 2.5])),
        entry(bot_results(14, 5, &parts, &one, 60), 13, 12, "q", None),
        base(14, 5, &[s("other"), pm.clone(), web.clone()], &one, 60),
        base(15, 5, &parts, &one, 60),
        base(14, 5, &[s("next"), t(0x3c20629f, &[s("pm"), s("other")]), web.clone()], &one, 60),
        base(14, 5, &[s("next"), pm.clone(), t(0xb57295d5, &[s("web"), s("https://x")])], &one, 60),
        base(14, 5, &parts, &[], 60),
        base(14, 5, &parts, &one, 61),
        base(14, 5, &parts, &one, 60),
    ]}));
    list.push(json!({"op":"badResult","json":"{}"}));
    list
}
fn y_key(name: &str) -> B {
    cat(&[vec![name.len() as u8], name.as_bytes().to_vec()])
}

#[test]
fn reply_markups_decode_every_button_and_store_exact_bytes() {
    check(
        cases_e().drain(..7).collect(),
        vec![expected(json!(["ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='text',action=text),ReplyMarkupButton(title='phone',action=requestPhone,style=Style(color=primary,iconFileId=44)),ReplyMarkupButton(title='geo',action=requestMap,style=Style(color=danger)),ReplyMarkupButton(title='poll',action=setupPoll(),style=Style(color=success)),ReplyMarkupButton(title='quiz',action=setupPoll(isQuiz=true)),ReplyMarkupButton(title='user',action=requestPeer(peerType=user(User(isBot=true,isPremium=false)),buttonId=1,maxQuantity=2)),ReplyMarkupButton(title='chat',action=requestPeer(peerType=group(Group(isCreator=true,hasUsername=true,isForum=false,botParticipant=true,userAdminRights=TelegramChatAdminRights(rights=1),botAdminRights=TelegramChatAdminRights(rights=2))),buttonId=2,maxQuantity=1)),ReplyMarkupButton(title='channel',action=requestPeer(peerType=channel(Channel(isCreator=true,hasUsername=false)),buttonId=3,maxQuantity=1)),ReplyMarkupButton(title='bot',action=requestPeer(peerType=createBot(CreateBot(suggestedName='name',suggestedUsername='user')),buttonId=4,maxQuantity=1)),ReplyMarkupButton(title='web',action=openWebView(url='https://w',simple=true))])],flags=0)","01720801000000f3311a18fc0200000162080a000000063f42601e000000022e74040400000074657874032e74660b01760000000000042e73746c0b063f426039000000022e74040500000070686f6e65032e74660b01760003000000042e73746c054f94ec5912000000016300000000000169012c00000000000000063f42602f000000022e74040300000067656f032e74660b01760004000000042e73746c054f94ec590a0000000163000100000001690b063f426035000000022e740404000000706f6c6c032e74660b01760009000000036973710b042e73746c054f94ec590a0000000163000200000001690b063f426027000000022e7404040000007175697a032e74660b01760009000000036973710001000000042e73746c0b063f426052000000022e74040400000075736572032e74660b0176000c0000000162000100000002707405c7ae8e891a000000016400000000000175056080ccc908000000016202010170020001710002000000042e73746c0b063f426084000000022e74040400000063686174032e74660b0176000c0000000162000200000002707405c7ae8e894c00000001640001000000016705a3b614293a000000026372020102756e020102666f020002626f020102757205faf3988a070000000166000100000002627205faf3988a070000000166000200000001710001000000042e73746c0b063f426057000000022e7404070000006368616e6e656c032e74660b0176000c0000000162000300000002707405c7ae8e891c000000016400020000000163058ca32b840a000000026372020102756e020001710001000000042e73746c0b063f426062000000022e740403000000626f74032e74660b0176000c0000000162000400000002707405c7ae8e892b0000000164000300000002636205a93ad1301800000002736e04040000006e616d6502737504040000007573657201710001000000042e73746c0b063f426034000000022e740403000000776562032e74660b0176000b0000000175040900000068747470733a2f2f7701730001000000042e73746c0b0166000000000002706c0b",true])),expected(json!(["ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow()],flags=55,placeholder='p')","01720801000000f3311a1807000000016208000000000166003700000002706c040100000070",true])),expected(json!(["ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='url',action=url('https://u')),ReplyMarkupButton(title='auth',titleWhenForwarded='fwd',action=urlAuth(url='https://a',buttonId=7)),ReplyMarkupButton(title='input auth',action=urlAuth(url='https://i',buttonId=0)),ReplyMarkupButton(title='app',action=openWebView(url='https://v')),ReplyMarkupButton(title='call',action=callback(requiresPassword=true,data=x0908),style=Style()),ReplyMarkupButton(title='game',action=openWebApp),ReplyMarkupButton(title='buy',action=payment),ReplyMarkupButton(title='switch',action=switchInline(samePeer=true,query='q',peerTypes=15)),ReplyMarkupButton(title='switch all',action=switchInline(query='',peerTypes=0)),ReplyMarkupButton(title='profile',action=openUserProfile(peerId=u15)),ReplyMarkupButton(title='input profile',action=openUserProfile(peerId=u0)),ReplyMarkupButton(title='copy',action=copyText(payload='c')),ReplyMarkupButton(title='off',action=disabled)])],flags=12)","01720801000000f3311a18de0200000162080d000000063f42602d000000022e74040300000075726c032e74660b017600010000000175040900000068747470733a2f2f75042e73746c0b063f42603c000000022e74040400000061757468032e74660403000000667764017600080000000175040900000068747470733a2f2f6101620007000000042e73746c0b063f42603b000000022e74040a000000696e7075742061757468032e74660b017600080000000175040900000068747470733a2f2f6901620000000000042e73746c0b063f426034000000022e740403000000617070032e74660b0176000b0000000175040900000068747470733a2f2f7601730000000000042e73746c0b063f426040000000022e74040400000063616c6c032e74660b017600020000000170000100000001640a020000000908042e73746c054f94ec590a000000016300ffffffff01690b063f42601e000000022e74040400000067616d65032e74660b01760006000000042e73746c0b063f42601d000000022e740403000000627579032e74660b01760007000000042e73746c0b063f426037000000022e740406000000737769746368032e74660b01760005000000017300010000000171040100000071027074000f000000042e73746c0b063f42603a000000022e74040a00000073776974636820616c6c032e74660b0176000500000001730000000000017104000000000270740000000000042e73746c0b063f426031000000022e74040700000070726f66696c65032e74660b0176000a00000006706565724964010f00000000000000042e73746c0b063f426037000000022e74040d000000696e7075742070726f66696c65032e74660b0176000a00000006706565724964010000000000000000042e73746c0b063f426026000000022e740404000000636f7079032e74660b0176000d0000000170040100000063042e73746c0b063f42601d000000022e7404030000006f6666032e74660b0176000e000000042e73746c0b0166000c00000002706c0b",true])),expected(json!(["ReplyMarkupMessageAttribute(flags=4)","017208000000000166000400000002706c0b",true])),expected(json!(["ReplyMarkupMessageAttribute(flags=7,placeholder='answer')","017208000000000166000700000002706c0406000000616e73776572",true])),expected(json!(["ReplyMarkupMessageAttribute(flags=0)","017208000000000166000000000002706c0b",true])),expected(json!(["ReplyMarkupMessageAttribute(flags=2)","017208000000000166000200000002706c0b",true]))],
    );
}

#[test]
fn inline_bot_messages_store_exact_bytes_and_compare_every_field() {
    check(
        cases_e().drain(7..36).collect(),
        vec![expected(json!(["auto(caption='cap')","025f7600000000000163040300000063617001650b016d0b",true,true])),expected(json!(["auto(caption='cap',entities=$E;,replyMarkup=$M;)","025f76000000000001630403000000636170016505e3b0ebf03900000008656e74697469657308010000001e0d527d23000000057374617274000000000003656e640002000000095f72617756616c75650006000000016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["auto(caption='cap')","025f7600000000000163040300000063617001650b016d0b",true,true])),expected(json!(["text(text='hi',disableUrlPreview=true,previewParameters=WebpagePreviewMessageAttribute(leadingPreview=true))","025f76000100000001740402000000686901650b0272740b0264750001000000037072700592815bd113000000026c700201026c6d0b026d6102000273660200016d0b",true,true])),expected(json!(["text(text='hi',entities=$E;,previewParameters=WebpagePreviewMessageAttribute(),replyMarkup=$M;)","025f760001000000017404020000006869016505e3b0ebf03900000008656e74697469657308010000001e0d527d23000000057374617274000000000003656e640002000000095f72617756616c756500060000000272740b0264750000000000037072700592815bd113000000026c700200026c6d0b026d6102000273660200016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["text(text='',richText=RichTextMessageAttribute(instantPage=InstantPage(blocks=[paragraph(plain('para'))],isComplete=true,url='')))","025f7600010000000174040000000001650b0272740532187a79850000000b696e7374616e74506167650557eada815f00000001620801000000c07226a12400000001720006000000017405d70f10f91200000001720001000000017304040000007061726101690a0400000000000000016d080000000001630001000000017200000000000375726c040000000001760b0f66756c6c496e7374616e74506167650b0264750000000000037072700b016d0b",true,true])),expected(json!(["text(text='',richText=RichTextMessageAttribute(instantPage=InstantPage(blocks=[paragraph(plain('para'))],isComplete=true,url='')),replyMarkup=$M;)","025f7600010000000174040000000001650b0272740532187a79850000000b696e7374616e74506167650557eada815f00000001620801000000c07226a12400000001720006000000017405d70f10f91200000001720001000000017304040000007061726101690a0400000000000000016d080000000001630001000000017200000000000375726c040000000001760b0f66756c6c496e7374616e74506167650b0264750000000000037072700b016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["mapLocation(media=TelegramMediaMap(latitude=1.5,longitude=2.5))","025f760002000000016c058fcb27bc34000000026c6103000000000000f83f026c6f030000000000000440036864670b036163630b0276650b036164720b0262740b03706e720b016d0b",true,true])),expected(json!(["mapLocation(media=TelegramMediaMap(latitude=1.5,longitude=2.5,heading=90,liveBroadcastingTimeout=60,liveProximityNotificationRadius=100),replyMarkup=$M;)","025f760002000000016c058fcb27bc40000000026c6103000000000000f83f026c6f03000000000000044003686467005a000000036163630b0276650b036164720b026274003c00000003706e720064000000016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["mapLocation(media=TelegramMediaMap(latitude=1.5,longitude=2.5,venue=MapVenue(title='venue',address='addr',provider='prov',id='vid',type='vtype')))","025f760002000000016c058fcb27bc79000000026c6103000000000000f83f026c6f030000000000000440036864670b036163630b0276650558c5a0233d000000027469040500000076656e7565026164040400000061646472027072040400000070726f76026964040300000076696402747904050000007674797065036164720b0262740b03706e720b016d0b",true,true])),expected(json!(["mapLocation(media=TelegramMediaMap(latitude=1.5,longitude=2.5,venue=MapVenue(title='venue',address='addr',provider='prov',id='vid',type='vtype')),replyMarkup=$M;)","025f760002000000016c058fcb27bc79000000026c6103000000000000f83f026c6f030000000000000440036864670b036163630b0276650558c5a0233d000000027469040500000076656e7565026164040400000061646472027072040400000070726f76026964040300000076696402747904050000007674797065036164720b0262740b03706e720b016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["contact(media=TelegramMediaContact(firstName='Ann',lastName='Bee',phoneNumber='123'))","025f760003000000016305cd0ff30227000000036e2e660403000000416e6e036e2e6c040300000042656502706e04030000003132330276630b016d0b",true,true])),expected(json!(["contact(media=TelegramMediaContact(firstName='Ann',lastName='Bee',phoneNumber='123',vCardData='VCARD'),replyMarkup=$M;)","025f760003000000016305cd0ff30230000000036e2e660403000000416e6e036e2e6c040300000042656502706e040300000031323302766304050000005643415244016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["invoice(media=TelegramMediaInvoice(title='t',description='desc',currency='USD',totalAmount=500,startParam='',flags=0,version=1))","025f760004000000016905127772045a000000017404010000007401640404000000646573630163040300000055534402746101f40100000000000002737004000000000166000000000001700b016d0b0273700b03722e700b03722e6e0b03722e690b037672730001000000016d0b",true,true])),expected(json!(["invoice(media=TelegramMediaInvoice(title='t',description='desc',currency='USD',totalAmount=500,startParam='',photo=TelegramMediaWebFile(resource=WebFileReferenceMediaResource(url='https://a/p.jpg',actualSize=10,accessHash=5),mimeType='image/jpeg',size=10),flags=3,version=1),replyMarkup=$M;)","025f76000400000001690512777204bc000000017404010000007401640404000000646573630163040300000055534402746101f40100000000000002737004000000000166000300000001700522c6dd645a000000017205672d3c6e2e0000000175040f00000068747470733a2f2f612f702e6a706703733634010a000000000000000168010500000000000000026d74040a000000696d6167652f6a7065670173000a0000000261740800000000016d0b0273700b03722e700b03722e6e0b03722e690b037672730001000000016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["webpage(text='w',url='https://p',previewParameters=WebpagePreviewMessageAttribute())","025f760005000000017404010000007701650b0375726c040900000068747470733a2f2f70037072700592815bd113000000026c700200026c6d0b026d6102000273660200016d0b",true,true])),expected(json!(["webpage(text='w',entities=$E;,url='https://p',previewParameters=WebpagePreviewMessageAttribute(leadingPreview=true,forceLargeMedia=true,isManuallyAdded=true,isSafe=true),replyMarkup=$M;)","025f7600050000000174040100000077016505e3b0ebf03900000008656e74697469657308010000001e0d527d23000000057374617274000000000003656e640002000000095f72617756616c756500060000000375726c040900000068747470733a2f2f70037072700592815bd114000000026c700201026c6d0201026d6102010273660201016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!(["webpage(text='w',url='https://p',previewParameters=WebpagePreviewMessageAttribute(forceLargeMedia=false))","025f760005000000017404010000007701650b0375726c040900000068747470733a2f2f70037072700592815bd114000000026c700200026c6d0200026d6102000273660200016d0b",true,true])),expected(json!(["widget(media=TelegramMediaWidget(width=100,height=50,payload=x010203),caption='m')","025f7600060000000177055a4da95827000000017700640000000168003200000001700a0300000001020302696d000000000001660000000000016304010000006d02696d000000000001650b016d0b",true,true])),expected(json!(["widget(media=TelegramMediaWidget(width=100,height=50,payload=x010203,chatData=x63686174,publicData=x707562,publicDataHash=41,widgetId=42,invertMedia=true),caption='m',entities=$E;,replyMarkup=$M;)","025f7600060000000177055a4da95856000000017700640000000168003200000001700a0300000001020302696d0001000000016600000000000263640a04000000636861740270640a03000000707562027068012900000000000000027769012a00000000000000016304010000006d02696d0001000000016505e3b0ebf03900000008656e74697469657308010000001e0d527d23000000057374617274000000000003656e640002000000095f72617756616c75650006000000016d05bdad32e64400000001720801000000f3311a182a00000001620801000000063f42601b000000022e74040100000062032e74660b0176000e000000042e73746c0b0166000800000002706c0b",true,true])),expected(json!("auto(caption='')")),expected(json!("auto(caption='x')")),expected(json!(["100010","010000","001000","000100","100010","000001"])),expected(json!(["1000000010","0100000000","0010000000","0001000000","0000100000","0000010000","0000001000","0000000100","1000000010","0000000001"])),expected(json!(["10010","01000","00100","10010","00001"])),expected(json!(["10010","01000","00100","10010","00001"])),expected(json!(["10010","01000","00100","10010","00001"])),expected(json!(["10000010","01000000","00100000","00010000","00001000","00000100","10000010","00000001"])),expected(json!(["1000010","0100000","0010000","0001000","0000100","1000010","0000001"]))],
    );
}

#[test]
fn inline_bot_result_collections_parse_compare_and_reject_unknown_json() {
    check(
        cases_e().split_off(36),
        vec![expected(json!(["ChatContextResultCollection(botId=u13,peerId=u12,query='q',geoPoint=GeoPoint(latitude=1.5,longitude=2.5),queryId=5,nextOffset='next',presentation=media,switchPeer=ChatContextResultSwitchPeer(text='pm',startParam='start'),webView=ChatContextResultWebView(text='web',url='https://w'),results=[externalReference(ExternalReference(queryId=5,id='r',type='photo',title='title',description='about',url='https://page',content=TelegramMediaWebFile(resource=HttpReferenceMediaResource(url='https://a/t.mp4',size=11),mimeType='video/mp4',size=11),thumbnail=TelegramMediaWebFile(resource=WebFileReferenceMediaResource(url='https://a/t.jpg',actualSize=10,accessHash=5),mimeType='image/jpeg',size=10,attributes=[ImageSize(size=PixelDimensions(width=30,height=40))]),message=auto(caption='x'))),internalReference(InternalReference(queryId=5,id='m',type='file',title='mt',description='md',image=TelegramMediaImage(imageId=m0:21,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=21,accessHash=1,sizeSpec='x',size=30,fileReference=x03),typeHint=generic)],reference=cloud(imageId=21,accessHash=1,fileReference=x03),flags=0),file=TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='video/mp4',size=9),message=auto(caption='y'))),internalReference(InternalReference(queryId=5,id='m',type='none',message=auto(caption='z')))],cacheTimeout=60)",["5 r photo title about auto(caption='x') true","5 m file mt md auto(caption='y') true","5 m none - - auto(caption='z') true"],true])),expected(json!(["ChatContextResultCollection(botId=u13,peerId=u12,query='',queryId=5,presentation=list,cacheTimeout=0)",[],true])),expected(json!(["1000000000001","0100000000000","0010000000000","0001000000000","0000100000000","0000010000000","0000001000000","0000000100000","0000000010000","0000000001000","0000000000100","0000000000010","1000000000001"])),expected(json!("generic"))],
    );
}

#[test]
fn stored_link_messages_without_preview_settings_write_explicit_nils() {
    let string =
        |key: &str, value: &str| cat(&[y_key(key), vec![4], i(value.len() as u32), value.into()]);
    let nil = |key: &str| cat(&[y_key(key), vec![11]]);
    let version = cat(&[y_key("_v"), vec![0], i(5)]);
    let stored = cat(&[
        version.clone(),
        string("t", "w"),
        string("url", "https://p"),
    ]);
    let rewritten = cat(&[
        version,
        string("t", "w"),
        nil("e"),
        string("url", "https://p"),
        nil("prp"),
        nil("m"),
    ]);
    let hex: String = rewritten.iter().map(|b| format!("{b:02x}")).collect();
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(SUITE, &[json!({"op":"recode","bytes":stored})]),
        vec![json!(hex)]
    );
}
