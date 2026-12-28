use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_merge";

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

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
const RULES: &str = "PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='ios',reason='sensitive',text='s'),RestrictionRule(platform='all',reason='ignored',text='no'),RestrictionRule(platform='android-ios',reason='porn',text='blocked')])";
const GIFT: &str = "starGift(id=1,fileId=2,title='t',slug='slug',patternFileId=3,innerColor=4,outerColor=5,patternColor=6,textColor=7)";
const COLLECTIBLE: &str = "collectible(PeerCollectibleColor(collectibleId=1,giftEmojiFileId=2,backgroundEmojiId=3,accentColor=4,colors=[5],darkAccentColor=6,darkColors=[7]))";
fn photos(datacenter: u32, photo: u32, extra: &str) -> String {
    let one = |side: u32, size: &str| {
        format!("TelegramMediaImageRepresentation(dimensions=PixelDimensions(width={side},height={side}),resource=CloudPeerPhotoSizeMediaResource(datacenterId={datacenter},photoId={photo},sizeSpec={size}),{extra}typeHint=generic)")
    };
    format!("[{},{}]", one(80, "small"), one(640, "fullSize"))
}
fn expand(text: &str) -> String {
    let text = text
        .replace("$U;", r"TelegramUser(id=u10,accessHash=personal(11),firstName='ann',lastName='bee',username='ann_old',phone='123',photo=$PA;,restrictionInfo=$R;,flags=511,emojiStatus=PeerEmojiStatus(content=$G;,expirationDate=8),usernames=[TelegramPeerUsername(flags=1,username='edit'),TelegramPeerUsername(flags=2,username='live')],storiesHidden=true,nameColor=preset(green),backgroundEmojiId=77,profileColor=cyan,profileBackgroundEmojiId=78,subscriberCount=500,verificationIconFileId=79,linkedCommunityId=c80)")
        .replace("$S;", r"TelegramChannel(id=c30,accessHash=personal(31),title='forum',username='old',photo=$PD;,creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=1)),flags=131071,restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='ios',reason='porn',text='blocked')]),adminRights=TelegramChatAdminRights(rights=2),bannedRights=TelegramChatBannedRights(flags=0,untilDate=6),defaultBannedRights=TelegramChatBannedRights(flags=8,untilDate=7),usernames=[TelegramPeerUsername(flags=3,username='both')],storiesHidden=true,nameColor=blue,backgroundEmojiId=81,profileColor=pink,profileBackgroundEmojiId=82,emojiStatus=PeerEmojiStatus(content=emoji(fileId=83),expirationDate=90),approximateBoostLevel=4,subscriptionUntilDate=5000,verificationIconFileId=84,sendPaidMessageStars=StarsAmount(value=85,nanos=0),linkedMonoforumId=c86,linkedCommunityId=c87)");
    let mut text = text
        .replace("$R;", RULES)
        .replace("$G;", GIFT)
        .replace("$N;", COLLECTIBLE);
    for (name, datacenter, photo, extra) in [
        (
            "$PA;",
            2,
            50,
            "immediateThumbnailData=x0109,hasVideo=true,isPersonal=true,",
        ),
        ("$PB;", 2, 50, ""),
        ("$PC;", 3, 51, ""),
        ("$PD;", 4, 60, "immediateThumbnailData=x02,hasVideo=true,"),
        ("$PE;", 4, 60, "hasVideo=true,"),
    ] {
        text = text.replace(name, &photos(datacenter, photo, extra));
    }
    text
}
fn stored(dump: &str) -> Value {
    json!(expand(dump))
}
fn restriction(platform: &str, reason: &str, text: &str) -> B {
    t(0xd072acb4, &[s(platform), s(reason), s(text)])
}
fn username(flags: u32, name: &str) -> B {
    tf(0xb4073647, flags, &[s(name)])
}
fn peer_color(flags: u32, parts: &[B]) -> B {
    tf(0xb54b5acf, flags, parts)
}
fn collectible() -> B {
    tf(
        0xb9c0639a,
        3,
        &[l(1), l(2), l(3), i(4), v(&[i(5)]), i(6), v(&[i(7)])],
    )
}
fn status_star() -> B {
    tf(
        0x7184603b,
        1,
        &[
            l(1),
            l(2),
            s("t"),
            s("slug"),
            l(3),
            i(4),
            i(5),
            i(6),
            i(7),
            i(8),
        ],
    )
}
fn user_photo(flags: u32) -> B {
    let thumb = if flags & 2 != 0 { y(&[1, 9]) } else { vec![] };
    tf(0x82d1f706, flags, &[l(50), thumb, i(2)])
}
fn chat_photo(flags: u32) -> B {
    let thumb = if flags & 2 != 0 { y(&[2]) } else { vec![] };
    tf(0x1c6e1c11, flags, &[l(60), thumb, i(4)])
}
fn no_photo() -> B {
    i(0x37c1011c)
}
fn admin(flags: u32) -> B {
    tf(0x5fb224d5, flags, &[])
}
fn banned(flags: u32, until: u32) -> B {
    tf(0x9f120418, flags, &[i(until)])
}

