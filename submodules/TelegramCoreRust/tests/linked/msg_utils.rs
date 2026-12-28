use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_utils";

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
fn custom(id: i64) -> B {
    t(0x8935fc73, &[l(id)])
}
fn count(chosen: Option<u32>, id: i64, total: u32) -> B {
    match chosen {
        Some(order) => tf(0xa3d1cb80, 1, &[i(order), custom(id), i(total)]),
        None => tf(0xa3d1cb80, 0, &[custom(id), i(total)]),
    }
}
fn reactor(peer: B, id: i64) -> B {
    tf(0x8c79b63c, 0, &[peer, i(5), custom(id)])
}
fn reactions(flags: u32, counts: &[B], recent: &[B]) -> B {
    tf(0x0a339f0b, flags | 2, &[v(counts), v(recent)])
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
fn paid() -> B {
    t(0xa8852491, &[l(7), v(&[tf(0xad628cc8, 0, &[])])])
}
fn rich_photo() -> B {
    let block = tf(
        0x1759c560,
        0,
        &[l(21), t(0x6f747657, &[i(0xdc3d824f), i(0xdc3d824f)])],
    );
    tf(0xbaf39d8b, 0, &[v(&[block]), v(&[photo(21)]), v(&[])])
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
    let plain = |id: u32, extra: u32, opt: &[(&str, B)]| {
        let mut all = vec![from(10)];
        all.extend_from_slice(opt);
        message(user(10), id, extra, 0, &all)
    };
    let in_channel = |peer: i64, from_id: B, extra: u32| {
        message(channel(peer), 5, extra, 0, &[("from", from_id)])
    };
    let mut list = vec![traits(plain(1, 0, &[]))];
    for (extra, markup) in [
        (0, keyboard(4, "p")),
        (1 << 4, keyboard(4 | 32, "p")),
        (0, keyboard(32, "q")),
        (1 << 13, keyboard(0, "")),
        (0, inline_keys()),
    ] {
        list.push(traits(plain(2, extra, &[("markup", markup)])));
    }
    list.push(traits(message(user(10), 3, 0, 0, &[from(12)])));
    list.push(traits(message(user(10), 3, 0, 0, &[from(14)])));
    for author in [12, 14] {
        list.push(traits(plain(
            4,
            0,
            &[("fwd", forward(0, 50, &[("from", user(author))]))],
        )));
        list.push(traits(plain(5, 0, &[("via", l(author))])));
    }
    list.push(traits(plain(6, 0, &[("via", l(13))])));
    for bot in [12, 14] {
        list.push(traits(message(
            user(bot),
            6,
            0,
            0,
            &[from(10), ("via", l(bot))],
        )));
    }

    let saved = |extra: u32, opt: &[(&str, B)]| {
        let mut all = vec![("from", user(1000))];
        all.extend_from_slice(opt);
        traits(message(user(1000), 7, extra, 0, &all))
    };
    list.push(saved(0, &[]));
    list.push(saved(0, &[("fwd", forward(0, 50, &[("from", user(10))]))]));
    list.push(saved(
        0,
        &[("fwd", forward(0, 50, &[("from", user(1000))]))],
    ));
    list.push(saved(
        0,
        &[("fwd", forward(1 << 11, 50, &[("from", user(10))]))],
    ));
    list.push(saved(
        0,
        &[(
            "fwd",
            forward(0, 50, &[("from", user(10)), ("savedFrom", user(1000))]),
        )],
    ));
    list.push(saved(
        0,
        &[(
            "fwd",
            forward(0, 50, &[("from", user(10)), ("savedFrom", user(12))]),
        )],
    ));
    list.push(saved(
        0,
        &[(
            "fwd",
            forward(
                0,
                50,
                &[
                    ("from", channel(30)),
                    ("savedPeer", channel(30)),
                    ("savedMsg", i(9)),
                ],
            ),
        )],
    ));
    list.push(saved(
        0,
        &[("fwd", forward(1 << 7, 50, &[("from", user(10))]))],
    ));
    list.push(saved(
        0,
        &[("fwd", forward(1 << 7, 50, &[("name", s("x"))]))],
    ));

    list.push(traits(in_channel(30, user(1000), 2)));
    list.push(traits(in_channel(31, user(1000), 2)));
    list.push(traits(in_channel(30, user(10), 2)));
    list.push(traits(in_channel(31, user(10), 2)));
    list.push(traits(message(chat(20), 5, 0, 0, &[from(10)])));
    list.push(traits(message(user(10), 5, 2, 0, &[from(1000)])));
    list.push(traits(message(user(10), 5, 1 << 26, 0, &[from(10)])));

    let dated = |date: u32, now: i32| {
        with_keys(
            traits(message(user(10), 8, 2, 0, &[from(1000), ("date", i(date))])),
            &[("namespace", json!(3)), ("now", json!(now))],
        )
    };
    list.push(dated(100, 161));
    list.push(dated(100, 160));
    list.push(dated(0x7ffffffe, 161));
    let flagged = |flags: u32, extra: Value| {
        with_keys(
            traits(plain(9, 2, &[])),
            &[("flags", json!(flags)), ("extra", extra)],
        )
    };
    list.push(flagged(2, json!([])));
    list.push(flagged(3, json!([])));
    list.push(flagged(1, json!([])));
    list.push(flagged(32, json!([["sending", 0]])));
    list.push(flagged(32, json!([["sending", 1]])));
    list.push(flagged(0, json!([["outgoingEphemeral", 13, 1]])));
    list.push(flagged(32, json!([["outgoingEphemeral", 13, 0]])));
    list.push(with_keys(
        traits(plain(10, 0, &[("ttl", i(30)), ("media", voice(12))])),
        &[],
    ));
    list.push(with_keys(
        traits(plain(10, 0, &[("media", voice(12))])),
        &[],
    ));
    list.push(traits(plain(
        11,
        0,
        &[
            (
                "restriction",
                v(&[t(0xd072acb4, &[s("ios"), s("sensitive"), s("x")])]),
            ),
            ("effect", l(77)),
            ("fact", tf(0xb89bfccf, 1, &[l(3)])),
            ("paid", l(25)),
            ("author", s("sig")),
            ("entities", v(&[entity(0xbd610bc9, 0, 0)])),
            ("media", paid()),
        ],
    )));
    list.push(with_keys(
        traits(plain(12, 1 << 27, &[])),
        &[(
            "extra",
            json!([
                ["processing", 1],
                ["derived"],
                ["guest", 13],
                ["videoTimestamp", 3],
                ["businessBot", 13],
                ["ad"],
            ]),
        )],
    ));
    list.push(traits(plain(13, 0, &[("rich", rich_photo())])));

    let channel_reactions = |peer: B, flags: u32| {
        traits(message(
            peer,
            14,
            0,
            0,
            &[
                from(10),
                (
                    "reactions",
                    reactions(
                        flags,
                        &[count(Some(0), 1, 2), count(None, 2, 1)],
                        &[
                            reactor(user(10), 1),
                            reactor(user(999), 2),
                            reactor(user(12), 2),
                        ],
                    ),
                ),
            ],
        ))
    };
    list.push(channel_reactions(channel(31), 0));
    list.push(channel_reactions(channel(30), 0));
    list.push(channel_reactions(user(10), 0));
    list.push(channel_reactions(user(1000), 8));
    list.push(traits(message(
        user(1000),
        14,
        0,
        0,
        &[from(1000), ("reactions", reactions(0, &[], &[]))],
    )));
    let base = reactions(
        0,
        &[
            count(Some(0), 1, 2),
            count(None, 2, 1),
            count(Some(1), 3, 1),
        ],
        &[
            reactor(user(1000), 1),
            reactor(user(10), 1),
            reactor(user(1000), 3),
        ],
    );
    let pending = |extra: Value, with_base: bool| {
        let mut opt = vec![from(10)];
        if with_base {
            opt.push(("reactions", base.clone()));
        }
        with_keys(
            traits(message(user(10), 15, 0, 0, &opt)),
            &[("extra", extra)],
        )
    };
    list.push(pending(
        json!([["pendingReactions", 1000, [[1], [2], [4], [5]]]]),
        true,
    ));
    list.push(pending(
        json!([["pendingReactions", 1000, [[2, 12]]]]),
        true,
    ));
    list.push(pending(json!([["pendingReactions", 1000, []]]), true));
    list.push(pending(json!([["pendingReactions", 1000, [[1]]]]), false));
    list.push(pending(json!([["pendingReactions", 1000, []]]), false));
    list.push(pending(json!([["pendingReactions", null, [[1]]]]), false));
    list.push(pending(
        json!([["pendingStars", 1000, 5, "anonymous"]]),
        false,
    ));
    list.push(pending(
        json!([["pendingStars", 1000, 5, "default"]]),
        false,
    ));
    list.push(pending(json!([["pendingStars", 1000, 5, "14"]]), false));
    list.push(pending(
        json!([["pendingStars", 1000, 5, "anonymous"]]),
        true,
    ));
    list.push(pending(json!([["pendingStars", 1000, 5, "default"]]), true));
    list.push(pending(json!([["pendingStars", 1000, 5, "14"]]), true));
    let top = tf(
        0x0a339f0b,
        16,
        &[
            v(&[tf(0xa3d1cb80, 0, &[i(0x523da4eb), i(3)])]),
            v(&[tf(0x4ba3a95a, 2 | 8, &[user(10), i(4)])]),
        ],
    );
    list.push(with_keys(
        traits(message(user(10), 16, 0, 0, &[from(10), ("reactions", top)])),
        &[("extra", json!([["pendingStars", 1000, 5, "default"]]))],
    ));

    let ephemeral = |namespace: i32, peer: B, from_id: i64, extra: Value, incoming: bool| {
        with_keys(
            traits(message(
                peer,
                17,
                if incoming { 0 } else { 2 },
                0,
                &[from(from_id)],
            )),
            &[("namespace", json!(namespace)), ("extra", extra)],
        )
    };
    list.push(ephemeral(7, chat(20), 13, json!([]), true));
    list.push(ephemeral(
        7,
        chat(20),
        1000,
        json!([["ephemeral", 13]]),
        false,
    ));
    list.push(ephemeral(
        7,
        chat(20),
        10,
        json!([["ephemeral", 0], ["outgoingEphemeral", 13, 0]]),
        false,
    ));
    list.push(ephemeral(
        7,
        chat(20),
        10,
        json!([["ephemeral", 10]]),
        false,
    ));
    list.push(ephemeral(7, chat(20), 1000, json!([]), true));
    list.push(ephemeral(
        8,
        channel(30),
        10,
        json!([["ephemeral", 13]]),
        false,
    ));
    list.push(ephemeral(8, channel(30), 10, json!([]), false));
    list.push(ephemeral(
        8,
        chat(20),
        10,
        json!([["ephemeral", 13]]),
        false,
    ));
    list.push(ephemeral(8, channel(31), 13, json!([]), true));
    for (namespace, extra) in [
        (7, json!([["ephemeral", 13]])),
        (7, json!([["ephemeral", 0], ["outgoingEphemeral", 13, 0]])),
        (8, json!([["ephemeral", 13]])),
        (8, json!([])),
    ] {
        let forwarded = forward(0, 50, &[("from", user(13))]);
        list.push(with_keys(
            traits(message(
                channel(30),
                18,
                2,
                0,
                &[from(10), ("fwd", forwarded)],
            )),
            &[("namespace", json!(namespace)), ("extra", extra)],
        ));
    }

    list
}

#[test]
fn message_traits_follow_attributes_peers_namespaces_and_reactions() {
    check(
        cases_f(),
        vec![json!("callback=u10_0_1 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_2 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_2 keyboard=6 placeholder='p' personal setupReply author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_2 keyboard=4 placeholder='q' setupReply author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_2 keyboard=0 muted author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_2 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_3 scam author='u12' incoming sent entities engineMedia=0"),json!("callback=u10_0_3 fake author='u14' incoming sent entities engineMedia=0"),json!("callback=u10_0_4 scam author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_5 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_4 fake author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_5 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_6 author='u10' incoming sent entities engineMedia=0"),json!("callback=u12_0_6 scam author='u10' incoming sent entities engineMedia=0"),json!("callback=u14_0_6 fake author='u10' incoming sent entities engineMedia=0"),json!("callback=u1000_0_7 author='u1000' sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 author='u1000' incoming sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 author='u1000' sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 sourceAuthor author='u1000' sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 sourceAuthor author='u1000' sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 sourceAuthor author='u1000' incoming sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 sourceReference author='c30' incoming sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 author='u10' incoming sent entities tagReactions engineMedia=0"),json!("callback=u1000_0_7 author='u1000' incoming sent entities tagReactions engineMedia=0"),json!("callback=c30_0_5 author='u1000' incoming sent entities engineMedia=0"),json!("callback=c31_0_5 author='u1000' protected sent entities engineMedia=0"),json!("callback=c30_0_5 author='u10' incoming sent entities engineMedia=0"),json!("callback=c31_0_5 author='u10' protected sent entities engineMedia=0"),json!("callback=g20_0_5 author='u10' incoming protected sent entities engineMedia=0"),json!("callback=u10_0_5 author='u1000' sent entities engineMedia=0"),json!("callback=u10_0_5 author='u10' incoming protected sent entities engineMedia=0"),json!("callback=u10_3_8 author='u1000' failed sent entities engineMedia=0"),json!("callback=u10_3_8 author='u1000' sent entities engineMedia=0"),json!("callback=u10_3_8 author='u1000' sent entities engineMedia=0"),json!("callback=u10_0_9 author='u10' failed entities engineMedia=0"),json!("callback=u10_0_9 author='u10' failed entities engineMedia=0"),json!("callback=u10_0_9 author='u10' entities engineMedia=0"),json!("callback=u10_0_9 author='u10' entities engineMedia=0"),json!("callback=u10_0_9 author='u10' sent entities engineMedia=0"),json!("callback=u10_0_9 outgoingEphemeral author='u10' failed ephemeral entities engineMedia=0"),json!("callback=u10_0_9 outgoingEphemeral author='u10' ephemeral entities engineMedia=0"),json!("callback=u10_0_10 author='u10' incoming secretDuration=12.0 sent entities effectiveMedia=['m5:22'] engineMedia=1 hidesMedia"),json!("callback=u10_0_10 author='u10' incoming sent entities effectiveMedia=['m5:22'] engineMedia=1"),json!("callback=u10_0_11 author='u10' incoming sensitive sent factCheck entities restricted paidContent signature='sig' stars=25 effectiveMedia=['TelegramMediaPaidContent'] engineMedia=1 hidesMedia"),json!("callback=u10_0_12 author='u10' incoming sent ad businessBot derived videoTimestamp guest entities processing engineMedia=0"),json!("callback=u10_0_13 author='u10' incoming sent entities richText effectiveMedia=['m0:21'] engineMedia=1"),json!("callback=c31_0_14 author='u10' incoming protected sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(2),peerId=u999,timestamp=5),RecentPeer(value=custom(2),peerId=u12,timestamp=5)]) effectiveList=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)] reactors=custom(1):u10 entities engineMedia=0"),json!("callback=c30_0_14 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(2),peerId=u999,timestamp=5),RecentPeer(value=custom(2),peerId=u12,timestamp=5)]) effectiveList=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)] entities engineMedia=0"),json!("callback=u10_0_14 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(2),peerId=u999,timestamp=5),RecentPeer(value=custom(2),peerId=u12,timestamp=5)]) effectiveList=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)] reactors=custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u1000_0_14 author='u10' sent reactions hasReactions effective=ReactionsMessageAttribute(isTags=true,reactions=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(2),peerId=u999,timestamp=5),RecentPeer(value=custom(2),peerId=u12,timestamp=5)]) effectiveList=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1)] reactors=custom(1):u1000,custom(1):u1000,custom(2):u1000 entities tagReactions engineMedia=0"),json!("callback=u1000_0_14 author='u1000' sent reactions entities tagReactions engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=2,chosenOrder=2147483547),MessageReaction(value=custom(4),count=1,chosenOrder=2147483548),MessageReaction(value=custom(5),count=1,chosenOrder=2147483549)],recentPeers=[RecentPeer(value=custom(2),isMy=true,peerId=u1000,timestamp=*),RecentPeer(value=custom(4),isMy=true,peerId=u1000,timestamp=*),RecentPeer(value=custom(5),isMy=true,peerId=u1000,timestamp=*)]) effectiveList=[MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=2,chosenOrder=2147483547),MessageReaction(value=custom(4),count=1,chosenOrder=2147483548),MessageReaction(value=custom(5),count=1,chosenOrder=2147483549)] reactors=custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=1),MessageReaction(value=custom(2),count=2,chosenOrder=2147483547)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(2),isMy=true,peerId=u12,timestamp=*)]) effectiveList=[MessageReaction(value=custom(1),count=1),MessageReaction(value=custom(2),count=2,chosenOrder=2147483547)] reactors=custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=custom(1),count=1),MessageReaction(value=custom(2),count=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u10,timestamp=5)]) effectiveList=[MessageReaction(value=custom(1),count=1),MessageReaction(value=custom(2),count=1)] reactors=custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent hasReactions effective=ReactionsMessageAttribute(isTags=true,reactions=[MessageReaction(value=custom(1),count=1,chosenOrder=2147483547)],recentPeers=[RecentPeer(value=custom(1),isMy=true,peerId=u1000,timestamp=*)]) effectiveList=[MessageReaction(value=custom(1),count=1,chosenOrder=2147483547)] entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent hasReactions entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactors=stars:u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactors=stars:u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactors=stars:u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u1000,timestamp=5),RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(3),peerId=u1000,timestamp=5)],topPeers=[TopPeer(peerId=u1000,count=5,isMy=true,isAnonymous=true)]) effectiveList=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)] reactors=stars:u10,custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u1000,timestamp=5),RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(3),peerId=u1000,timestamp=5)],topPeers=[TopPeer(peerId=u1000,count=5,isMy=true)]) effectiveList=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)] reactors=stars:u10,custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_15 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)],recentPeers=[RecentPeer(value=custom(1),peerId=u1000,timestamp=5),RecentPeer(value=custom(1),peerId=u10,timestamp=5),RecentPeer(value=custom(3),peerId=u1000,timestamp=5)],topPeers=[TopPeer(peerId=u14,count=5,isMy=true)]) effectiveList=[MessageReaction(value=stars,count=5,chosenOrder=-1),MessageReaction(value=custom(1),count=2,chosenOrder=0),MessageReaction(value=custom(2),count=1),MessageReaction(value=custom(3),count=1,chosenOrder=1)] reactors=stars:u10,custom(1):u10,custom(2):u10 entities engineMedia=0"),json!("callback=u10_0_16 author='u10' incoming sent reactions hasReactions effective=ReactionsMessageAttribute(reactions=[MessageReaction(value=stars,count=8,chosenOrder=-1)],topPeers=[TopPeer(peerId=u10,count=9,isMy=true)]) effectiveList=[MessageReaction(value=stars,count=8,chosenOrder=-1)] reactors=stars:u10 entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(botPeerId=u13,authorId=u13) replyBot=u13 callback=g20_7_17 author='u13' incoming protected sent entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u1000) replyBot=u13 callback=g20_7_17 author='u1000' protected sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10) callback=g20_7_17 outgoingEphemeral author='u10' protected sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10) replyBot=u10 callback=g20_7_17 author='u10' protected sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u1000) callback=g20_7_17 author='u1000' protected sent entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10,sourceId=c30,sourceMessageId=c30_8_17) callback=c30_8_17 author='u10' incoming sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10,sourceId=c30,sourceMessageId=c30_8_17) callback=c30_8_17 author='u10' incoming sent entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10) callback=g20_8_17 author='u10' protected sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(botPeerId=u13,authorId=u13,inlineBotPeerId=u13) callback=c31_8_17 author='u13' incoming protected sent entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(botPeerId=u13,authorId=u13) replyBot=u13 callback=c30_7_18 author='u10' incoming sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(botPeerId=u13,authorId=u13) callback=c30_7_18 outgoingEphemeral author='u10' incoming sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(botPeerId=u13,authorId=c30,sourceId=c30,sourceMessageId=c30_8_18,inlineBotPeerId=u13) callback=c30_8_18 author='u10' incoming sent ephemeral entities engineMedia=0"),json!("forwardParams=EphemeralForwardParams(authorId=u10,sourceId=c30,sourceMessageId=c30_8_18) callback=c30_8_18 author='u10' incoming sent entities engineMedia=0")],
    );
}
