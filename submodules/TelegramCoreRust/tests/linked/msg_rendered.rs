use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_rendered";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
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

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.into_iter().zip(&expected).enumerate() {
        assert_eq!(&normalize(actual), expected, "case {index}");
    }
}

fn stamp(text: &str) -> String {
    let mut parts = text.split("timestamp=");
    let mut out = parts.next().unwrap_or_default().to_string();
    for part in parts {
        out.push_str("timestamp=");
        let length = part
            .find(|c: char| !c.is_ascii_digit())
            .unwrap_or(part.len());
        if length == 10 {
            out.push('*');
            out.push_str(&part[length..]);
        } else {
            out.push_str(part);
        }
    }
    out
}
fn normalize(value: Value) -> Value {
    match value {
        Value::String(text) => Value::String(stamp(&text)),
        Value::Array(items) => items.into_iter().map(normalize).collect(),
        other => other,
    }
}
fn person(id: i64, flags: u32, name: &str) -> B {
    let version = if flags & (1 << 14) != 0 { i(1) } else { vec![] };
    tf(0xb1b8cc83, flags | 2, &[i(0), l(id), s(name), version])
}
fn broadcast(id: i64, flags: u32, group: u32, extra: &[B]) -> B {
    tf(
        0x7ad15240,
        group | flags,
        &[i(0), l(id), s("chan"), i(0x37c1011c), i(1), extra.concat()],
    )
}
fn small_group(id: i64, flags: u32) -> B {
    tf(
        0x41cbf256,
        flags,
        &[l(id), s("grp"), i(0x37c1011c), i(2), i(1), i(1)],
    )
}
fn keyboard(flags: u32, placeholder: &str) -> B {
    let buttons = v(&[t(
        0x77608b83,
        &[v(&[tf(0x2f67a72f, 0, &[s("k"), i(0xc9dd90e9)])])],
    )]);
    let tail = if placeholder.is_empty() {
        vec![]
    } else {
        s(placeholder)
    };
    let flags = flags | if placeholder.is_empty() { 0 } else { 1 << 3 };
    tf(0x85dd99d1, flags, &[buttons, tail])
}
fn inline_keys() -> B {
    let buttons = v(&[t(
        0x19420af6,
        &[v(&[tf(0x11c1a322, 0, &[s("k"), i(0xa438619d)])])],
    )]);
    tf(0xb2b15770, 0, &[buttons])
}
fn voice(duration: u32) -> B {
    let attribute = tf(0x9852f9c6, 1 << 10, &[i(duration)]);
    let document = tf(
        0x8fd4c4d8,
        0,
        &[
            l(22),
            l(1),
            y(&[3]),
            i(9),
            s("audio/ogg"),
            l(9),
            i(2),
            v(&[attribute]),
        ],
    );
    tf(0x52d8ccd9, 1 | (1 << 8), &[document])
}
fn photo(id: i64) -> B {
    tf(
        0xfb197a65,
        0,
        &[
            l(id),
            l(1),
            y(&[3]),
            i(9),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn peers() -> Vec<B> {
    vec![
        person(1000, 0, "me"),
        person(10, 0, "ann"),
        person(12, 1 << 24, "scam"),
        person(13, 1 << 14, "bot"),
        person(14, 1 << 26, "fake"),
        broadcast(30, 0, 1 << 5, &[]),
        broadcast(31, (1 << 27) | (1 << 19) | (1 << 25), 1 << 8, &[]),
        small_group(20, 1 << 25),
    ]
}
fn traits(bytes: B) -> Value {
    json!({"op":"traits","bytes":bytes,"peers":peers()})
}
fn with_keys(mut value: Value, keys: &[(&str, Value)]) -> Value {
    for (key, item) in keys {
        value[*key] = item.clone();
    }
    value
}

fn cases_f() -> Vec<Value> {
    let from = |id: i64| ("from", user(id));
    let mut list = vec![];
    let replacement = |namespace: i32| {
        let inner = with_keys(
            json!({"bytes":message(chat(20), 41, 1 << 27, 0, &[
                from(13),
                ("text", s("new")),
                ("media", voice(3)),
                ("markup", inline_keys()),
                ("fwd", forward(0, 50, &[("from", user(12))])),
                ("entities", v(&[entity(0xbd610bc9, 0, 1)])),
            ]),"peers":peers()}),
            &[("namespace", json!(namespace))],
        );
        let outer = message(
            chat(20),
            40,
            0,
            0,
            &[
                from(10),
                ("text", s("old")),
                ("markup", keyboard(0, "")),
                ("paid", l(1)),
            ],
        );
        (inner, outer)
    };
    let (inner, outer) = replacement(8);
    for (state, op) in [
        (0, "traits"),
        (0, "replaced"),
        (1, "traits"),
        (1, "replaced"),
    ] {
        list.push(with_keys(
            traits(outer.clone()),
            &[
                ("op", json!(op)),
                (
                    "extra",
                    json!([["replacement", state, [(1i64 << 32) + 20, 8, 41]]]),
                ),
                ("associated", json!([inner])),
            ],
        ));
    }
    let migrated = tf(
        0x41cbf256,
        1 << 6,
        &[
            l(21),
            s("old"),
            i(0x37c1011c),
            i(2),
            i(1),
            i(1),
            t(0xf35aec28, &[l(30), l(5)]),
        ],
    );
    let mono = tf(
        0x7ad15240,
        1 << 8,
        &[
            i((1 << 17) | (1 << 18)),
            l(32),
            s("mono"),
            i(0x37c1011c),
            i(1),
            l(31),
        ],
    );
    let rendered = |bytes: B, extra_peers: &[B]| {
        let mut all = peers();
        all.extend_from_slice(extra_peers);
        json!({"op":"rendered","bytes":bytes,"peers":all})
    };
    let contact = t(0x70322949, &[s("1"), s("a"), s("b"), s(""), l(12)]);
    let forwarded = forward(
        0,
        50,
        &[
            ("from", channel(30)),
            ("post", i(3)),
            ("savedPeer", channel(31)),
            ("savedMsg", i(4)),
        ],
    );
    list.push(rendered(
        message(
            chat(21),
            50,
            0,
            0,
            &[
                from(10),
                ("fwd", forwarded),
                ("media", contact.clone()),
                ("text", s("t")),
            ],
        ),
        &[migrated.clone()],
    ));
    list.push(rendered(
        message(chat(21), 50, 0, 0, &[from(999), ("text", s("u"))]),
        &[],
    ));
    list.push(rendered(
        message(
            channel(32),
            51,
            0,
            0,
            &[from(10), ("saved", user(14)), ("text", s("m"))],
        ),
        &[mono.clone()],
    ));
    list.push(rendered(
        message(channel(32), 52, 0, 0, &[from(10), ("saved", user(555))]),
        &[mono],
    ));
    let ids = json!([
        [10, 0, 1],
        [10, 0, 2],
        [(1i64 << 32) + 20, 0, 3, 7],
        [(1i64 << 32) + 20, 0, 4, 7],
        [(1i64 << 32) + 20, 1, 5]
    ]);
    list.push(json!({"op":"group","ids":ids}));
    let document = tf(
        0x8fd4c4d8,
        0,
        &[l(22), l(1), y(&[3]), i(9), s("a/b"), l(9), i(2), v(&[])],
    );
    list.push(json!({"op":"media","bytes":photo(61)}));
    list.push(json!({"op":"media","bytes":document.clone()}));
    list.push(json!({"op":"media","bytes":user(1)}));
    list.push(json!({"op":"media","bytes":[1, 2, 3, 4]}));
    for (effect, available) in [
        (Some(77), true),
        (Some(78), true),
        (Some(77), false),
        (None, true),
    ] {
        let opt = match effect {
            Some(id) => vec![from(10), ("effect", l(id))],
            None => vec![from(10)],
        };
        list.push(json!({"op":"effect","bytes":message(user(10), 60, 0, 0, &opt),"peers":peers(),"document":document.clone(),"effects":[76, 77],"available":available}));
    }
    list.push(json!({"op":"isSending","flags":[0, 1, 32, 3, 34, 33]}));
    list
}

#[test]
fn replacements_local_rendering_grouping_media_and_effects() {
    check(
        cases_f(),
        vec![json!("replacement=g20_8_41 callback=g20_8_41 keyboard=0 author='u10' incoming protected sent entities stars=1 engineMedia=0"),json!(["g20 new","[PaidStarsMessageAttribute(stars=StarsAmount(value=1,nanos=0)),EphemeralReplacementMessageAttribute(state=active,replacementMessageId=g20_8_41,receiverId=1),InvertMediaMessageAttribute(),TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..1,type=Bold)]),ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='k',action=disabled)])],flags=8)]","[TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='audio/ogg',size=9,attributes=[Audio(isVoice=true,duration=3)])]",["g20","u10","u12","u13"],[]]),json!("callback=g20_0_40 keyboard=0 author='u10' incoming protected sent entities stars=1 engineMedia=0"),json!(["g20 old","[PaidStarsMessageAttribute(stars=StarsAmount(value=1,nanos=0)),TextEntitiesMessageAttribute(),ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='k',action=text)])],flags=0),EphemeralReplacementMessageAttribute(state=reverted,replacementMessageId=g20_8_41,receiverId=1)]","-",["g20","u10"],[]]),json!([["c30,g21,u10,u12","u10","c30/c30","t",68,100],["c30,g21,u10,u12","u10","c30/c30","t",68,100],"-","-"]),json!([["","-","-","u",68,100],["","-","-","u",68,100],"-","-"]),json!([["c31,c32,u10,u14","u10","-","m",68,100],["c32,u10","u10","-","m",68,100],"-","-"]),json!([["c31,c32,u10","u10","-","",68,100],["c32,u10","u10","-","",68,100],"-","-"]),json!([["g20:g20_0_3,g20_0_4,g20_1_5","u10:u10_0_1,u10_0_2"],["g20:g20_0_3,g20_0_4,g20_1_5","u10:u10_0_1,u10_0_2"],["g20/-:g20_1_5","g20/7:g20_0_3,g20_0_4","u10/-:u10_0_1,u10_0_2"],["g20/-:g20_1_5","g20/7:g20_0_3,g20_0_4","u10/-:u10_0_1,u10_0_2"],["g20:g20_0_3>g20_0_3,u10_0_1>g20_1_5,u10_0_2>g20_0_4","u10:g20_0_4>u10_0_2,g20_1_5>u10_0_1"]]),json!("TelegramMediaImage(imageId=m0:61,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=61,accessHash=1,sizeSpec='x',size=30,fileReference=x03),typeHint=generic)],reference=cloud(imageId=61,accessHash=1,fileReference=x03),flags=0)"),json!("TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='a/b',size=9)"),json!("-"),json!("-"),json!("e77"),json!("-"),json!("-"),json!("-"),json!([false,true,true,false,false,true])],
    );
}

fn restricted(id: i64, platform: &str) -> B {
    let rule = t(0xd072acb4, &[s(platform), s("sensitive"), s("r")]);
    tf(
        0xb1b8cc83,
        (1 << 18) | 2,
        &[i(0), l(id), s("adult"), v(&[rule])],
    )
}

#[test]
fn replacement_merges_associations_and_attributes_drive_accessors() {
    let inner = with_keys(
        json!({"bytes":message(chat(20), 41, 0, 0, &[("from", user(13)), ("text", s("new"))]),"peers":peers()}),
        &[
            ("namespace", json!(8)),
            (
                "associated",
                json!([{"bytes":message(chat(20), 30, 0, 0, &[("from", user(13))]),"peers":peers()}]),
            ),
            (
                "extras",
                json!({"ids":[[(1_i64 << 32) | 20, 0, 7], [(1_i64 << 32) | 20, 0, 9]],"media":[[5, 2], [5, 3]],"stories":[[10, 2], [10, 3]]}),
            ),
        ],
    );
    let mut merged = with_keys(
        traits(message(
            chat(20),
            40,
            0,
            0,
            &[("from", user(10)), ("text", s("old"))],
        )),
        &[
            ("op", json!("merged")),
            (
                "extra",
                json!([["replacement", 0, [(1_i64 << 32) | 20, 8, 41]]]),
            ),
            (
                "extras",
                json!({"ids":[[(1_i64 << 32) | 20, 0, 6], [(1_i64 << 32) | 20, 0, 7]],"media":[[5, 1], [5, 2]],"stories":[[10, 1], [10, 2]]}),
            ),
        ],
    );
    merged["associated"] = json!([inner]);
    let plain = |id: u32| message(user(10), id, 0, 0, &[("from", user(10))]);
    let spoken = |id: u32| {
        message(
            user(10),
            id,
            0,
            0,
            &[("from", user(10)), ("media", voice(12))],
        )
    };
    let sensitive = |platform: &str| json!({"op":"traits","bytes":plain(50),"peers":[person(1000, 0, "me"), restricted(10, platform)]});
    check(
        vec![
            merged,
            sensitive("ios"),
            sensitive("all"),
            sensitive("android"),
            with_keys(
                traits(spoken(51)),
                &[("extra", json!([["autoclear", 30]]))],
            ),
            with_keys(traits(plain(52)), &[("extra", json!([["autoclear", 30]]))]),
            with_keys(traits(plain(53)), &[("extra", json!([["preview", 1]]))]),
            with_keys(traits(plain(54)), &[("extra", json!([["invert"]]))]),
        ],
        vec![
            json!(["new",["g20_0_30","g20_8_41"],["g20_0_6","g20_0_7","g20_0_9"],["m5:1","m5:2","m5:3"],["u10/1","u10/2","u10/3"]]),
            json!("callback=u10_0_50 author='u10' incoming sensitive sent entities engineMedia=0"),
            json!("callback=u10_0_50 author='u10' incoming sensitive sent entities engineMedia=0"),
            json!("callback=u10_0_50 author='u10' incoming sent entities engineMedia=0"),
            json!("callback=u10_0_51 author='u10' incoming secretDuration=12.0 sent entities effectiveMedia=['m5:22'] engineMedia=1 hidesMedia"),
            json!("callback=u10_0_52 author='u10' incoming sent entities engineMedia=0"),
            json!("callback=u10_0_53 author='u10' incoming sent entities preview engineMedia=0"),
            json!("callback=u10_0_54 author='u10' incoming sent entities invert invertAttribute engineMedia=0"),
        ],
    );
}
