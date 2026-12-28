use serde_json::{json, Value};

type Bytes = Vec<u8>;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn double(n: f64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn boolean(value: bool) -> u32 {
    if value {
        TRUE
    } else {
        FALSE
    }
}
fn action(constructor: u32, parts: &[Bytes]) -> Bytes {
    join(&[words(&[constructor]), parts.concat()])
}
fn flag(constructor: u32, value: bool) -> Bytes {
    words(&[constructor, boolean(value)])
}
fn strings(constructor: u32, prev: &str, new: &str) -> Bytes {
    action(constructor, &[text(prev), text(new)])
}
fn channel_peer(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}
fn user_peer(id: i64) -> Bytes {
    join(&[words(&[0x59511722]), long(id)])
}
fn message(id: u32, body: &str) -> Bytes {
    join(&[
        words(&[0xf901a47e, 0, 0, id]),
        channel_peer(6),
        words(&[50]),
        text(body),
    ])
}
fn member(id: i64) -> Bytes {
    join(&[words(&[0x1bd54456, 0]), long(id), words(&[40])])
}
fn empty_photo() -> Bytes {
    join(&[words(&[0x2331b22d]), long(1)])
}
fn photo() -> Bytes {
    join(&[
        words(&[0xfb197a65, 0]),
        long(2),
        long(3),
        text("r"),
        words(&[9]),
        vector(&[join(&[
            words(&[0x75c78e60]),
            text("x"),
            words(&[90, 90, 10]),
        ])]),
        words(&[2]),
    ])
}
fn pack(id: i64) -> Bytes {
    join(&[words(&[0x9de7a269]), long(id), long(id + 1)])
}
fn no_pack() -> Bytes {
    words(&[0xffb62b95])
}
fn banned(flags: u32, until: u32) -> Bytes {
    words(&[0x9f120418, flags, until])
}
fn call() -> Bytes {
    join(&[words(&[0xd8aa840f]), long(1), long(2)])
}
fn call_participant(volume: Option<u32>) -> Bytes {
    let mut data = join(&[
        words(&[0x2a3dc7ac, if volume.is_some() { 1 << 7 } else { 0 }]),
        user_peer(7),
        words(&[10, 11]),
    ]);
    if let Some(volume) = volume {
        data.extend(words(&[volume]));
    }
    data
}
fn invite(link: &str) -> Bytes {
    join(&[words(&[0xa22cbd96, 0]), text(link), long(7), words(&[60])])
}
fn topic(flags: u32, title: &str, emoji: Option<i64>) -> Bytes {
    let flags = flags | if emoji.is_some() { 1 } else { 0 };
    let mut data = join(&[
        words(&[0xfcdad815, flags, 4, 20]),
        user_peer(5),
        text(title),
        words(&[99]),
    ]);
    if let Some(emoji) = emoji {
        data.extend(long(emoji));
    }
    data.extend(words(&[1, 0, 0, 0, 0, 0, 0]));
    data.extend(user_peer(5));
    data.extend(words(&[0x99622c0c, 0]));
    data
}
fn deleted_topic() -> Bytes {
    words(&[0x023f109b, 4])
}
fn color(value: u32, emoji: i64) -> Bytes {
    join(&[words(&[0xb54b5acf, 3, value]), long(emoji)])
}
fn bare_color() -> Bytes {
    words(&[0xb54b5acf, 0])
}
fn collectible() -> Bytes {
    join(&[
        words(&[0xb9c0639a, 0]),
        long(1),
        long(2),
        long(3),
        words(&[4]),
        vector(&[]),
    ])
}
fn wallpaper(settings: Option<(u32, &[u32])>) -> Bytes {
    let mut data = join(&[
        words(&[0xe0804116]),
        long(8),
        words(&[if settings.is_some() { 4 } else { 0 }]),
    ]);
    if let Some((flags, colors)) = settings {
        data.extend(words(&[0x372efcd0, flags]));
        data.extend(words(colors));
    }
    data
}

#[test]
fn every_remaining_action_is_decoded_or_dropped() {
    let t = |title: &str, icon: Value| json!([title, icon, 99]);
    let no_title = || json!(["", null, 0]);
    let cases: Vec<(Bytes, Option<Value>)> = vec![
        (
            strings(0x55188a2e, "a", "b"),
            Some(json!(["about", "a", "b"])),
        ),
        (
            strings(0x6a4afc38, "c", "d"),
            Some(json!(["username", "c", "d"])),
        ),
        (
            action(0x434bd2af, &[empty_photo(), photo()]),
            Some(json!(["photo", [], [90], 0, 0])),
        ),
        (flag(0x1b7907ae, true), Some(json!(["invites", true]))),
        (
            action(0xe9e82c18, &[message(1, "pin")]),
            Some(json!(["pinned", [1, "pin", 1]])),
        ),
        (
            action(0xe9e82c18, &[words(&[0x90a6ca84, 0, 2])]),
            Some(json!(["pinned", null])),
        ),
        (action(0x42e047bb, &[words(&[0x90a6ca84, 0, 3])]), None),
        (words(&[0x183040d3]), Some(json!(["join"]))),
        (words(&[0xf89777f2]), Some(json!(["leave"]))),
        (
            action(0xe31c34d8, &[member(7)]),
            Some(json!(["invite", [0, 7]])),
        ),
        (action(0xe31c34d8, &[member(9)]), None),
        (action(0xe6d83d7e, &[member(9), member(7)]), None),
        (action(0xd5676710, &[member(7), member(9)]), None),
        (
            action(0xb1c3caa7, &[pack(30), no_pack()]),
            Some(json!(["stickers", [30, 31], null])),
        ),
        (flag(0x5f5c95f1, false), Some(json!(["preHistory", false]))),
        (
            action(0x2df5fc0a, &[banned(10, 100), banned(0, 0)]),
            Some(json!(["rights", [8, 100], [0, 0]])),
        ),
        (
            action(0x8f079643, &[message(4, "poll")]),
            Some(json!(["poll", [4, "poll", 1]])),
        ),
        (
            action(0x050c7ac8, &[long(0), long(61)]),
            Some(json!(["linked", null, [2, 61]])),
        ),
        (
            action(0x050c7ac8, &[long(61), long(0)]),
            Some(json!(["linked", [2, 61], null])),
        ),
        (
            action(
                0x0e6b76ae,
                &[
                    words(&[0xbfb5ad8b]),
                    join(&[
                        words(&[0x209b82db, 0xb2a2f663, 0]),
                        double(55.5),
                        double(25.25),
                        long(1),
                        text("Dubai"),
                    ]),
                ],
            ),
            Some(json!(["location", null, [25.25, 55.5, "Dubai"]])),
        ),
        (
            action(0x53909779, &[words(&[0, 30])]),
            Some(json!(["slowmode", null, 30])),
        ),
        (action(0x23209745, &[call()]), Some(json!(["startCall"]))),
        (action(0xdb9f9140, &[call()]), Some(json!(["endCall"]))),
        (
            action(0xf92424d2, &[call_participant(None)]),
            Some(json!(["mute", [0, 7], true])),
        ),
        (
            action(0xe64429c0, &[call_participant(None)]),
            Some(json!(["mute", [0, 7], false])),
        ),
        (flag(0x56d6a247, true), Some(json!(["callSettings", true]))),
        (
            action(0x5a50fca4, &[invite("one")]),
            Some(json!(["inviteDelete", ["one", [0, 7], 60]])),
        ),
        (
            action(0x410a134e, &[words(&[0xed107ab7])]),
            Some(json!(["inviteRevoke", "public"])),
        ),
        (
            action(0xe90ebb59, &[invite("old"), invite("new")]),
            Some(json!([
                "inviteEdit",
                ["old", [0, 7], 60],
                ["new", [0, 7], 60]
            ])),
        ),
        (
            action(0xfe9fc158, &[words(&[1]), invite("via")]),
            Some(json!(["joinedViaInvite", ["via", [0, 7], 60], true])),
        ),
        (
            action(0x3e7f6847, &[call_participant(Some(500))]),
            Some(json!(["volume", [0, 7], 500])),
        ),
        (
            action(0x3e7f6847, &[call_participant(None)]),
            Some(json!(["volume", [0, 7], 10000])),
        ),
        (
            action(0x6e941a38, &[words(&[0, 86400])]),
            Some(json!(["ttl", 0, 86400])),
        ),
        (
            action(0xafb6144a, &[invite("req"), long(5)]),
            Some(json!(["joinByRequest", ["req", [0, 7], 60], [0, 5]])),
        ),
        (
            flag(0xcb2ac766, true),
            Some(json!(["copyProtection", true])),
        ),
        (
            action(0x278f2868, &[message(5, "sent")]),
            Some(json!(["send", [5, "sent", 1]])),
        ),
        (
            action(0xbe4e0ef8, &[words(&[0xeafc32bc]), words(&[0x52928bca, 0])]),
            Some(json!(["reactions", "none", "all"])),
        ),
        (
            action(
                0xf04fb3a9,
                &[vector(&[text("a")]), vector(&[text("b"), text("c")])],
            ),
            Some(json!(["usernames", ["a"], ["b", "c"]])),
        ),
        (flag(0x02cc6383, true), Some(json!(["forum", true]))),
        (
            action(0x58707d28, &[topic(0, "New", Some(12))]),
            Some(json!(["createTopic", t("New", json!(12))])),
        ),
        (
            action(0x58707d28, &[deleted_topic()]),
            Some(json!(["createTopic", no_title()])),
        ),
        (
            action(0xae168909, &[topic(0, "Gone", None)]),
            Some(json!(["deleteTopic", t("Gone", json!(null))])),
        ),
        (
            action(0xae168909, &[deleted_topic()]),
            Some(json!(["deleteTopic", no_title()])),
        ),
        (
            action(
                0xf06fe208,
                &[topic(4, "Old", None), topic(64, "Hidden", Some(3))],
            ),
            Some(json!([
                "editTopic",
                [t("Old", json!(null)), true, false],
                [t("Hidden", json!(3)), false, true]
            ])),
        ),
        (
            action(0xf06fe208, &[deleted_topic(), deleted_topic()]),
            Some(json!([
                "editTopic",
                [no_title(), false, false],
                [no_title(), false, false]
            ])),
        ),
        (
            action(
                0x5d8d353b,
                &[words(&[3]), topic(0, "P", None), deleted_topic()],
            ),
            Some(json!(["pinTopic", t("P", json!(null)), no_title()])),
        ),
        (
            action(
                0x5d8d353b,
                &[words(&[3]), deleted_topic(), topic(0, "Q", Some(1))],
            ),
            Some(json!(["pinTopic", no_title(), t("Q", json!(1))])),
        ),
        (
            action(0x5d8d353b, &[words(&[0])]),
            Some(json!(["pinTopic", null, null])),
        ),
        (flag(0x64f36dfc, false), Some(json!(["antiSpam", false]))),
        (
            action(0x5796e780, &[color(2, 77), bare_color()]),
            Some(json!(["nameColor", 2, 77, 0, null])),
        ),
        (action(0x5796e780, &[collectible(), bare_color()]), None),
        (
            action(0x5e477b25, &[bare_color(), color(5, 88)]),
            Some(json!(["profileColor", null, null, 5, 88])),
        ),
        (action(0x5e477b25, &[bare_color(), collectible()]), None),
        (
            action(0x31bb5d52, &[wallpaper(None), wallpaper(Some((0, &[])))]),
            Some(json!(["wallpaper", null, null])),
        ),
        (
            action(
                0x31bb5d52,
                &[wallpaper(Some((1, &[255]))), wallpaper(Some((0, &[])))],
            ),
            Some(json!(["wallpaper", ["color", 255], null])),
        ),
        (
            action(
                0x31bb5d52,
                &[wallpaper(None), wallpaper(Some((17, &[1, 2, 45])))],
            ),
            Some(json!(["wallpaper", null, ["gradient", [1, 2]]])),
        ),
        (
            action(
                0x3ea9feb1,
                &[
                    words(&[0x2de11aae]),
                    join(&[words(&[0xe7ff068a, 1]), long(44), words(&[500])]),
                ],
            ),
            Some(json!(["status", null, [44, 500]])),
        ),
        (
            action(0x46d840ab, &[no_pack(), pack(40)]),
            Some(json!(["emojiPack", null, [40, 41]])),
        ),
        (
            flag(0x60a79c79, true),
            Some(json!(["signatureProfiles", true])),
        ),
        (
            action(0x64642db3, &[member(7), member(5)]),
            Some(json!(["extended", [0, 7], [0, 5]])),
        ),
        (action(0x64642db3, &[member(9), member(5)]), None),
        (
            flag(0xc517f77e, true),
            Some(json!(["autoTranslation", true])),
        ),
        (
            action(0x5806b4ec, &[long(7), text("old"), text("new")]),
            Some(json!(["rank", [0, 7], "old", "new"])),
        ),
    ];
    let user = |id: i64| {
        join(&[
            words(&[0xb1b8cc83, 3, 0]),
            long(id),
            long(id + 1000),
            text("u"),
        ])
    };
    let linked = join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0, 61, 0, 2061, 0]),
        text("L"),
        words(&[0x37c1011c, 1]),
    ]);
    let events: Vec<_> = cases
        .iter()
        .enumerate()
        .map(|(index, (bytes, _))| {
            let id = index as i64 + 1;
            join(&[
                words(&[0x1fad68cd]),
                long(id),
                words(&[100 + id as u32]),
                long(5),
                bytes.clone(),
            ])
        })
        .collect();
    let expected: Vec<_> = cases
        .iter()
        .enumerate()
        .filter_map(|(index, (_, value))| {
            let id = index as i64 + 1;
            value
                .as_ref()
                .map(|value| json!([id, 100 + id, [0, 5], value]))
        })
        .collect();
    let reply = join(&[
        words(&[0xed8af74d]),
        vector(&events),
        vector(&[linked]),
        vector(&[user(5), user(7)]),
    ]);
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch("linked-engine_admin_actions", &[json!({"reply": reply})])[0],
        json!({
            "events": expected,
            "peers": [[0, 5], [0, 7], [2, 6], [2, 61]],
            "compare": [true, false, true, false],
            "flags": [0xbffff, 0xbffff]
        })
    );
}
