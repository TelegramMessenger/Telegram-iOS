use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_apimisc";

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
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn v(items: &[B]) -> B {
    [i(0x1cb5c415), i(items.len() as u32), items.concat()].concat()
}
fn t(id: u32, parts: &[B]) -> B {
    [i(id), parts.concat()].concat()
}
fn tf(id: u32, flags: u32, parts: &[B]) -> B {
    [i(id), i(flags), parts.concat()].concat()
}
fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn op(name: &str, bytes: B) -> Value {
    json!({"op":name,"bytes":bytes})
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.into_iter().zip(&expected).enumerate() {
        assert_eq!(&actual, expected, "case {index}");
    }
}

fn channel(flags: u32, admin: Option<u32>, banned: &[u32], defaults: &[u32]) -> Value {
    let mask = |bits: &[u32]| bits.iter().fold(0u32, |all, bit| all | (1 << bit));
    let mut flags = flags;
    let mut rights = vec![];
    if let Some(bits) = admin {
        flags |= 1 << 14;
        rights.push(tf(0x5fb224d5, bits, &[]));
    }
    if !banned.is_empty() {
        flags |= 1 << 15;
        rights.push(tf(0x9f120418, mask(banned), &[i(0)]));
    }
    if !defaults.is_empty() {
        flags |= 1 << 18;
        rights.push(tf(0x9f120418, mask(defaults), &[i(0)]));
    }
    op(
        "permissions",
        tf(
            0x7ad15240,
            flags,
            &[i(0), l(30), s("chan"), i(0x37c1011c), i(1), rights.concat()],
        ),
    )
}

#[test]
fn channel_permissions_follow_creator_admin_banned_and_default_rights() {
    let mega = 1 << 8;
    let broadcast = 1 << 5;
    let creator = 1;
    let every_ban = [25, 21, 23, 19, 20, 3, 8, 24, 6, 22, 17, 18, 15, 10, 26];
    let every_right = 0b1_1111_1111_1110_1011_1111u32;
    let same = |text: &str| json!([text, text]);
    check(
        vec![
            channel(mega, None, &[], &[]),
            channel(mega, None, &[], &every_ban),
            channel(mega, None, &every_ban, &[]),
            channel(mega, Some(every_right), &every_ban, &[]),
            channel(mega, Some(1 << 12), &[], &every_ban),
            channel(broadcast, None, &[], &[]),
            channel(broadcast, Some((1 << 1) | (1 << 2)), &[], &[]),
            channel(mega | creator, None, &[], &every_ban),
            channel(mega | creator, Some(1 << 10), &[], &[]),
        ],
        vec![
            same("1111101100001000000100"),
            json!(["0000000000000000000000", "1111000000000000000000"]),
            same("0000000000000000000000"),
            same("1111111111111111111111"),
            same("1111000000000000000000"),
            same("0000001000000000000100"),
            same("1111101010000000000100"),
            same("1111111111111011111111"),
            same("1111111111111111111111"),
        ],
    );
}

fn settings(flags: u32, parts: &[B]) -> Value {
    op("notify", tf(0x99622c0c, flags, parts))
}
fn pinned(flags: u32, flags2: u32, parts: &[B]) -> Value {
    op(
        "pinned",
        tf(
            0x7ad15240,
            flags,
            &[
                i(flags2),
                l(30),
                s("chan"),
                i(0x37c1011c),
                i(1),
                parts.concat(),
            ],
        ),
    )
}