#[derive(Default)]
struct U {
    flags: u32,
    flags2: u32,
    id: i64,
    fields: Vec<(&'static str, B)>,
}
impl U {
    fn new(id: i64, flags: u32, flags2: u32) -> U {
        U {
            flags,
            flags2,
            id,
            fields: vec![],
        }
    }
    fn with(mut self, name: &'static str, value: B) -> U {
        self.fields.push((name, value));
        self
    }
    fn build(&self) -> B {
        let order: [(&str, u32, u32); 20] = [
            ("hash", 0, 0),
            ("first", 0, 1),
            ("last", 0, 2),
            ("username", 0, 3),
            ("phone", 0, 4),
            ("photo", 0, 5),
            ("status", 0, 6),
            ("botVersion", 0, 14),
            ("restriction", 0, 18),
            ("placeholder", 0, 19),
            ("emoji", 0, 30),
            ("usernames", 1, 0),
            ("color", 1, 8),
            ("profileColor", 1, 9),
            ("subscribers", 1, 12),
            ("verification", 1, 14),
            ("stars", 1, 15),
            ("community", 1, 21),
            ("", 9, 9),
            ("", 9, 9),
        ];
        for (name, _) in &self.fields {
            assert!(order.iter().any(|x| x.0 == *name), "{name}");
        }
        let mut flags = [self.flags, self.flags2];
        let mut body = vec![];
        for (name, word, bit) in order {
            if let Some((_, value)) = self.fields.iter().find(|x| x.0 == name) {
                flags[word as usize] |= 1 << bit;
                body.push(value.clone());
            }
        }
        cat(&[
            i(0xb1b8cc83),
            i(flags[0]),
            i(flags[1]),
            l(self.id),
            body.concat(),
        ])
    }
}

struct C {
    flags: u32,
    flags2: u32,
    id: i64,
    title: &'static str,
    photo: B,
    fields: Vec<(&'static str, B)>,
}
impl C {
    fn new(id: i64, flags: u32, flags2: u32, title: &'static str) -> C {
        C {
            flags,
            flags2,
            id,
            title,
            photo: no_photo(),
            fields: vec![],
        }
    }
    fn with(mut self, name: &'static str, value: B) -> C {
        self.fields.push((name, value));
        self
    }
    fn build(&self) -> B {
        let order: [(&str, u32, u32); 24] = [
            ("hash", 0, 13),
            ("title", 9, 9),
            ("username", 0, 6),
            ("photo", 9, 9),
            ("date", 9, 9),
            ("restriction", 0, 9),
            ("admin", 0, 14),
            ("banned", 0, 15),
            ("defaultBanned", 0, 18),
            ("count", 0, 17),
            ("usernames", 1, 0),
            ("color", 1, 7),
            ("profileColor", 1, 8),
            ("emoji", 1, 9),
            ("level", 1, 10),
            ("subscription", 1, 11),
            ("verification", 1, 13),
            ("stars", 1, 14),
            ("monoforum", 1, 18),
            ("community", 1, 20),
            ("pinned", 1, 22),
            ("", 8, 8),
            ("", 8, 8),
            ("", 8, 8),
        ];
        for (name, _) in &self.fields {
            assert!(order.iter().any(|x| x.0 == *name), "{name}");
        }
        let mut flags = [self.flags, self.flags2];
        let mut body = vec![];
        for (name, word, bit) in order {
            if name == "title" {
                body.push(s(self.title));
            } else if name == "photo" {
                body.push(self.photo.clone());
            } else if name == "date" {
                body.push(i(1000));
            } else if let Some((_, value)) = self.fields.iter().find(|x| x.0 == name) {
                flags[word as usize] |= 1 << bit;
                body.push(value.clone());
            }
        }
        cat(&[
            i(0x7ad15240),
            i(flags[0]),
            i(flags[1]),
            l(self.id),
            body.concat(),
        ])
    }
}

fn group(id: i64, flags: u32, title: &str, extra: &[B]) -> B {
    cat(&[
        i(0x41cbf256),
        i(flags),
        l(id),
        s(title),
        no_photo(),
        i(7),
        i(1000),
        i(3),
        extra.concat(),
    ])
}
fn community(
    flags: u32,
    flags2: u32,
    id: i64,
    hash: Option<i64>,
    title: &str,
    date: u32,
    extra: &[B],
) -> B {
    let flags = flags | if hash.is_some() { 1 << 13 } else { 0 };
    cat(&[
        i(0x65efe954),
        i(flags),
        i(flags2),
        l(id),
        hash.map(l).unwrap_or_default(),
        s(title),
        chat_photo(1),
        i(date),
        extra.concat(),
    ])
}

fn cases_p() -> Vec<Value> {
    let all_user_flags = (1 << 12) | (1 << 17) | (1 << 23) | (1 << 24) | (1 << 26) | (1 << 28);
    let full = U::new(10, all_user_flags, (1 << 2) | (1 << 3) | (1 << 10))
        .with("hash", l(11))
        .with("first", s("ann"))
        .with("last", s("bee"))
        .with("username", s("ann_old"))
        .with("phone", s("123"))
        .with("photo", user_photo(1 | 2 | 4))
        .with("status", i(0x09d05049))
        .with(
            "restriction",
            v(&[
                restriction("ios", "sensitive", "s"),
                restriction("all", "ignored", "no"),
                restriction("android-ios", "porn", "blocked"),
            ]),
        )
        .with("emoji", status_star())
        .with("usernames", v(&[username(1, "edit"), username(2, "live")]))
        .with("color", peer_color(1 | 2, &[i(3), l(77)]))
        .with("profileColor", peer_color(1 | 2, &[i(4), l(78)]))
        .with("subscribers", i(500))
        .with("verification", l(79))
        .with("stars", l(81))
        .with("community", l(80));
    let min = U::new(
        10,
        (1 << 20) | (1 << 14) | (1 << 16) | (1 << 17) | (1 << 25),
        0,
    )
    .with("hash", l(99))
    .with("first", s("zed"))
    .with("photo", user_photo(0))
    .with("botVersion", i(1))
    .with(
        "restriction",
        v(&[restriction("extra", "custom", "extra text")]),
    )
    .with("color", peer_color(1, &[i(2)]))
    .with("profileColor", collectible());
    let empty = t(0xd3bc4b7a, &[l(12)]);
    let channel_all = (1 << 0)
        | (1 << 7)
        | (1 << 8)
        | (1 << 19)
        | (1 << 21)
        | (1 << 22)
        | (1 << 23)
        | (1 << 24)
        | (1 << 25)
        | (1 << 26)
        | (1 << 27)
        | (1 << 28)
        | (1 << 29)
        | (1 << 30);
    let mut super_group = C::new(
        30,
        channel_all,
        (1 << 1) | (1 << 15) | (1 << 17) | (1 << 19) | (1 << 21) | (1 << 23),
        "forum",
    )
    .with("hash", l(31))
    .with("username", s("old"))
    .with("restriction", v(&[restriction("ios", "porn", "blocked")]))
    .with("admin", admin(2))
    .with("banned", banned(4, 6))
    .with("defaultBanned", banned(8, 7))
    .with("count", i(5))
    .with("usernames", v(&[username(3, "both")]))
    .with("color", peer_color(1 | 2, &[i(5), l(81)]))
    .with("profileColor", peer_color(1 | 2, &[i(6), l(82)]))
    .with("emoji", tf(0xe7ff068a, 1, &[l(83), i(90)]))
    .with("level", i(4))
    .with("subscription", i(5000))
    .with("verification", l(84))
    .with("stars", l(85))
    .with("monoforum", l(86))
    .with("community", l(87));
    super_group.photo = chat_photo(1 | 2);
    let broadcast = C::new(
        32,
        (1 << 1) | (1 << 5) | (1 << 11) | (1 << 20),
        (1 << 12) | (1 << 16),
        "news",
    )
    .with("hash", l(33))
    .with("color", collectible())
    .with("profileColor", collectible());
    let left = C::new(34, (1 << 2) | (1 << 12), 1 << 2, "min").with("hash", l(35));

    let input_color = cat(&[i(0xb8ea86a9), l(9)]);
    let mut list: Vec<Value> = vec![];
    let merge = |op: &str, lhs: Option<B>, rhs: B| match lhs {
        Some(lhs) => json!({"op":op,"lhs":lhs,"rhs":rhs}),
        None => json!({"op":op,"rhs":rhs}),
    };
    let base = U::new(
        10,
        (1 << 12) | (1 << 14),
        (1 << 2) | (1 << 10) | (1 << 1) | (1 << 16),
    )
    .with("stars", l(5))
    .with("hash", l(11))
    .with("first", s("ann"))
    .with("username", s("ann"))
    .with("photo", tf(0x82d1f706, 0, &[l(51), i(3)]))
    .with("botVersion", i(1))
    .with("community", l(80))
    .with("usernames", v(&[username(2, "live")]));
    let min_rich = U::new(
        10,
        (1 << 20)
            | (1 << 12)
            | (1 << 14)
            | (1 << 15)
            | (1 << 17)
            | (1 << 21)
            | (1 << 23)
            | (1 << 24)
            | (1 << 26)
            | (1 << 27)
            | (1 << 28),
        0,
    )
    .with("hash", l(99))
    .with("botVersion", i(1))
    .with("restriction", v(&[restriction("ios", "r", "t")]))
    .with("placeholder", s("p"))
    .with("emoji", tf(0xe7ff068a, 0, &[l(7)]))
    .with("color", collectible())
    .with("profileColor", peer_color(1, &[i(2)]))
    .with("subscribers", i(3));
    list.extend([
        merge("mergeApiUser", Some(base.build()), full.build()),
        merge("mergeApiUser", Some(base.build()), min.build()),
        merge("mergeApiUser", Some(base.build()), min_rich.build()),
        merge("mergeApiUser", None, min.build()),
        merge("mergeApiUser", Some(base.build()), empty.clone()),
        merge("mergeUser", None, min.build()),
        merge("mergeUser", Some(base.build()), full.build()),
        merge("mergeUser", Some(base.build()), min.build()),
        merge(
            "mergeUser",
            Some(min.build()),
            U::new(
                10,
                (1 << 14) | (1 << 17) | (1 << 23) | (1 << 24) | (1 << 26) | (1 << 28),
                0,
            )
            .with("botVersion", i(1))
            .build(),
        ),
    ]);
    let cached = C::new(30, (1 << 0) | (1 << 8) | (1 << 7), 1 << 1, "cached")
        .with("hash", l(31))
        .with("stars", l(5))
        .with("monoforum", l(86))
        .with("community", l(87))
        .with("admin", admin(1));
    let update = |flags: u32, flags2: u32| {
        C::new(30, flags | (1 << 12), flags2, "fresh")
            .with("hash", l(99))
            .with("username", s("u"))
    };
    list.extend([
        merge(
            "mergeApiChat",
            Some(cached.build()),
            update(
                (1 << 7) | (1 << 8) | (1 << 22) | (1 << 23) | (1 << 24),
                1 << 1,
            )
            .with("color", peer_color(1 | 2, &[i(1), l(2)]))
            .with("profileColor", peer_color(1 | 2, &[i(3), l(4)]))
            .with("stars", l(9))
            .with("community", l(8))
            .with("monoforum", l(7))
            .build(),
        ),
        merge(
            "mergeApiChat",
            Some(cached.build()),
            update(0, 0)
                .with("color", collectible())
                .with("profileColor", collectible())
                .build(),
        ),
        merge(
            "mergeApiChat",
            Some(broadcast.build()),
            update(1 << 12, 1 << 2).build(),
        ),
        merge("mergeApiChat", None, update(0, 0).build()),
        merge("mergeApiChat", Some(cached.build()), super_group.build()),
        merge("mergeApiChat", None, group(20, 0, "plain", &[])),
        merge("mergeChannel", None, left.build()),
        merge("mergeChannel", Some(cached.build()), super_group.build()),
        merge(
            "mergeChannel",
            Some(cached.build()),
            update(
                (1 << 7) | (1 << 8) | (1 << 23) | (1 << 24) | (1 << 26),
                1 << 2,
            )
            .build(),
        ),
        merge(
            "mergeChannel",
            Some(super_group.build()),
            C::new(30, 1 << 12, 0, "min").build(),
        ),
        merge(
            "mergeChannel",
            Some(broadcast.build()),
            C::new(32, 1 << 12, 0, "min").build(),
        ),
    ]);
    let known = community(
        1 | (1 << 14) | (1 << 18),
        1 << 20,
        40,
        Some(41),
        "known",
        2000,
        &[admin(1), banned(2, 3)],
    );
    let minimal = |flags: u32| community(flags | (1 << 12), 0, 40, Some(99), "minimal", 2001, &[]);
    list.extend([
        merge("mergeApiChat", Some(known.clone()), minimal(0)),
        merge(
            "mergeApiChat",
            Some(minimal(1)),
            community(1, 0, 40, Some(50), "full", 2002, &[]),
        ),
        merge(
            "mergeApiChat",
            None,
            community(0, 0, 40, Some(51), "new", 2003, &[]),
        ),
        merge("mergeApiChat", None, minimal(0)),
        merge("mergeCommunity", None, known.clone()),
        merge("mergeCommunity", Some(minimal(0)), known.clone()),
        merge("mergeCommunity", Some(known.clone()), minimal(0)),
        merge(
            "mergeCommunity",
            Some(minimal(0)),
            community((1 << 12) | 1, 0, 40, None, "nohash", 2004, &[]),
        ),
    ]);
    list.extend([
        merge(
            "mergeApiUser",
            None,
            U::new(10, 1 << 20, 0).with("hash", l(99)).build(),
        ),
        merge(
            "mergeApiUser",
            Some(base.build()),
            U::new(10, 1 << 20, 0)
                .with("color", input_color.clone())
                .build(),
        ),
        merge(
            "mergeApiChat",
            Some(cached.build()),
            C::new(30, 0, 0, "open")
                .with("color", input_color.clone())
                .build(),
        ),
        merge(
            "mergeChannel",
            Some(left.build()),
            C::new(34, 1 << 12, 0, "again").with("hash", l(36)).build(),
        ),
    ]);
    let linked = C::new(30, 1 << 8, 1 << 17, "mono").with("monoforum", l(32));
    list.push(json!({"op":"relations","peers":[
        U::new(10, 0, 0).with("first", s("a")).build(),
        group(20, 0, "g", &[]),
        linked.build(),
        C::new(32, 0, 0, "main").build(),
        community(0, 0, 40, Some(1), "c", 2000, &[]),
    ]}));
    list.push(json!({"op":"verification","rhs":cat(&[
        i(0xf72e0ed9), l(12), l(34),
        t(0x751f3146, &[s("Checked"), v(&[t(0xbd610bc9, &[i(0), i(7)])])]),
    ])}));
    list
}

#[test]
fn min_updates_merge_into_known_users_channels_and_communities() {
    check(
        cases_p().drain(..32).collect(),
        vec![
            stored(r"$U;"),
            stored(
                r"TelegramUser(id=u10,accessHash=personal(11),firstName='ann',username='ann',photo=$PB;,botInfo=BotUserInfo(flags=288),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='extra',reason='custom',text='extra text')]),flags=97,usernames=[TelegramPeerUsername(flags=2,username='live')],storiesHidden=false,nameColor=preset(violet),linkedCommunityId=c80)",
            ),
            stored(
                r"TelegramUser(id=u10,accessHash=personal(11),firstName='ann',username='ann',photo=$PC;,botInfo=BotUserInfo(flags=315,inlinePlaceholder='p'),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='ios',reason='r',text='t')]),flags=255,emojiStatus=PeerEmojiStatus(content=emoji(fileId=7)),usernames=[TelegramPeerUsername(flags=2,username='live')],storiesHidden=false,nameColor=$N;,backgroundEmojiId=3,profileColor=violet,subscriberCount=3,linkedCommunityId=c80)",
            ),
            stored(
                r"TelegramUser(id=u10,accessHash=genericPublic(99),firstName='zed',photo=$PB;,botInfo=BotUserInfo(flags=0),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='extra',reason='custom',text='extra text')]),flags=1,nameColor=preset(violet))",
            ),
            stored(r"TelegramUser(id=u12,flags=0)"),
            stored(
                r"TelegramUser(id=u10,accessHash=genericPublic(99),firstName='zed',photo=$PB;,botInfo=BotUserInfo(flags=0),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='extra',reason='custom',text='extra text')]),flags=1,nameColor=preset(violet))",
            ),
            stored(r"$U;"),
            stored(
                r"TelegramUser(id=u10,accessHash=personal(11),firstName='ann',username='ann',photo=$PC;,botInfo=BotUserInfo(flags=288),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='extra',reason='custom',text='extra text')]),flags=1,usernames=[TelegramPeerUsername(flags=2,username='live')],storiesHidden=false,nameColor=preset(violet),linkedCommunityId=c80)",
            ),
            stored(
                r"TelegramUser(id=u10,accessHash=genericPublic(99),firstName='zed',botInfo=BotUserInfo(flags=2),flags=31,storiesHidden=false)",
            ),
            stored(
                r"TelegramChannel(id=c30,accessHash=personal(31),title='fresh',username='u',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=1)),flags=51,adminRights=TelegramChatAdminRights(rights=1),storiesHidden=true,nameColor=orange,backgroundEmojiId=2,profileColor=green,profileBackgroundEmojiId=4,sendPaidMessageStars=StarsAmount(value=9,nanos=0),linkedMonoforumId=c7,linkedCommunityId=c8)",
            ),
            stored(
                r"TelegramChannel(id=c30,accessHash=personal(31),title='fresh',username='u',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=0)),flags=2,adminRights=TelegramChatAdminRights(rights=1),storiesHidden=true,sendPaidMessageStars=StarsAmount(value=5,nanos=0),linkedMonoforumId=c86,linkedCommunityId=c87)",
            ),
            stored(
                r"TelegramChannel(id=c32,accessHash=personal(33),title='fresh',username='u',creationDate=1000,version=0,participationStatus=kicked,info=broadcast(TelegramChannelBroadcastInfo(flags=15)),flags=0,storiesHidden=false)",
            ),
            stored(
                r"TelegramChannel(id=c30,accessHash=genericPublic(99),title='fresh',username='u',creationDate=1000,version=0,participationStatus=member,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0)",
            ),
            stored(r"$S;"),
            stored(
                r"TelegramGroup(id=g20,title='plain',participantCount=7,role=member,membership=Member,flags=0,creationDate=1000,version=3)",
            ),
            stored(
                r"TelegramChannel(id=c34,accessHash=genericPublic(35),title='min',creationDate=1000,version=0,participationStatus=left,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0)",
            ),
            stored(r"$S;"),
            stored(
                r"TelegramChannel(id=c30,accessHash=personal(31),title='fresh',username='u',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=0)),flags=179,storiesHidden=true,linkedMonoforumId=c86,linkedCommunityId=c87)",
            ),
            stored(
                r"TelegramChannel(id=c30,accessHash=personal(31),title='min',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=0)),flags=131022,storiesHidden=true,linkedMonoforumId=c86,linkedCommunityId=c87)",
            ),
            stored(
                r"TelegramChannel(id=c32,accessHash=personal(33),title='min',creationDate=1000,version=0,participationStatus=kicked,info=broadcast(TelegramChannelBroadcastInfo(flags=15)),flags=0,storiesHidden=false)",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(41),title='minimal',photo=$PE;,creationDate=2000,participationStatus=member,flags=2,collapsedInDialogs=false,adminRights=TelegramChatAdminRights(rights=1),defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=3))",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(50),title='full',photo=$PE;,creationDate=2001,participationStatus=member,flags=1,collapsedInDialogs=false)",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(51),title='new',photo=$PE;,creationDate=2003,participationStatus=member,flags=0,collapsedInDialogs=false)",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=genericPublic(99),title='minimal',photo=$PE;,creationDate=2001,participationStatus=member,flags=2,collapsedInDialogs=false)",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(41),title='known',photo=$PE;,creationDate=2000,participationStatus=member,flags=1,collapsedInDialogs=true,adminRights=TelegramChatAdminRights(rights=1),defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=3))",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(41),title='known',photo=$PE;,creationDate=2000,participationStatus=member,flags=1,collapsedInDialogs=true,adminRights=TelegramChatAdminRights(rights=1),defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=3))",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=personal(41),title='minimal',photo=$PE;,creationDate=2001,participationStatus=member,flags=2,collapsedInDialogs=false,adminRights=TelegramChatAdminRights(rights=1),defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=3))",
            ),
            stored(
                r"TelegramCommunity(id=c40,accessHash=genericPublic(99),title='nohash',photo=$PE;,creationDate=2004,participationStatus=member,flags=3,collapsedInDialogs=false)",
            ),
            stored(r"TelegramUser(id=u10,accessHash=genericPublic(99),flags=0)"),
            stored(
                r"TelegramUser(id=u10,accessHash=personal(11),firstName='ann',username='ann',photo=$PC;,flags=96,usernames=[TelegramPeerUsername(flags=2,username='live')],storiesHidden=false,linkedCommunityId=c80)",
            ),
            stored(
                r"TelegramChannel(id=c30,accessHash=personal(31),title='open',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=0)),flags=2,adminRights=TelegramChatAdminRights(rights=1),storiesHidden=false,sendPaidMessageStars=StarsAmount(value=5,nanos=0),linkedMonoforumId=c86,linkedCommunityId=c87)",
            ),
            stored(
                r"TelegramChannel(id=c34,accessHash=genericPublic(36),title='again',creationDate=1000,version=0,participationStatus=left,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0)",
            ),
        ],
    );
}

#[test]
fn rendered_peers_titles_and_bot_verification_follow_peer_relations() {
    check(
        cases_p().split_off(32),
        vec![
            json!({"titles":"a, g, mono, main, c","emptyTitles":"","secretTraits":"customColor secret","wrapped":"u10","rendered":[["u10","u10","u10","u10","u10"],["g20","g20","g20","g20","g20"],["c30","c30","c30,c32","c30","c32"],["c32","c32","c32","c32","c32"],["c40","c40","c40","c40","c40"],["s5","u10","s5,u10","u10","u10"],["u9999","-","","-","-"]]}),
            stored(
                r"PeerVerification(botId=u12,iconFileId=34,description='Checked',descriptionEntities=[MessageTextEntity(range=0..7,type=Bold)])",
            ),
        ],
    );
}
