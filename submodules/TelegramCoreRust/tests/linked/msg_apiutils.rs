use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_apiutils";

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

fn peer_user(id: i64) -> B {
    t(0x59511722, &[l(id)])
}
fn peer_channel(id: i64) -> B {
    t(0xa2a5371e, &[l(id)])
}
fn admin(flags: u32) -> B {
    tf(0x5fb224d5, flags, &[])
}
fn banned(flags: u32, until: u32) -> B {
    tf(0x9f120418, flags, &[i(until)])
}

fn plain_member(flags: u32, id: i64, date: u32, tail: &[B]) -> B {
    tf(0x1bd54456, flags, &[l(id), i(date), tail.concat()])
}
fn creator(flags: u32, id: i64, rights: u32, tail: &[B]) -> B {
    tf(0x2fe601d3, flags, &[l(id), admin(rights), tail.concat()])
}
fn admin_member(flags: u32, id: i64, promoted: i64, date: u32, rights: u32, tail: &[B]) -> B {
    let inviter = if flags & 2 != 0 { l(1) } else { vec![] };
    tf(
        0x34c3bb53,
        flags,
        &[
            l(id),
            inviter,
            l(promoted),
            i(date),
            admin(rights),
            tail.concat(),
        ],
    )
}
fn banned_member(flags: u32, peer: B, by: i64, date: u32, rights: B, tail: &[B]) -> B {
    tf(
        0xd5f0ad91,
        flags,
        &[peer, l(by), i(date), rights, tail.concat()],
    )
}

fn participant_bytes() -> Vec<B> {
    vec![
        plain_member(0, 5, 100, &[]),
        plain_member(1 | 4, 5, 100, &[i(900), s("vip")]),
        creator(0, 6, 1 | 512, &[]),
        creator(1, 6, 0, &[s("boss")]),
        admin_member(1, 7, 8, 200, 8 | 16, &[]),
        admin_member(2 | 4, 7, 8, 200, 0, &[s("mod")]),
        banned_member(0, peer_user(9), 10, 300, banned(1 | 2, 0x7fffffff), &[]),
        banned_member(1 | 4, peer_channel(11), 10, 300, banned(2, 50), &[s("out")]),
        tf(0xa9478a1a, 0, &[l(12), l(13), i(400)]),
        tf(
            0xa9478a1a,
            1 | 2 | 4,
            &[l(12), l(13), i(400), i(500), s("me")],
        ),
        t(0x1b03f006, &[peer_user(14)]),
        t(0x1b03f006, &[peer_channel(15)]),
    ]
}

fn participant_cases() -> Vec<Value> {
    participant_bytes()
        .into_iter()
        .map(|x| json!({"op":"participant","bytes":x}))
        .collect()
}

fn participant_equality_cases() -> Vec<Value> {
    let members = vec![
        plain_member(0, 5, 100, &[]),
        plain_member(0, 4, 100, &[]),
        plain_member(0, 5, 101, &[]),
        plain_member(4, 5, 100, &[s("r")]),
        plain_member(1, 5, 100, &[i(900)]),
        admin_member(0, 5, 8, 100, 8, &[]),
        admin_member(0, 5, 8, 100, 16, &[]),
        admin_member(0, 5, 9, 100, 8, &[]),
        admin_member(1, 5, 8, 100, 8, &[]),
        banned_member(0, peer_user(5), 10, 100, banned(1, 0), &[]),
        banned_member(0, peer_user(5), 10, 100, banned(2, 0), &[]),
        banned_member(0, peer_user(5), 10, 100, banned(1, 9), &[]),
        banned_member(0, peer_user(5), 11, 100, banned(1, 0), &[]),
        banned_member(1, peer_user(5), 10, 100, banned(1, 0), &[]),
    ];
    let creators = vec![
        creator(0, 5, 1, &[]),
        creator(0, 5, 2, &[]),
        creator(0, 4, 1, &[]),
        creator(1, 5, 1, &[s("r")]),
        plain_member(0, 5, 100, &[]),
    ];
    vec![
        json!({"op":"participantEquals","list":members}),
        json!({"op":"participantEquals","list":creators}),
        json!({"op":"participantList","list":participant_bytes()}),
    ]
}

fn stored_int(key: u8, value: u32) -> B {
    cat(&[vec![1, key, 0], i(value)])
}
fn stored_long(key: u8, value: i64) -> B {
    cat(&[vec![1, key, 1], l(value)])
}

fn participant_decode_cases() -> Vec<Value> {
    [
        cat(&[
            stored_int(b'r', 2),
            stored_long(b'i', 21),
            stored_int(b't', 77),
        ]),
        cat(&[
            stored_int(b'r', 0),
            stored_long(b'i', 22),
            stored_int(b't', 78),
        ]),
        cat(&[stored_int(b'r', 1), stored_long(b'i', 23)]),
        vec![],
    ]
    .into_iter()
    .map(|x| json!({"op":"participantDecode","bytes":x}))
    .collect()
}

fn document(flags: u32, mime: &str, middle: &[B], attributes: &[B]) -> B {
    tf(
        0x8fd4c4d8,
        flags,
        &[
            l(500),
            l(501),
            y(&[7]),
            i(1),
            s(mime),
            l(4096),
            middle.concat(),
            i(3),
            v(attributes),
        ],
    )
}
fn file_name(name: &str) -> B {
    t(0x15590068, &[s(name)])
}

