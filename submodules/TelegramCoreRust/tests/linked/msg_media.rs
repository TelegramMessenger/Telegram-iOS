use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_media";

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
fn channel(id: i64) -> B {
    t(0xa2a5371e, &[l(id)])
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
fn audio(flags: u32) -> B {
    tf(0x9852f9c6, flags, &[i(7)])
}
fn media_document(flags: u32, opt: &[B]) -> B {
    tf(0x52d8ccd9, flags, opt)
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
fn cases_b() -> Vec<Value> {
    let mut list = vec![];
    let with = |media: B, extra: u32| {
        observe(
            "message",
            message(user(10), 1, extra, 0, &[("media", media)]),
            false,
        )
    };
    let video_media = |flags: u32| media_document(1, &[document(5, "video/mp4", &[video(flags)])]);
    let contact =
        |user_id: i64, card: &str| t(0x70322949, &[s("p"), s("f"), s("l"), s(card), l(user_id)]);
    for media in [
        tf(0xe216eb63, 1 | 4 | 8, &[photo(1), i(60)]),
        tf(0xe216eb63, 0, &[]),
        contact(12, "card"),
        contact(0, ""),
        t(0x56e0d474, &[geo()]),
        t(
            0x2ec0533f,
            &[geo(), s("title"), s("addr"), s("prov"), s("vid"), s("vt")],
        ),
        tf(0xb940c666, 1 | 2, &[geo(), i(90), i(600), i(25)]),
        media_document(
            1 | 4 | 8 | 16 | 1024,
            &[document(2, "audio/ogg", &[audio(1 << 10)]), i(12), i(30)],
        ),
        video_media(1),
        media_document(1 << 7, &[]),
        media_document(1 << 8, &[]),
        media_document(0, &[]),
        tf(
            0xddf10c3b,
            1 | 8 | 16,
            &[tf(0xb0d13e47, 1, &[l(3), s("w"), i(4)])],
        ),
        tf(0xddf10c3b, 2, &[tf(0xb0d13e47, 0, &[l(3), i(4)])]),
        tf(0xddf10c3b, 0, &[tf(0x211a1788, 0, &[l(3)])]),
        i(0x9f84f49e),
        i(0x3ded6320),
        t(
            0xfdb19008,
            &[tf(
                0xbdf9653b,
                0,
                &[l(6), l(7), s("sn"), s("gt"), s("gd"), photo(8)],
            )],
        ),
        tf(
            0xf6a548d3,
            2 | 8 | 4,
            &[s("it"), s("id"), i(9), s("XTR"), l(10), s("sp")],
        ),
        tf(
            0x773f4e66,
            1,
            &[
                t(
                    0x966e2dbf,
                    &[
                        l(11),
                        i(1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 | 256 | 512 | 1024 | 2048 | 4096),
                        twe("q", &[]),
                        v(&[tf(0x4b7d786a, 0, &[twe("a", &[]), y(&[1])])]),
                        i(100),
                        i(200),
                        v(&[s("AE")]),
                        l(12),
                    ],
                ),
                tf(0xba7bb15e, 0, &[]),
                t(0x56e0d474, &[geo()]),
            ],
        ),
        tf(
            0x773f4e66,
            0,
            &[
                t(0x966e2dbf, &[l(13), i(0), twe("r", &[]), v(&[]), l(14)]),
                tf(0xba7bb15e, 0, &[]),
            ],
        ),
        tf(
            0x8a53b014,
            1,
            &[
                tf(
                    0x49b92a26,
                    3,
                    &[
                        twe("list", &[]),
                        v(&[t(0xcba9a52f, &[i(1), twe("one", &[])])]),
                    ],
                ),
                v(&[t(0x221bb5e4, &[i(1), user(21), i(300)])]),
            ],
        ),
        tf(
            0x8cbec07,
            1,
            &[i(4), s("d"), t(0xda2ad647, &[y(&[5, 6]), l(100), l(200)])],
        ),
        tf(0x8cbec07, 0, &[i(3), s("e")]),
        tf(0x68cb6283, 2, &[channel(31), i(7)]),
        tf(
            0xaa073beb,
            1 | 2 | 8 | 16,
            &[
                v(&[l(31), l(32)]),
                v(&[s("AE")]),
                s("prize"),
                i(5),
                i(3),
                i(400),
            ],
        ),
        tf(0xaa073beb, 32, &[v(&[]), i(5), l(1000), i(400)]),
        tf(0xaa073beb, 0, &[v(&[]), i(5), i(400)]),
        tf(
            0xceaa3ea1,
            1 | 2 | 4 | 8 | 16,
            &[
                l(31),
                i(2),
                i(33),
                i(4),
                i(1),
                v(&[l(21)]),
                i(6),
                s("res"),
                i(500),
            ],
        ),
        tf(
            0xceaa3ea1,
            32,
            &[l(31), i(33), i(4), i(1), v(&[]), l(2000), i(500)],
        ),
        tf(0xceaa3ea1, 0, &[l(31), i(33), i(4), i(1), v(&[]), i(500)]),
        t(
            0xa8852491,
            &[l(75), v(&[tf(0xad628cc8, 1, &[i(640), i(480)])])],
        ),
        tf(0xca5cab89, 1, &[t(0xd8aa840f, &[l(15), l(16)])]),
        tf(0xca5cab89, 0, &[t(0xd8aa840f, &[l(15), l(16)])]),
        tf(0xca5cab89, 0, &[t(0xfe06823f, &[s("slug")])]),
        tf(
            0x2238f214,
            7 | 8 | 16 | 32,
            &[
                i(100),
                i(50),
                y(&[1, 2, 3]),
                s("pub"),
                l(41),
                s("chat"),
                l(42),
            ],
        ),
        tf(0x2238f214, 0, &[i(1), i(2), y(&[])]),
    ] {
        list.push(with(media, 0));
    }
    list
}

#[test]
fn every_message_media_variant_maps_to_media_attributes_and_tags() {
    check(
        cases_b(),
        vec![
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"AutoclearTimeoutMessageAttribute(timeout=60)",
                    r"MediaSpoilerMessageAttribute()",
                    r"ConsumableContentMessageAttribute()",
                    r"TextEntitiesMessageAttribute()",
                    r"$P1;",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaExpiredContent(data=image)",
                ],
            ),
            m(
                r"u10",
                r"u10 u12",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TelegramMediaContact(firstName='f',lastName='l',phoneNumber='p',peerId=u12,vCardData='card',peerIds=[u12])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TelegramMediaContact(firstName='f',lastName='l',phoneNumber='p')",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TelegramMediaMap(latitude=-1.5,longitude=2.5)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TelegramMediaMap(latitude=-1.5,longitude=2.5,venue=MapVenue(title='title',address='addr',provider='prov',id='vid',type='vt'))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=64/0/0 author=u10 text=''",
                    r"TelegramMediaMap(latitude=-1.5,longitude=2.5,heading=90,liveBroadcastingTimeout=600,liveProximityNotificationRadius=25)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=16/0/0 author=u10 text=''",
                    r"AutoclearTimeoutMessageAttribute(timeout=30)",
                    r"NonPremiumMessageAttribute()",
                    r"MediaSpoilerMessageAttribute()",
                    r"ForwardVideoTimestampAttribute(timestamp=12)",
                    r"ConsumableContentMessageAttribute(consumed=true)",
                    r"TextEntitiesMessageAttribute()",
                    r"$F2;'audio/ogg',size=9,attributes=[Audio(isVoice=true,duration=7)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=16/0/0 author=u10 text=''",
                    r"ConsumableContentMessageAttribute(consumed=true)",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaExpiredContent(data=videoMessage)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaExpiredContent(data=voiceMessage)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaExpiredContent(data=file)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"WebpagePreviewMessageAttribute(forceLargeMedia=true,isManuallyAdded=true,isSafe=true)",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWebpage(webpageId=m6:3,content=Pending(4,'w'))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"WebpagePreviewMessageAttribute(forceLargeMedia=false)",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWebpage(webpageId=m6:3,content=Pending(4))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaUnsupported()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaGame(gameId=6,accessHash=7,name='sn',title='gt',description='gd',image=$P8;)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaInvoice(title='it',description='id',receiptMessageId=u10_0_9,currency='XTR',totalAmount=10,startParam='sp',flags=3,version=1)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=16384/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaPoll(pollId=m15:11,publicity=public,kind=quiz(multipleAnswers=true),text='q',options=[TelegramMediaPollOption(text='a',opaqueIdentifier=x01)],results=TelegramMediaPollResults(hasUnseenVotes=false),isClosed=true,deadlineTimeout=100,deadlineDate=200,pollHash=12,openAnswers=true,revotingDisabled=true,shuffleAnswers=true,hideResultsUntilClose=true,isCreator=true,attachedMedia=TelegramMediaMap(latitude=-1.5,longitude=2.5),restrictToSubscribers=true,countries=['AE'])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=16384/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaPoll(pollId=m15:13,publicity=anonymous,kind=poll(),text='r',results=TelegramMediaPollResults(hasUnseenVotes=false),pollHash=14)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaTodo(flags=3,text='list',items=[Item(text='one',id=1)],completions=[Completion(id=1,date=300,completedBy=u21)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaDice(emoji='d',tonAmount=100,value=4,gameOutcome=GameOutcome(seed=x0506,tonAmount=200))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaDice(emoji='e',value=3)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaStory(peerIds=[c31],storyId=StoryId(peerId=c31,id=7),isMention=true)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaGiveaway(flags=1,channelPeerIds=[c31,c32],countries=['AE'],quantity=5,prize=premium(months=3),untilDate=400,prizeDescription='prize')",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaGiveaway(flags=0,quantity=5,prize=stars(amount=1000),untilDate=400)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaGiveawayResults(flags=3,launchMessageId=c31_0_33,additionalChannelsCount=2,winnersPeerIds=[u21],winnersCount=4,unclaimedCount=1,prize=premium(months=6),untilDate=500,prizeDescription='res')",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaGiveawayResults(flags=0,launchMessageId=c31_0_33,additionalChannelsCount=0,winnersCount=4,unclaimedCount=1,prize=stars(amount=2000),untilDate=500)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaPaidContent(amount=75,extendedMedia=[preview(dimensions=PixelDimensions(width=640,height=480))])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaLiveStream(call=GroupCallReference(id=15,accessHash=16),kind=rtmp)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaLiveStream(call=GroupCallReference(id=15,accessHash=16),kind=rtc)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWidget(width=100,height=50,payload=x010203,isCopy=true,canQuery=true,backgroundQuery=true,chatData=x63686174,publicData=x707562,publicDataHash=41,widgetId=42)",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWidget(width=1,height=2,payload=x)",
                ],
            ),
        ],
    );
}