#[test]
fn notification_settings_presence_invites_pins_and_storage_parse_exactly() {
    let yes = i(0x997275b5);
    let no = i(0xbc799737);
    let silent = i(0x6f0c34df);
    let user = |flags: u32, parts: &[B]| tf(0xb1b8cc83, flags, &[i(0), l(10), parts.concat()]);
    let invite = tf(
        0xa22cbd96,
        1 | (1 << 5) | (1 << 9),
        &[
            s("https://t.me/+x"),
            l(10),
            i(100),
            t(0x05416d58, &[i(30), l(5)]),
        ],
    );
    let location = |point: B| op("location", t(0x209b82db, &[point, s("a")]));
    let point = tf(0xb2a2f663, 0, &[d(1.5), d(2.5), l(0)]);
    check(
        vec![
            settings(
                1 | 4 | 8 | 32 | 64 | 128 | 256 | 1024,
                &[
                    yes.clone(),
                    i(0),
                    silent.clone(),
                    silent.clone(),
                    yes.clone(),
                    yes,
                    silent.clone(),
                    silent,
                ],
            ),
            settings(1 | 4 | 64 | 128, &[no.clone(), i(100), no.clone(), no]),
            settings(0, &[]),
            op("presence", i(0x09d05049)),
            op("presence", tf(0x7b197dc8, 1, &[])),
            op("presence", t(0xd3bc4b7a, &[l(10)])),
            op("presence", user(0, &[])),
            op("invite", invite),
            op("invite", i(0xed107ab7)),
            pinned(1 << 8, 1 << 22, &[i(7)]),
            pinned(1 << 8, 1 << 22, &[i(9)]),
            pinned(1 << 8, 0, &[]),
            pinned((1 << 8) | (1 << 12), 1 << 22, &[i(7)]),
            op(
                "pinned",
                tf(
                    0x41cbf256,
                    0,
                    &[l(20), s("grp"), i(0x37c1011c), i(2), i(1), i(1)],
                ),
            ),
            location(point),
            location(i(0x1117dd5f)),
            op("location", i(0xbfb5ad8b)),
            json!({"op":"remoteStorage"}),
            json!({"op":"invert"}),
        ],
        vec![
            json!(["unmuted", "none", "show", "muted", "hide", "none"]),
            json!([
                "muted(until: 100)",
                "default",
                "hide",
                "unmuted",
                "show",
                "default"
            ]),
            json!(["default", "default", "default", "default", "default", "default"]),
            json!("none 0"),
            json!("recently(isHidden: true) 0"),
            json!("-"),
            json!("none 0"),
            json!([
                "https://t.me/+x",
                "100",
                "true",
                "true",
                "StarsSubscriptionPricing(period=30,amount=StarsAmount(value=5,nanos=0))"
            ]),
            json!(["-", "-", "false", "false", "-"]),
            json!(["set(7)", "c30_0_7", "c30_0_7", "-", "-"]),
            json!(["set(9)", "c30_0_9", "c30_0_9", "c30_0_9", "-"]),
            json!(["clear", "-", "-", "cleared", "-"]),
            json!("-"),
            json!("-"),
            json!("PeerGeoLocation(latitude=2.5,longitude=1.5,address='a')"),
            json!("-"),
            json!("-"),
            json!([4, 2, 5, 5, 1]),
            json!([true, 0]),
        ],
    );
}

fn entity(id: u32, offset: u32) -> String {
    hex(&t(id, &[i(offset), i(2)]))
}
fn photo(video: B) -> Value {
    let sizes = v(&[
        t(0xd8214d41, &[s("j"), y(&[1])]),
        t(0x0e17e23c, &[s("x")]),
        t(0xe0b0bc2e, &[s("i"), y(&[1, 2, 3])]),
    ]);
    op(
        "photo",
        tf(
            0xfb197a65,
            1 << 1,
            &[l(21), l(1), y(&[3]), i(9), sizes, v(&[video]), i(2)],
        ),
    )
}