fn bot_cases() -> Vec<Value> {
    let photo = t(
        0xfb197a65,
        &[
            i(0),
            l(600),
            l(601),
            y(&[1]),
            i(5),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    );
    let commands = v(&[
        tf(0x9852d6d2, 0, &[s("start"), s("Start")]),
        tf(0x9852d6d2, 1, &[s("secret"), s("Only you")]),
    ]);
    let settings = tf(0xc99b1950, 31, &[y(&[9, 8]), i(1), i(2), i(3), i(4)]);
    let verifier = tf(
        0xa12aefff,
        3,
        &[
            l(700),
            s("Acme"),
            t(
                0x751f3146,
                &[s("checked"), v(&[t(0xbd610bc9, &[i(0), i(7)])])],
            ),
        ],
    );
    let full = tf(
        0x4d8a0299,
        1 | 2 | 4 | 8 | 16 | 32 | 128 | 256 | 512,
        &[
            l(5),
            s("about"),
            photo,
            document(0, "video/mp4", &[], &[file_name("v.mp4")]),
            commands,
            t(0xc7b57ce6, &[s("Open"), s("https://m")]),
            s("https://privacy"),
            settings,
            verifier,
        ],
    );
    [
        tf(0x4d8a0299, 0, &[]),
        full,
        tf(0x4d8a0299, 8, &[t(0x4258c205, &[])]),
        tf(0x4d8a0299, 8, &[t(0x7533a588, &[])]),
        tf(0x4d8a0299, 256, &[tf(0xc99b1950, 0, &[])]),
        tf(0x4d8a0299, 512, &[tf(0xa12aefff, 0, &[l(701), s("Org")])]),
    ]
    .into_iter()
    .map(|x| json!({"op":"bot","bytes":x}))
    .collect()
}

fn sticker_set(kind: u32, tail: &[B]) -> B {
    t(kind, tail)
}

fn webpage(flags: u32, tail: &[B]) -> B {
    tf(
        0xe89c45b2,
        flags,
        &[l(800), s("https://w"), s("w"), i(42), tail.concat()],
    )
}

fn webpage_cases() -> Vec<Value> {
    let sticker = document(0, "image/webp", &[], &[file_name("s.webp")]);
    let empty = t(0x36f8c871, &[l(1)]);
    let gift = tf(0x313a9547, 0, &[l(900), sticker.clone(), l(25), l(20)]);
    let broken_gift = tf(0x313a9547, 0, &[l(901), empty.clone(), l(25), l(20)]);
    let attributes = v(&[
        tf(
            0x54b56617,
            3,
            &[
                v(&[sticker.clone(), empty.clone()]),
                tf(0xfa58b6d4, 0, &[t(0xc3a12462, &[]), i(0x112233)]),
            ],
        ),
        tf(0x54b56617, 0, &[]),
        tf(0x50cc03d3, 3, &[v(&[sticker.clone(), empty.clone()])]),
        tf(0x50cc03d3, 0, &[v(&[])]),
        t(0xcf6f6db8, &[gift.clone()]),
        t(0xcf6f6db8, &[broken_gift.clone()]),
        t(0x31cad303, &[v(&[sticker.clone(), empty.clone()])]),
        t(0x01c641c2, &[gift.clone(), i(1234)]),
        t(0x01c641c2, &[broken_gift.clone(), i(1234)]),
        tf(0x2e94c3e7, 0, &[peer_channel(801), i(9)]),
        t(0x7781fe18, &[l(802)]),
    ]);
    let photo = t(
        0xfb197a65,
        &[
            i(0),
            l(600),
            l(601),
            y(&[1]),
            i(5),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    );
    let page = tf(0x98657f0d, 0, &[s("https://w"), v(&[]), v(&[]), v(&[])]);
    let everything = webpage(
        0x17ff | (1 << 13) | (1 << 14),
        &[
            s("article"),
            s("Site"),
            s("Title"),
            s("Text"),
            photo,
            s("https://embed"),
            s("video/mp4"),
            i(640),
            i(360),
            i(61),
            s("Author"),
            sticker,
            page,
            attributes,
        ],
    );
    [
        tf(0x211a1788, 0, &[l(1)]),
        tf(0x7311ca11, 0, &[]),
        tf(0xb0d13e47, 1, &[l(2), s("https://p"), i(33)]),
        tf(0xb0d13e47, 0, &[l(3), i(34)]),
        webpage(0, &[]),
        everything,
    ]
    .into_iter()
    .map(|x| json!({"op":"webpage","bytes":x}))
    .collect()
}

fn preview_cases() -> Vec<Value> {
    let variants = json!([
        [false, null, false, false],
        [true, null, false, false],
        [false, false, false, false],
        [false, true, false, false],
        [false, null, true, false],
        [false, null, false, true]
    ]);
    vec![json!({"op":"preview","list":variants})]
}

fn file_cases() -> Vec<Value> {
    let sets = [
        sticker_set(0xffb62b95, &[]),
        sticker_set(0x9de7a269, &[l(1), l(2)]),
        sticker_set(0x861cc8a0, &[s("pack")]),
        sticker_set(0x028703c8, &[]),
        sticker_set(0xe67f520e, &[s("dice")]),
        sticker_set(0x0cde3739, &[]),
        sticker_set(0xc88b3b02, &[]),
        sticker_set(0x04c4d4ce, &[]),
        sticker_set(0x29d0f5ee, &[]),
        sticker_set(0x49748553, &[]),
        sticker_set(0x44c1f8e9, &[]),
        sticker_set(0x1cf671a0, &[]),
    ];
    let mut stickers: Vec<B> = sets
        .iter()
        .map(|set| tf(0x6319d612, 0, &[s("a"), set.clone()]))
        .collect();
    stickers.push(tf(
        0x6319d612,
        1,
        &[
            s("m"),
            sets[1].clone(),
            t(0xaed6dbb2, &[i(2), d(0.5), d(-0.25), d(1.5)]),
        ],
    ));
    let others = [
        file_name("n.bin"),
        t(0x9801d2f7, &[]),
        t(0x6c37c15c, &[i(64), i(32)]),
        t(0x11b58939, &[]),
        tf(0x34b22519, 0, &[d(1.5), i(100), i(50)]),
        tf(
            0x34b22519,
            127,
            &[
                d(2.5),
                i(320),
                i(240),
                i(4096),
                d(0.75),
                s("h264"),
                t(0xd42e08eb, &[v(&[])]),
            ],
        ),
        tf(0x9852f9c6, 0, &[i(3)]),
        tf(
            0x9852f9c6,
            1024 | 7,
            &[i(4), s("Song"), s("Band"), y(&[1, 2, 3])],
        ),
        tf(0xfd149899, 0, &[s("p"), sets[2].clone()]),
        tf(0xfd149899, 3, &[s("f"), sets[0].clone()]),
    ];
    let thumbs = v(&[
        t(0x0e17e23c, &[s("e")]),
        t(0x75c78e60, &[s("m"), i(100), i(50), i(999)]),
        t(0x021e1ad6, &[s("c"), i(90), i(45), y(&[1])]),
        t(0xfa3efb95, &[s("p"), i(800), i(400), v(&[i(10), i(20)])]),
        t(0xd8214d41, &[s("j"), y(&[4, 5])]),
    ]);
    let stripped = v(&[t(0xe0b0bc2e, &[s("i"), y(&[6])])]);
    let video = v(&[
        tf(0xde33b094, 0, &[s("v"), i(200), i(100), i(5)]),
        t(0xf85c413c, &[l(1), v(&[i(2)])]),
        t(0xda082fe, &[sets[2].clone(), l(3), v(&[])]),
    ]);
    let plain = document(0, "text/plain", &[], &[]);
    let empty = t(0x36f8c871, &[l(1)]);
    let mut cases = vec![
        json!({"op":"file","bytes":empty}),
        json!({"op":"file","bytes":plain}),
        json!({"op":"file","bytes":document(0, "application/x", &[], &others)}),
        json!({"op":"file","bytes":document(3, "video/mp4", &[thumbs, video], &[])}),
        json!({"op":"file","bytes":document(1, "image/webp", &[stripped], &[stickers[1].clone(), t(0x11b58939, &[])])}),
        json!({"op":"file","bytes":plain,"alternatives":[empty, document(0, "video/webm", &[], &[file_name("alt")])]}),
        json!({"op":"fileMeta","bytes":document(0, "a/b", &[], &[])}),
        json!({"op":"fileMeta","bytes":document(0, "a/b", &[], &[others[2].clone(), others[6].clone()])}),
        json!({"op":"fileMeta","bytes":document(0, "a/b", &[], &[others[4].clone()])}),
        json!({"op":"fileMeta","bytes":document(0, "a/b", &[], &[others[7].clone(), others[0].clone()])}),
    ];
    cases.extend(
        stickers
            .into_iter()
            .map(|x| json!({"op":"attributes","bytes":document(0, "a/b", &[], &[x])})),
    );
    cases
}

fn wall_settings(flags: u32, tail: &[B]) -> B {
    tf(0x372efcd0, flags, &[tail.concat()])
}
fn wallpaper(flags: u32, document: B, tail: &[B]) -> B {
    t(
        0xa437c3ed,
        &[l(30), i(flags), l(31), s("slug"), document, tail.concat()],
    )
}
fn no_file(id: i64, flags: u32, tail: &[B]) -> B {
    t(0xe0804116, &[l(id), i(flags), tail.concat()])
}

fn wallpaper_cases() -> Vec<Value> {
    let file = document(0, "image/png", &[], &[]);
    let everything = wall_settings(
        255,
        &[i(0xff000001), i(2), i(3), i(4), i(50), i(45), s("sun")],
    );
    [
        wallpaper(0, file.clone(), &[]),
        wallpaper(1 | 2 | 4 | 8 | 16, file.clone(), &[everything.clone()]),
        wallpaper(1, t(0x36f8c871, &[l(1)]), &[]),
        no_file(0, 0, &[]),
        no_file(0, 4, &[wall_settings(128, &[s("moon")])]),
        no_file(5, 4, &[wall_settings(128, &[s("moon")])]),
        no_file(6, 4, &[wall_settings(1, &[i(0xff102030)])]),
        no_file(7, 4, &[wall_settings(1 | 16, &[i(1), i(2), i(90)])]),
        no_file(0, 4, &[everything]),
        no_file(8, 4, &[wall_settings(2 | 4, &[])]),
    ]
    .into_iter()
    .map(|x| json!({"op":"wallpaper","bytes":x}))
    .chain(["builtin", "image", "gradient"].map(|x| json!({"op":"wallpaperLocal","kind":x})))
    .collect()
}

fn geo_cases() -> Vec<Value> {
    let point = tf(0xb2a2f663, 1, &[d(2.5), d(1.5), l(9), i(30)]);
    let exact = tf(0xb2a2f663, 0, &[d(2.5), d(1.5), l(9)]);
    let empty = t(0x1117dd5f, &[]);
    let mut cases = vec![];
    for bytes in [point, exact, empty] {
        cases.push(json!({"op":"geo","bytes":bytes}));
        cases.push(
            json!({"op":"geo","bytes":bytes,"title":"Cafe","heading":90,"live":600,"radius":100}),
        );
    }
    cases.push(json!({"op":"address","bytes":tf(0xde4c5d93, 0, &[s("AE")])}));
    cases.push(json!({"op":"address","bytes":tf(0xde4c5d93, 7, &[s("AE"), s("Dubai"), s("City"), s("Street")])}));
    cases
}

fn quote_cases() -> Vec<Value> {
    let bold = t(0xbd610bc9, &[i(0), i(2)]);
    let mention = t(0xdc7b1140, &[i(0), i(2), l(1000)]);
    let unknown = t(0xdc7b1140, &[i(0), i(2), l(77)]);
    let rich = t(0x6724abc4, &[t(0x744694e0, &[s("r")])]);
    vec![
        json!({"op":"quote"}),
        json!({"op":"quote","text":"hi"}),
        json!({"op":"quote","text":"hi","offset":3,"entities":[bold, mention, unknown]}),
        json!({"op":"quote","text":"ignored","offset":5_000_000_000_i64,"rich":[rich]}),
        json!({"op":"quote","text":"neg","offset":-5_000_000_000_i64}),
        json!({"op":"headerQuote"}),
        json!({"op":"headerQuote","text":"t"}),
        json!({"op":"headerQuote","text":"t","offset":2,"apiEntities":[bold]}),
        json!({"op":"headerQuote","text":"t","rich":[]}),
        json!({"op":"headerQuote","text":"t","offset":4,"rich":[rich]}),
        json!({"op":"headerQuote","media":true}),
        json!({"op":"headerQuote","offset":4,"apiEntities":[bold]}),
    ]
}

fn reaction_emoji(text: &str) -> B {
    t(0x1b2286b8, &[s(text)])
}
fn count(reaction: B, total: u32, order: Option<u32>) -> B {
    match order {
        Some(order) => tf(0xa3d1cb80, 1, &[i(order), reaction, i(total)]),
        None => tf(0xa3d1cb80, 0, &[reaction, i(total)]),
    }
}
fn recent(flags: u32, id: i64, date: u32, reaction: B) -> B {
    tf(0x8c79b63c, flags, &[peer_user(id), i(date), reaction])
}
fn reactions(flags: u32, results: &[B], tail: &[B]) -> B {
    tf(0x0a339f0b, flags, &[v(results), tail.concat()])
}

fn reaction_cases() -> Vec<Value> {
    let fire = reaction_emoji("fire");
    let like = reaction_emoji("like");
    let custom = t(0x8935fc73, &[l(55)]);
    let paid = t(0x523da4eb, &[]);
    let none = t(0x79f5d419, &[]);
    let full = reactions(
        4 | 8 | 2 | 16,
        &[
            count(fire.clone(), 3, Some(1)),
            count(custom.clone(), 2, Some(0)),
            count(paid.clone(), 10, None),
            count(none.clone(), 1, None),
        ],
        &[
            v(&[
                recent(1, 1, 11, fire.clone()),
                recent(2, 2, 12, custom.clone()),
                recent(4, 3, 13, paid.clone()),
                recent(7, 4, 14, none.clone()),
            ]),
            v(&[
                tf(0x4ba3a95a, 1 | 2 | 8, &[peer_user(9), i(100)]),
                tf(0x4ba3a95a, 4, &[i(50)]),
            ]),
        ],
    );
    let bare = reactions(0, &[count(like.clone(), 1, None)], &[]);
    let minimal = reactions(
        1,
        &[
            count(like.clone(), 4, None),
            count(fire.clone(), 5, None),
            count(custom.clone(), 1, None),
            count(none.clone(), 1, None),
        ],
        &[],
    );
    vec![
        json!({"op":"reactions","bytes":full}),
        json!({"op":"reactions","bytes":bare}),
        json!({"op":"reactions","bytes":full,"update":minimal}),
        json!({"op":"reactions","bytes":bare,"update":minimal}),
        json!({"op":"reactions","bytes":bare,"update":full}),
        json!({"op":"reactions","bytes":full,"update":bare}),
    ]
}

fn extended_cases() -> Vec<Value> {
    let stripped = t(0xe0b0bc2e, &[s("i"), y(&[6, 7])]);
    let sized = t(0x75c78e60, &[s("m"), i(1), i(2), i(3)]);
    [
        tf(0xad628cc8, 0, &[]),
        tf(0xad628cc8, 7, &[i(640), i(480), stripped, i(12)]),
        tf(0xad628cc8, 2, &[sized]),
        t(0xee479c64, &[t(0x3ded6320, &[])]),
        t(
            0xee479c64,
            &[t(0x56e0d474, &[tf(0xb2a2f663, 0, &[d(2.5), d(1.5), l(9)])])],
        ),
    ]
    .into_iter()
    .map(|x| json!({"op":"extended","bytes":x}))
    .collect()
}

fn observe(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    assert_eq!(inputs.len(), expected.len());
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), inputs.len());
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index} {}", inputs[index]);
    }
}

