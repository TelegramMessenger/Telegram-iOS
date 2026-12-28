use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_peers";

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
fn seen(dump: &str, traits: &str) -> Value {
    json!([expand(dump), expand(traits)])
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
fn peer(bytes: B) -> Value {
    json!({"op":"peer","rhs":bytes})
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
    let bot = U::new(
        14,
        (1 << 14) | (1 << 15) | (1 << 21) | (1 << 27),
        (1 << 1)
            | (1 << 11)
            | (1 << 13)
            | (1 << 16)
            | (1 << 17)
            | (1 << 18)
            | (1 << 19)
            | (1 << 20)
            | (1 << 22),
    )
    .with("hash", l(1))
    .with("first", s("bot"))
    .with("botVersion", i(1))
    .with("placeholder", s("ask"))
    .with("color", collectible())
    .with("profileColor", collectible());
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
    let mut list = vec![
        peer(full.build()),
        peer(bot.build()),
        peer(min.build()),
        peer(empty.clone()),
        peer(U::new(708513, 0, 0).with("last", s("solo")).build()),
        peer(U::new(489000, 0, 0).with("first", s("codes")).build()),
        peer(U::new(777000, 0, 0).with("first", s("T")).build()),
        peer(U::new(333000, 0, 0).with("first", s("S")).build()),
        peer(U::new(225079, 0, 0).with("first", s("I")).build()),
        peer(U::new(2666000, 0, 0).with("first", s("A")).build()),
        peer(U::new(1000, 0, 0).with("first", s("Me")).build()),
        peer(group(
            20,
            1 | (1 << 5) | (1 << 23) | (1 << 24) | (1 << 25),
            "team",
            &[],
        )),
        peer(group(
            21,
            (1 << 2) | (1 << 6) | (1 << 14) | (1 << 18),
            "",
            &[t(0xf35aec28, &[l(30), l(31)]), admin(1), banned(2, 5)],
        )),
        peer(group(22, (1 << 1) | (1 << 6), "g", &[i(0xee8c1e86)])),
        peer(t(0x29562865, &[l(23)])),
        peer(t(0x6592a1a7, &[l(24), s("gone")])),
    ];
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
    list.push(peer(super_group.build()));
    list.push(peer(broadcast.build()));
    list.push(peer(left.build()));
    list.push(peer(tf(
        0x17d493d5,
        1 << 8 | 1 << 10 | 1 << 16,
        &[l(36), l(37), s("kicked"), i(123)],
    )));
    list.push(peer(tf(0x17d493d5, 1 << 5, &[l(38), l(39), s("banned")])));
    list.push(peer(community(
        1 | (1 << 14) | (1 << 18),
        1 << 20,
        40,
        Some(41),
        "com",
        2000,
        &[admin(1), banned(2, 3)],
    )));
    list.push(peer(community(
        (1 << 2) | (1 << 12),
        0,
        42,
        Some(43),
        "",
        2000,
        &[],
    )));
    list.push(peer(tf(0xfd3cdab8, 1 << 13, &[l(44), l(45), s("closed")])));

    let input_color = cat(&[i(0xb8ea86a9), l(9)]);
    list.push(peer(
        U::new(16, 0, 1 << 2)
            .with("first", s("sen"))
            .with("photo", i(0x4f11bae1))
            .with("restriction", v(&[restriction("ios", "sensitive", "s")]))
            .with("color", input_color.clone())
            .build(),
    ));
    list.push(peer(
        C::new(46, 1 << 8, 0, "")
            .with("color", input_color.clone())
            .build(),
    ));
    list.push(peer(group(
        25,
        1 << 6,
        "from",
        &[cat(&[i(0x5b934f9d), t(0x7da07ec9, &[]), i(5), l(30)])],
    )));
    list
}

#[test]
fn api_users_chats_and_communities_parse_into_peers_and_expose_their_traits() {
    check(
        cases_p(),
        vec![
            seen(
                r"$U;",
                r"title=ann bee restriction=blocked address=live usernames=edit,live+ editable=edit letters=A,B small=80 large=640 generic scam fake verified premium closeFriend sensitive tabs nameColor=preset(green) verification=79 profileColor=4 effectiveColor=5 status=$G; background=77 profileBackground=3",
            ),
            seen(
                r"TelegramUser(id=u14,accessHash=personal(1),firstName='bot',botInfo=BotUserInfo(flags=16379,inlinePlaceholder='ask'),flags=0,storiesHidden=false,nameColor=$N;,backgroundEmojiId=3)",
                r"title=bot letters=B forum tabs forumOrMonoforum nameColor=$N; customColor background=3",
            ),
            seen(
                r"TelegramUser(id=u10,accessHash=genericPublic(99),firstName='zed',photo=$PB;,botInfo=BotUserInfo(flags=0),restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='extra',reason='custom',text='extra text')]),flags=1,nameColor=preset(violet))",
                r"title=zed restriction=extra text letters=Z small=80 large=640 verified tabs nameColor=preset(violet) customColor",
            ),
            seen(
                r"TelegramUser(id=u12,flags=0)",
                r"deleted tabs nameColor=preset(blue)",
            ),
            seen(
                r"TelegramUser(id=u708513,lastName='solo',flags=0,storiesHidden=false)",
                r"title=solo letters=S tabs nameColor=preset(orange) service replies repliesOrSaved",
            ),
            seen(
                r"TelegramUser(id=u489000,firstName='codes',flags=0,storiesHidden=false)",
                r"title=codes letters=C tabs nameColor=preset(orange) service codes repliesOrSaved",
            ),
            seen(
                r"TelegramUser(id=u777000,firstName='T',flags=0,storiesHidden=false)",
                r"title=T letters=T tabs nameColor=preset(red) service notifications",
            ),
            seen(
                r"TelegramUser(id=u333000,firstName='S',flags=0,storiesHidden=false)",
                r"title=S letters=S generic tabs nameColor=preset(green) service",
            ),
            seen(
                r"TelegramUser(id=u225079,firstName='I',flags=0,storiesHidden=false)",
                r"title=I letters=I generic tabs nameColor=preset(orange) import",
            ),
            seen(
                r"TelegramUser(id=u2666000,firstName='A',flags=0,storiesHidden=false)",
                r"title=A letters=A generic tabs nameColor=preset(orange) anonymous",
            ),
            seen(
                r"TelegramUser(id=u1000,firstName='Me',flags=0,storiesHidden=false)",
                r"title=Me letters=M generic tabs nameColor=preset(pink) repliesOrSaved",
            ),
            seen(
                r"TelegramGroup(id=g20,title='team',participantCount=7,role=creator(),membership=Member,flags=30,creationDate=1000,version=3)",
                r"title=team letters=T protected customColor groupOrChannel",
            ),
            seen(
                r"TelegramGroup(id=g21,title='',participantCount=7,role=admin(TelegramChatAdminRights(rights=1)),membership=Left,flags=0,defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=5),migrationReference=TelegramGroupToChannelMigrationReference(peerId=c30,accessHash=31),creationDate=1000,version=3)",
                r"customColor groupOrChannel",
            ),
            seen(
                r"TelegramGroup(id=g22,title='g',participantCount=7,role=member,membership=Left,flags=0,creationDate=1000,version=3)",
                r"title=g letters=G customColor groupOrChannel",
            ),
            seen(
                r"TelegramGroup(id=g23,title='',participantCount=0,role=member,membership=Removed,flags=0,creationDate=0,version=0)",
                r"customColor groupOrChannel",
            ),
            seen(
                r"TelegramGroup(id=g24,title='gone',participantCount=0,role=member,membership=Removed,flags=0,creationDate=0,version=0)",
                r"title=gone letters=G customColor groupOrChannel",
            ),
            seen(
                r"$S;",
                r"title=forum restriction=blocked address=both usernames=both+ editable=both letters=F small=80 large=640 scam fake verified subscription protected forum monoforum tabs forumOrMonoforum nameColor=preset(blue) customColor verification=84 profileColor=6 effectiveColor=6 status=emoji(fileId=83) background=81 profileBackground=82 groupOrChannel",
            ),
            seen(
                r"TelegramChannel(id=c32,accessHash=personal(33),title='news',creationDate=1000,version=0,participationStatus=kicked,info=broadcast(TelegramChannelBroadcastInfo(flags=15)),flags=0,storiesHidden=false)",
                r"title=news letters=N nameColor=preset(cyan) groupOrChannel",
            ),
            seen(
                r"TelegramChannel(id=c34,accessHash=genericPublic(35),title='min',creationDate=1000,version=0,participationStatus=left,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0)",
                r"title=min letters=M nameColor=preset(pink) groupOrChannel",
            ),
            seen(
                r"TelegramChannel(id=c36,accessHash=personal(37),title='kicked',creationDate=0,version=0,participationStatus=kicked,info=group(TelegramChannelGroupInfo(flags=0)),flags=8192,bannedRights=TelegramChatBannedRights(flags=1,untilDate=123))",
                r"title=kicked letters=K monoforum forumOrMonoforum nameColor=preset(orange) groupOrChannel",
            ),
            seen(
                r"TelegramChannel(id=c38,accessHash=personal(39),title='banned',creationDate=0,version=0,participationStatus=kicked,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0,bannedRights=TelegramChatBannedRights(flags=1,untilDate=2147483647))",
                r"title=banned letters=B nameColor=preset(green) groupOrChannel",
            ),
            seen(
                r"TelegramCommunity(id=c40,accessHash=personal(41),title='com',photo=$PE;,creationDate=2000,participationStatus=member,flags=1,collapsedInDialogs=true,adminRights=TelegramChatAdminRights(rights=1),defaultBannedRights=TelegramChatBannedRights(flags=0,untilDate=3))",
                r"title=com letters=C small=80 large=640 customColor groupOrChannel",
            ),
            seen(
                r"TelegramCommunity(id=c42,accessHash=genericPublic(43),title='',photo=$PE;,creationDate=2000,participationStatus=left,flags=2,collapsedInDialogs=false)",
                r"small=80 large=640 customColor groupOrChannel",
            ),
            seen(
                r"TelegramCommunity(id=c44,accessHash=personal(45),title='closed',creationDate=0,participationStatus=kicked,flags=0)",
                r"title=closed letters=C customColor groupOrChannel",
            ),
            seen(
                r"TelegramUser(id=u16,firstName='sen',restrictionInfo=PeerAccessRestrictionInfo(rules=[RestrictionRule(platform='ios',reason='sensitive',text='s')]),flags=32,storiesHidden=false)",
                r"title=sen letters=S generic closeFriend sensitive tabs nameColor=preset(violet)",
            ),
            seen(
                r"TelegramChannel(id=c46,title='',creationDate=1000,version=0,participationStatus=member,info=group(TelegramChannelGroupInfo(flags=0)),flags=0,storiesHidden=false)",
                r"nameColor=preset(cyan) groupOrChannel",
            ),
            seen(
                r"TelegramGroup(id=g25,title='from',participantCount=7,role=member,membership=Member,flags=0,creationDate=1000,version=3)",
                r"title=from letters=F customColor groupOrChannel",
            ),
        ],
    );
}