#[test]
fn outgoing_entities_resources_media_parts_and_drafts_are_exact() {
    let names = [
        json!(["unknown"]),
        json!(["mention"]),
        json!(["hashtag"]),
        json!(["botCommand"]),
        json!(["url"]),
        json!(["email"]),
        json!(["bold"]),
        json!(["italic"]),
        json!(["code"]),
        json!(["pre"]),
        json!(["pre", "swift"]),
        json!(["textUrl", "u"]),
        json!(["textMention", 10]),
        json!(["textMention", 11]),
        json!(["phone"]),
        json!(["strike"]),
        json!(["quote", 1]),
        json!(["quote", 0]),
        json!(["underline"]),
        json!(["bankCard"]),
        json!(["ton"]),
        json!(["spoiler"]),
        json!(["emoji", 77]),
        json!(["date", 1]),
        json!(["date", 50]),
        json!(["date", 12]),
        json!(["date", 0]),
        json!(["date"]),
        json!(["custom"]),
    ];
    let user = tf(0xb1b8cc83, 1, &[i(0), l(10), l(555)]);
    let mut entities = vec![
        entity(0xfa04579d, 1),
        entity(0x6f635b0d, 2),
        entity(0x6cef8ac7, 3),
        entity(0x6ed02538, 4),
        entity(0x64e475c2, 5),
        entity(0xbd610bc9, 6),
        entity(0x826f8b60, 7),
        entity(0x28a20571, 8),
        hex(&t(0x73924be0, &[i(9), i(2), s("")])),
        hex(&t(0x73924be0, &[i(10), i(2), s("swift")])),
        hex(&t(0x76a6d327, &[i(11), i(2), s("u")])),
        hex(&t(
            0x208e68c9,
            &[i(12), i(2), t(0xf21158c6, &[l(10), l(555)])],
        )),
        entity(0xbf0693d4, 15),
        hex(&tf(0xf1ccaaac, 1, &[i(16), i(2)])),
        hex(&tf(0xf1ccaaac, 0, &[i(17), i(2)])),
        entity(0x9c4e7e8b, 18),
        entity(0x761e6af4, 19),
        entity(0xfdabbfcd, 20),
        entity(0x32ca960f, 21),
        hex(&t(0xc8cf05f8, &[i(22), i(2), l(77)])),
    ];
    for (offset, flags) in [(23, 1), (24, 50), (25, 12), (26, 0), (27, 0)] {
        entities.push(hex(&tf(0x904ac7c7, flags, &[i(offset), i(2), i(5)])));
    }
    let location = |id: u32, parts: &[B]| hex(&t(id, parts));
    let file = |reference: &[u8]| location(0xdfdaabe1, &[l(3), i(4), l(5), y(reference)]);
    let document = |reference: &[u8]| location(0xbad07584, &[l(6), l(7), y(reference), s("m")]);
    let marked = |set: B| t(0x0da082fe, &[set, l(5), v(&[i(1)])]);
    let answer = tf(
        0x199fed96,
        0,
        &[t(0x751f3146, &[s("t"), v(&[t(0xbd610bc9, &[i(0), i(1)])])])],
    );
    let word = |key: &str, kind: u8, value: B| {
        [vec![key.len() as u8], key.into(), vec![kind], value].concat()
    };
    let head = [
        word("id", 1, l(7)),
        word("cs", 2, vec![1]),
        word("ks", 2, vec![0]),
        word("st", 2, vec![1]),
    ]
    .concat();
    let group = |id: Option<&str>, still: u8, start: i64, end: i64| {
        let mut body = vec![];
        if let Some(id) = id {
            body.extend(word(
                "id",
                4,
                [i(id.len() as u32), id.as_bytes().to_vec()].concat(),
            ));
        }
        body.extend(word("na", 2, vec![still]));
        body.extend(word("s", 1, l(start)));
        body.extend(word("e", 1, l(end)));
        [i(0x77e427b5), i(body.len() as u32), body].concat()
    };
    let grouped = |groups: &[B]| {
        [
            head.clone(),
            word("bg", 8, [i(groups.len() as u32), groups.concat()].concat()),
        ]
        .concat()
    };
    let two = grouped(&[group(Some("a"), 1, 1, 3), group(None, 0, 4, 4)]);
    let reversed = grouped(&[group(None, 0, 5, 2)]);
    check(
        vec![
            json!({"op":"entities","user":user,"list":names}),
            json!({"op":"resources"}),
            json!({"op":"representations"}),
            photo(marked(i(0xffb62b95))),
            photo(marked(t(0x861cc8a0, &[s("p")]))),
            op("pollAnswer", answer),
            json!({"op":"draft","groups":[["a",1,1,3],[null,0,4,4]]}),
            json!({"op":"draft","groups":[]}),
            json!({"op":"draft","groups":[],"stored":reversed}),
        ],
        vec![
            json!(entities),
            json!([
                [
                    "telegram-cloud-file-2-3-4-5",
                    "telegram-cloud-document-size-2-6-m",
                    "-"
                ],
                [file(&[]), file(&[1]), document(&[]), document(&[1])]
            ]),
            json!([[true, false, false], [true, false]]),
            json!([0, 0, 3, "-"]),
            json!([
                0,
                0,
                3,
                "EmojiMarkup(content=sticker(packReference=name('p'),fileId=5),backgroundColors=[1])"
            ]),
            json!(["t", "[MessageTextEntity(range=0..1,type=Bold)]", 0, true, true, true]),
            json!([
                hex(&two),
                "7 true false true",
                ["a true 1..3", "- false 4..4"],
                true
            ]),
            json!([hex(&head), "7 true false true", [], true]),
            json!([hex(&head), "7 true false true", ["- false 5..5"], false]),
        ],
    );
}