#[test]
fn every_changed_api_entity_constructor_keeps_its_type_and_clamps_its_range() {
    let constructors = [
        (0xfa04579d, None, vec![], json!({"_rawValue":1})),
        (0x6f635b0d, None, vec![], json!({"_rawValue":2})),
        (0x6cef8ac7, None, vec![], json!({"_rawValue":3})),
        (0x6ed02538, None, vec![], json!({"_rawValue":4})),
        (0x64e475c2, None, vec![], json!({"_rawValue":5})),
        (0xbd610bc9, None, vec![], json!({"_rawValue":6})),
        (0x826f8b60, None, vec![], json!({"_rawValue":7})),
        (0x28a20571, None, vec![], json!({"_rawValue":8})),
        (
            0x73924be0,
            None,
            s("rust"),
            json!({"_rawValue":9,"language":"rust"}),
        ),
        (
            0x76a6d327,
            None,
            s("https://t.me"),
            json!({"_rawValue":10,"url":"https://t.me"}),
        ),
        (0xdc7b1140, None, l(71), json!({"_rawValue":11,"peerId":71})),
        (0x9b69e34b, None, vec![], json!({"_rawValue":12})),
        (0x4c4e743f, None, vec![], json!({"_rawValue":2})),
        (0x9c4e7e8b, None, vec![], json!({"_rawValue":15})),
        (0xbf0693d4, None, vec![], json!({"_rawValue":13})),
        (
            0xf1ccaaac,
            Some(1),
            vec![],
            json!({"_rawValue":14,"cl":true}),
        ),
        (0x761e6af4, None, vec![], json!({"_rawValue":16})),
        (0x32ca960f, None, vec![], json!({"_rawValue":17})),
        (
            0xc8cf05f8,
            None,
            l(9_000_000_000),
            json!({"_rawValue":18,"f":9_000_000_000_i64}),
        ),
        (
            0x904ac7c7,
            Some(1),
            i(123),
            json!({"_rawValue":19,"format":1,"date":123}),
        ),
    ];
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for (offset, length, start, end) in [
        (2, 4, 2, 6),
        (i32::MAX - 1, 2, i32::MAX - 1, i32::MAX),
        (i32::MIN, 4, 0, 4),
        (3, i32::MIN, 3, 3),
    ] {
        let (wire, decoded): (Vec<_>, Vec<_>) = constructors
            .iter()
            .map(|(id, flags, tail, kind)| {
                let fields = [i(offset as u32), i(length as u32), tail.clone()];
                let bytes = match flags {
                    Some(flags) => tf(*id, *flags, &fields),
                    None => t(*id, &fields),
                };
                let mut decoded = kind.clone();
                decoded["start"] = json!(start);
                decoded["end"] = json!(end);
                (bytes, decoded)
            })
            .unzip();
        inputs.push(json!({"op":"textEntities","entities":wire}));
        expected.push(json!(decoded));
    }
    observe(inputs, expected);
}

#[test]
fn channel_participants_parse_and_round_trip_their_stored_form() {
    observe(
        participant_cases(),
        vec![json!(["member(id=u5,invitedAt=100)","u5","-","017200000000000169010500000000000000017400640000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=u5,invitedAt=100,rank='new')"]),json!(["member(id=u5,invitedAt=100,rank='vip',subscriptionUntilDate=900)","u5","vip","017200000000000169010500000000000000017400640000000261690b0262690b0472616e6b040300000076697015737562736372697074696f6e556e74696c446174650084030000",true,"member(id=u5,invitedAt=100,rank='new',subscriptionUntilDate=900)"]),json!(["creator(id=u6,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=513),promotedBy=u6,canBeEditedByAccountPeer=true))","u6","-","01720001000000016901060000000000000002616905fe2f752d24000000017205faf3988a07000000016600010200000170010600000000000000016500010000000472616e6b0b",true,"creator(id=u6,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=513),promotedBy=u6,canBeEditedByAccountPeer=true),rank='new')"]),json!(["creator(id=u6,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=0),promotedBy=u6,canBeEditedByAccountPeer=true),rank='boss')","u6","boss","01720001000000016901060000000000000002616905fe2f752d24000000017205faf3988a07000000016600000000000170010600000000000000016500010000000472616e6b0404000000626f7373",true,"creator(id=u6,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=0),promotedBy=u6,canBeEditedByAccountPeer=true),rank='new')"]),json!(["member(id=u7,invitedAt=200,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=24),promotedBy=u8,canBeEditedByAccountPeer=true))","u7","-","017200000000000169010700000000000000017400c800000002616905fe2f752d24000000017205faf3988a07000000016600180000000170010800000000000000016500010000000262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=u7,invitedAt=200,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=24),promotedBy=u8,canBeEditedByAccountPeer=true),rank='new')"]),json!(["member(id=u7,invitedAt=200,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=0),promotedBy=u8),rank='mod')","u7","mod","017200000000000169010700000000000000017400c800000002616905fe2f752d24000000017205faf3988a07000000016600000000000170010800000000000000016500000000000262690b0472616e6b04030000006d6f6415737562736372697074696f6e556e74696c446174650b",true,"member(id=u7,invitedAt=200,adminInfo=ChannelParticipantAdminInfo(rights=TelegramChatAdminRights(rights=0),promotedBy=u8),rank='new')"]),json!(["member(id=u9,invitedAt=300,banInfo=ChannelParticipantBannedInfo(rights=TelegramChatBannedRights(flags=1,untilDate=2147483647),restrictedBy=u10,timestamp=300,isMember=true))","u9","-","0172000000000001690109000000000000000174002c0100000261690b02626905592ed4bc320000000172052f0af6240e00000001660001000000016400ffffff7f0170010a000000000000000174002c010000016d00010000000472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=u9,invitedAt=300,banInfo=ChannelParticipantBannedInfo(rights=TelegramChatBannedRights(flags=1,untilDate=2147483647),restrictedBy=u10,timestamp=300,isMember=true),rank='new')"]),json!(["member(id=c11,invitedAt=300,banInfo=ChannelParticipantBannedInfo(rights=TelegramChatBannedRights(flags=0,untilDate=50),restrictedBy=u10,timestamp=300),rank='out')","c11","out","017200000000000169010b000000020000000174002c0100000261690b02626905592ed4bc320000000172052f0af6240e00000001660000000000016400320000000170010a000000000000000174002c010000016d00000000000472616e6b04030000006f757415737562736372697074696f6e556e74696c446174650b",true,"member(id=c11,invitedAt=300,banInfo=ChannelParticipantBannedInfo(rights=TelegramChatBannedRights(flags=0,untilDate=50),restrictedBy=u10,timestamp=300),rank='new')"]),json!(["member(id=u12,invitedAt=400)","u12","-","017200000000000169010c00000000000000017400900100000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=u12,invitedAt=400,rank='new')"]),json!(["member(id=u12,invitedAt=400,rank='me',subscriptionUntilDate=500)","u12","me","017200000000000169010c00000000000000017400900100000261690b0262690b0472616e6b04020000006d6515737562736372697074696f6e556e74696c4461746500f4010000",true,"member(id=u12,invitedAt=400,rank='new',subscriptionUntilDate=500)"]),json!(["member(id=u14,invitedAt=0)","u14","-","017200000000000169010e00000000000000017400000000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=u14,invitedAt=0,rank='new')"]),json!(["member(id=c15,invitedAt=0)","c15","-","017200000000000169010f00000002000000017400000000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b",true,"member(id=c15,invitedAt=0,rank='new')"])],
    );
}

#[test]
fn channel_participant_equality_checks_every_field() {
    observe(
        participant_equality_cases(),
        vec![
            json!([
                "10000000000000",
                "01000000000000",
                "00100000000000",
                "00010000000000",
                "00001000000000",
                "00000100000000",
                "00000010000000",
                "00000001000000",
                "00000000100000",
                "00000000010000",
                "00000000001000",
                "00000000000100",
                "00000000000010",
                "00000000000001"
            ]),
            json!(["10000", "01000", "00100", "00010", "00001"]),
            json!(["u5 u5 u6 u6 u7 u7 u9 c11 u12 u12 u14 c15", true, false]),
        ],
    );
}

#[test]
fn stored_participants_with_unknown_kinds_decode_as_plain_members() {
    observe(
        participant_decode_cases(),
        vec![json!(["member(id=u21,invitedAt=77)","0172000000000001690115000000000000000174004d0000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b"]),json!(["member(id=u22,invitedAt=78)","0172000000000001690116000000000000000174004e0000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b"]),json!(["creator(id=u23)","0172000100000001690117000000000000000261690b0472616e6b0b"]),json!(["member(id=u0,invitedAt=0)","017200000000000169010000000000000000017400000000000261690b0262690b0472616e6b0b15737562736372697074696f6e556e74696c446174650b"])],
    );
}

#[test]
fn bot_info_parses_commands_menu_and_settings() {
    observe(
        bot_cases(),
        vec![json!("BotInfo(description='',menuButton=commands)"),json!("BotInfo(description='about',photo=TelegramMediaImage(imageId=m0:600,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=600,accessHash=601,sizeSpec='x',size=30,fileReference=x01),typeHint=generic)],reference=cloud(imageId=600,accessHash=601,fileReference=x01),flags=0),video=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='v.mp4'),mimeType='video/mp4',size=4096,attributes=[FileName(fileName='v.mp4')]),commands=[BotCommand(text='start',description='Start'),BotCommand(text='secret',description='Only you',isEphemeral=true)],menuButton=webView(text='Open',url='https://m'),privacyPolicyUrl='https://privacy',appSettings=BotAppSettings(placeholderData=x0908,backgroundColor=1,backgroundDarkColor=2,headerColor=3,headerDarkColor=4),verifierSettings=BotVerifierSettings(iconFileId=700,companyName='Acme',customDescription='checked',customDescriptionEntities=[MessageTextEntity(range=0..7,type=Bold)],canModifyDescription=true))"),json!("BotInfo(description='',menuButton=commands)"),json!("BotInfo(description='',menuButton=commands)"),json!("BotInfo(description='',menuButton=commands,appSettings=BotAppSettings())"),json!("BotInfo(description='',menuButton=commands,verifierSettings=BotVerifierSettings(iconFileId=701,companyName='Org'))")],
    );
}

#[test]
fn webpages_parse_every_state_and_attribute() {
    observe(
        webpage_cases(),
        vec![json!("-"),json!("-"),json!("TelegramMediaWebpage(webpageId=m6:2,content=Pending(33,'https://p'))"),json!("TelegramMediaWebpage(webpageId=m6:3,content=Pending(34))"),json!("TelegramMediaWebpage(webpageId=m6:800,content=Loaded(TelegramMediaWebpageLoadedContent(url='https://w',displayUrl='w',hash=42,isMediaLargeByDefault=false)))"),json!("TelegramMediaWebpage(webpageId=m6:800,content=Loaded(TelegramMediaWebpageLoadedContent(url='https://w',displayUrl='w',hash=42,type='article',websiteName='Site',title='Title',text='Text',embedUrl='https://embed',embedType='video/mp4',embedSize=PixelDimensions(width=640,height=360),duration=61,author='Author',isMediaLargeByDefault=true,imageIsVideoCover=true,image=TelegramMediaImage(imageId=m0:600,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=600,accessHash=601,sizeSpec='x',size=30,fileReference=x01),typeHint=generic)],reference=cloud(imageId=600,accessHash=601,fileReference=x01),flags=0),file=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')]),story=TelegramMediaStory(peerIds=[c801],storyId=StoryId(peerId=c801,id=9)),attributes=[theme(TelegraMediaWebpageThemeAttribute(files=[TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')])],settings=TelegramThemeSettings(baseTheme=classic,accentColor=1122867))),theme(TelegraMediaWebpageThemeAttribute()),stickerPack(TelegramMediaWebpageStickerPackAttribute(flags=3,files=[TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')])])),stickerPack(TelegramMediaWebpageStickerPackAttribute(flags=0)),starGift(TelegramMediaWebpageStarGiftAttribute(gift=generic(Gift(id=900,file=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')]),price=25,convertStars=20,flags=0)))),giftCollection(TelegramMediaWebpageGiftCollectionAttribute(files=[TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')])])),giftAuction(TelegramMediaWebpageGiftAuctionAttribute(gift=generic(Gift(id=900,file=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='s.webp'),mimeType='image/webp',size=4096,attributes=[FileName(fileName='s.webp')]),price=25,convertStars=20,flags=0)),endDate=1234)),aiTextStyle(TelegramMediaWebpageAITextStyleAttribute(emojiFileId=802))],instantPage=Accessor(_wrappedInstantPage=InstantPage(isComplete=true,url='https://w')))))")],
    );
}

#[test]
fn webpage_preview_attribute_encodes_each_field() {
    observe(
        preview_cases(),
        vec![json!([
            [
                "026c700200026c6d0b026d6102000273660200",
                "026c700201026c6d0b026d6102000273660200",
                "026c700200026c6d0200026d6102000273660200",
                "026c700200026c6d0201026d6102000273660200",
                "026c700200026c6d0b026d6102010273660200",
                "026c700200026c6d0b026d6102000273660201"
            ],
            ["100000", "010000", "001000", "000100", "000010", "000001"]
        ])],
    );
}

#[test]
fn documents_parse_every_attribute_thumbnail_and_sticker_set() {
    observe(
        file_cases(),
        vec![json!("-"),json!("TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),mimeType='text/plain',size=4096)"),json!("TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='n.bin'),mimeType='application/x',size=4096,attributes=[FileName(fileName='n.bin'),HasLinkedStickers,ImageSize(size=PixelDimensions(width=64,height=32)),Animated,Video(duration=1.5,size=PixelDimensions(width=100,height=50),flags=0),Video(duration=2.5,size=PixelDimensions(width=320,height=240),flags=11,preloadSize=4096,coverTime=0.75,videoCodec='h264'),Audio(duration=3),Audio(isVoice=true,duration=4,title='Song',performer='Band',waveform=x010203),CustomEmoji(isPremium=true,alt='p',packReference=name('pack')),CustomEmoji(isSingleColor=true,alt='f')])"),json!("TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),previewRepresentations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=100,height=50),resource=CloudDocumentSizeMediaResource(datacenterId=3,documentId=500,accessHash=501,sizeSpec='m',fileReference=x07),typeHint=generic),TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=90,height=45),resource=CloudDocumentSizeMediaResource(datacenterId=3,documentId=500,accessHash=501,sizeSpec='c',fileReference=x07),typeHint=generic),TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=800,height=400),resource=CloudDocumentSizeMediaResource(datacenterId=3,documentId=500,accessHash=501,sizeSpec='p',fileReference=x07),progressiveSizes=[10,20],typeHint=generic)],videoThumbnails=[VideoThumbnail(dimensions=PixelDimensions(width=200,height=100),resource=CloudDocumentSizeMediaResource(datacenterId=3,documentId=500,accessHash=501,sizeSpec='v',fileReference=x07))],immediateThumbnailData=x0405,mimeType='video/mp4',size=4096)"),json!("TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),immediateThumbnailData=x06,mimeType='image/webp',size=4096,attributes=[Sticker(displayText='a',packReference=id(id=1,accessHash=2)),Animated,hintIsValidated])"),json!("TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),mimeType='text/plain',size=4096,alternativeRepresentations=[TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07,fileName='alt'),mimeType='video/webm',size=4096,attributes=[FileName(fileName='alt')])])"),json!(["-","-","-"]),json!(["64x32","3.0","-"]),json!(["100x50","1.5","-"]),json!(["-","4.0","n.bin"]),json!("Sticker(displayText='a')"),json!("Sticker(displayText='a',packReference=id(id=1,accessHash=2))"),json!("Sticker(displayText='a',packReference=name('pack'))"),json!("Sticker(displayText='a',packReference=animatedEmoji)"),json!("Sticker(displayText='a',packReference=dice('dice'))"),json!("Sticker(displayText='a',packReference=animatedEmojiAnimations)"),json!("Sticker(displayText='a',packReference=premiumGifts)"),json!("Sticker(displayText='a',packReference=emojiGenericAnimations)"),json!("Sticker(displayText='a',packReference=iconStatusEmoji)"),json!("Sticker(displayText='a',packReference=iconChannelStatusEmoji)"),json!("Sticker(displayText='a',packReference=iconTopicEmoji)"),json!("Sticker(displayText='a',packReference=tonGifts)"),json!("Sticker(displayText='m',packReference=id(id=1,accessHash=2),maskData=StickerMaskCoords(n=2,x=0.5,y=-0.25,zoom=1.5))")],
    );
}

#[test]
fn wallpapers_parse_and_rebuild_their_wire_settings() {
    observe(
        wallpaper_cases(),
        vec![json!(["file(File(id=30,accessHash=31,slug='slug',file=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),mimeType='image/png',size=4096),settings=WallpaperSettings()))","801c097204736c7567000000","d0fc2e3700000000"]),json!(["file(File(id=30,accessHash=31,isCreator=true,isDefault=true,isPattern=true,isDark=true,slug='slug',file=TelegramMediaFile(fileId=m5:500,resource=CloudDocumentMediaResource(datacenterId=3,fileId=500,accessHash=501,size=4096,fileReference=x07),mimeType='image/png',size=4096),settings=WallpaperSettings(blur=true,motion=true,colors=[4278190081,2,3,4],intensity=50,rotation=45,emoticon='sun')))","801c097204736c7567000000","d0fc2e37ff000000010000ff020000000300000004000000320000002d0000000373756e"]),json!(["color(16777215)","2e467a960000000000000000","d0fc2e3701000000ffffff00"]),json!(["color(16777215)","2e467a960000000000000000","d0fc2e3701000000ffffff00"]),json!(["emoticon('moon')","2e467a960000000000000000","d0fc2e3780000000046d6f6f6e000000"]),json!(["color(16777215)","2e467a960000000000000000","d0fc2e3701000000ffffff00"]),json!(["color(4279246896)","2e467a960000000000000000","d0fc2e3701000000302010ff"]),json!(["gradient(Gradient(id=7,colors=[1,2],settings=WallpaperSettings(rotation=90)))","2e467a960700000000000000","d0fc2e371100000001000000020000005a000000"]),json!(["emoticon('sun')","2e467a960000000000000000","d0fc2e37800000000373756e"]),json!(["color(16777215)","2e467a960000000000000000","d0fc2e3701000000ffffff00"]),json!([null,null]),json!([null,null]),json!(["2e467a960000000000000000","d0fc2e3711000000010000000200000000000000"])],
    );
}

#[test]
fn geo_points_and_addresses_become_maps() {
    observe(
        geo_cases(),
        vec![json!("TelegramMediaMap(latitude=1.5,longitude=2.5,accuracyRadius=30.0)"),json!("TelegramMediaMap(latitude=1.5,longitude=2.5,heading=90,accuracyRadius=30.0,venue=MapVenue(title='Cafe',address='Road 1'),liveBroadcastingTimeout=600,liveProximityNotificationRadius=100)"),json!("TelegramMediaMap(latitude=1.5,longitude=2.5)"),json!("TelegramMediaMap(latitude=1.5,longitude=2.5,heading=90,venue=MapVenue(title='Cafe',address='Road 1'),liveBroadcastingTimeout=600,liveProximityNotificationRadius=100)"),json!("TelegramMediaMap(latitude=0.0,longitude=0.0)"),json!("TelegramMediaMap(latitude=0.0,longitude=0.0,venue=MapVenue(title='Cafe',address='Road 1'),liveBroadcastingTimeout=600,liveProximityNotificationRadius=100)"),json!("MapGeoAddress(country='AE')"),json!("MapGeoAddress(country='AE',state='Dubai',city='City',street='Street')")],
    );
}

#[test]
fn reply_quotes_set_wire_flags_and_prefer_rich_text() {
    observe(
        quote_cases(),
        vec![json!([0,"-",null,null,null]),json!([4,"hi",null,null,null]),json!([28,"hi",["c90b61bd0000000002000000","c9688e200000000002000000c65811f2e8030000000000000500000000000000"],3,null]),json!([272,"-",null,2147483647,["c4ab2467e094467401720000"]]),json!([20,"neg",null,-2147483648,null]),json!("-"),json!("EngineMessageReplyQuote(text='t')"),json!("EngineMessageReplyQuote(text='t',offset=2,entities=[MessageTextEntity(range=0..2,type=Bold)])"),json!("EngineMessageReplyQuote(text='t')"),json!("EngineMessageReplyQuote(text='r',offset=4,entities=[MessageTextEntity(range=0..1,type=Bold)],richText=[bold(plain('r'))])"),json!("EngineMessageReplyQuote(text='',media=TelegramMediaDice(emoji='d'))"),json!("-")],
    );
}

#[test]
fn min_reaction_updates_keep_only_the_first_selected_reaction() {
    observe(
        reaction_cases(),
        vec![json!("ReactionsMessageAttribute(canViewList=true,isTags=true,reactions=[MessageReaction(value=builtin('fire'),count=3,chosenOrder=1),MessageReaction(value=custom(55),count=2,chosenOrder=0),MessageReaction(value=stars,count=10)],recentPeers=[RecentPeer(value=builtin('fire'),isLarge=true,peerId=u1,timestamp=11),RecentPeer(value=custom(55),isUnseen=true,peerId=u2,timestamp=12),RecentPeer(value=stars,isMy=true,peerId=u3,timestamp=13)],topPeers=[TopPeer(peerId=u9,count=100,isTop=true,isMy=true),TopPeer(count=50,isAnonymous=true)])"),json!("ReactionsMessageAttribute(reactions=[MessageReaction(value=builtin('like'),count=1)])"),json!("ReactionsMessageAttribute(reactions=[MessageReaction(value=builtin('like'),count=4),MessageReaction(value=builtin('fire'),count=5,chosenOrder=1),MessageReaction(value=custom(55),count=1)])"),json!("ReactionsMessageAttribute(reactions=[MessageReaction(value=builtin('like'),count=4),MessageReaction(value=builtin('fire'),count=5),MessageReaction(value=custom(55),count=1)])"),json!("ReactionsMessageAttribute(canViewList=true,isTags=true,reactions=[MessageReaction(value=builtin('fire'),count=3,chosenOrder=1),MessageReaction(value=custom(55),count=2,chosenOrder=0),MessageReaction(value=stars,count=10)],recentPeers=[RecentPeer(value=builtin('fire'),isLarge=true,peerId=u1,timestamp=11),RecentPeer(value=custom(55),isUnseen=true,peerId=u2,timestamp=12),RecentPeer(value=stars,isMy=true,peerId=u3,timestamp=13)],topPeers=[TopPeer(peerId=u9,count=100,isTop=true,isMy=true),TopPeer(count=50,isAnonymous=true)])"),json!("ReactionsMessageAttribute(reactions=[MessageReaction(value=builtin('like'),count=1)])")],
    );
}

#[test]
fn extended_media_previews_and_full_media() {
    observe(
        extended_cases(),
        vec![json!("preview()"),json!("preview(dimensions=PixelDimensions(width=640,height=480),immediateThumbnailData=x0607,videoDuration=12)"),json!("preview()"),json!("-"),json!("full(media=TelegramMediaMap(latitude=1.5,longitude=2.5))")],
    );
}
