use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_actions";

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
fn twe(text: &str, entities: &[B]) -> B {
    t(0x751f3146, &[s(text), v(entities)])
}


fn service(peer: B, id: u32, extra: u32, action: B, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32); 8] = [
        ("from", 8),
        ("peer", 99),
        ("saved", 28),
        ("reply", 3),
        ("date", 99),
        ("action", 99),
        ("reactions", 20),
        ("ttl", 25),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = extra;
    let mut body = vec![];
    for (name, bit) in order {
        if name == "peer" {
            body.push(peer.clone());
        } else if name == "action" {
            body.push(action.clone());
        } else if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            if bit < 32 {
                flags |= 1 << bit;
            }
            body.push(value.clone());
        } else if name == "date" {
            body.push(i(100));
        }
    }
    cat(&[i(0x7a800e0a), i(flags), i(id), body.concat()])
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
fn observe(op: &str, bytes: B, forum: bool) -> Value {
    json!({"op":op,"bytes":bytes,"forum":forum})
}

fn expected(peers: &str, head: &str, media: &str) -> Value {
    let mut stored = vec![format!(
        "g20_0_80 time=100 flags=68 {head} author=g20 text=''"
    )];
    if !media.is_empty() {
        let media = media.replace("$G;", GIFT).replace("$P;", &photo_dump(1));
        stored.push(format!("TelegramMediaAction(action={media})"));
    }
    let peers = format!("g20 {peers}").trim_end().to_string();
    json!({"peer":"g20","peers":peers,"replies":"-","stored":stored})
}
fn a(peers: &str, tags: &str, media: &str) -> Value {
    expected(peers, &format!("tags={tags}"), media)
}
fn topic(media: &str) -> Value {
    expected("", "tags=0/0/0 thread=80", media)
}
const GIFT: &str = "generic(Gift(id=9,file=TelegramMediaFile(fileId=m5:5,resource=CloudDocumentMediaResource(datacenterId=2,fileId=5,accessHash=1,size=9,fileReference=x),mimeType='a/b',size=9),price=50,convertStars=40,flags=0))";

fn photo_dump(id: i64) -> String {
    format!("TelegramMediaImage(imageId=m0:{id},representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId={id},accessHash=1,sizeSpec='x',size=30,fileReference=x0102),typeHint=generic)],reference=cloud(imageId={id},accessHash=1,fileReference=x0102),flags=0)")
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn cases_d() -> Vec<Value> {
    let call = || t(0xd8aa840f, &[l(15), l(16)]);
    let slug = || t(0xfe06823f, &[s("x")]);
    let gift = || {
        tf(
            0x313a9547,
            0,
            &[l(9), document(5, "a/b", &[]), l(50), l(40)],
        )
    };
    let stars = |amount: i64| t(0xbbb6b4a3, &[l(amount), i(7)]);
    let ton = |amount: i64| t(0x74aee3e0, &[l(amount)]);
    let answer = || tf(0x4b7d786a, 0, &[twe("o", &[]), y(&[1])]);
    let longs = |ids: &[i64]| v(&ids.iter().map(|x| l(*x)).collect::<Vec<_>>());
    let no = || i(0xbc799737);
    let yes = || i(0x997275b5);
    let mut actions = vec![
        i(0xb6aef7b0),
        t(0xbd47cbad, &[s("c"), longs(&[11, 12])]),
        t(0xb5a1ce5a, &[s("t")]),
        t(0x7fcb13a8, &[photo(1)]),
        i(0x95e3fbef),
        t(0x15cefd00, &[longs(&[11])]),
        t(0xa43f30cc, &[l(11)]),
        t(0x031224c3, &[l(11)]),
        t(0x95d2ac92, &[s("ch")]),
        t(0xe1037f92, &[l(30)]),
        t(0xea3948e9, &[s("m"), l(20)]),
        i(0x94bd38ed),
        i(0x9fbab604),
        t(0x92a72876, &[l(5), i(100)]),
        tf(
            0xffa00ccc,
            0,
            &[s("EUR"), l(1), y(&[]), t(0xea02c27e, &[s("c"), s("p")])],
        ),
        tf(
            0xc624b16e,
            1 | 4 | 8 | 16,
            &[s("EUR"), l(2), s("inv"), i(9)],
        ),
        tf(0x80e11a7f, 1 | 2 | 4, &[l(6), i(0x85e42301), i(33)]),
        tf(0x80e11a7f, 1, &[l(6), i(0xfaf7e8c9)]),
        tf(0x80e11a7f, 1, &[l(6), i(0xe095c1a0)]),
        tf(0x80e11a7f, 1, &[l(6), i(0x57adc690)]),
        tf(0x80e11a7f, 1, &[l(6), t(0x9fbbf1f7, &[s("g")])]),
        tf(0x80e11a7f, 0, &[l(6)]),
        i(0x4792929b),
        t(0xfae69f56, &[s("custom")]),
        tf(0xc516d679, 1, &[s("d.test")]),
        tf(
            0xc516d679,
            2 | 4,
            &[tf(
                0x95fcd1d6,
                0,
                &[l(1), l(2), s("sn"), s("App"), s("d"), photo(1), l(3)],
            )],
        ),
        tf(0xc516d679, 8, &[]),
        t(
            0x1b287353,
            &[v(&[]), t(0x33f0ea47, &[y(&[]), y(&[]), y(&[])])],
        ),
        t(
            0xd95c6154,
            &[v(&[
                i(0x9d2a81e3),
                i(0x3dac6a00),
                i(0x06e425c4),
                i(0xa0d0744b),
                i(0xcbe31e26),
                i(0x89137c0d),
                i(0xfc36954e),
                i(0x8b883488),
                i(0xb320aadb),
                i(0x8e3ca7ee),
                i(0x99a48f23),
                i(0x99e3806a),
                i(0xea02ec33),
            ])],
        ),
        i(0xf3f25f76),
        t(0x98e0d697, &[user(11), user(12), i(300)]),
        tf(
            0x34f87469,
            1 | 2 | 4,
            &[l(70), s("addr"), s("tx"), s("note"), s("ramp")],
        ),
        tf(0x7a0d7f42, 1, &[call(), i(60)]),
        tf(0x7a0d7f42, 0, &[slug()]),
        t(0x502f92f7, &[call(), longs(&[11])]),
        t(0x502f92f7, &[slug(), longs(&[11])]),
        tf(0x3c134d7b, 1, &[i(86400), l(11)]),
        tf(0x3c134d7b, 0, &[i(0)]),
        t(0xb3a07661, &[call(), i(500)]),
        t(0xb3a07661, &[slug(), i(500)]),
        t(0xb91bbd3a, &[t(0xc3dffc04, &[s("e")])]),
        i(0xebbca3cb),
        t(0x47dd8079, &[s("btn"), s("secret")]),
        t(0xb4c38cb5, &[s("btn2")]),
        tf(
            0x48e91302,
            1 | 2,
            &[
                s("USD"),
                l(499),
                i(90),
                s("TON"),
                l(5),
                twe("hb", &[entity(0xbd610bc9, 0, 2)]),
            ],
        ),
        tf(0x48e91302, 0, &[s("USD"), l(499), i(90)]),
        tf(
            0x45d5b021,
            1 | 2,
            &[s("USD"), l(99), l(50), s("TON"), l(4), s("tid")],
        ),
        tf(0x0d999256, 1, &[s("t"), i(5), l(6)]),
        tf(0xc0944820, 1 | 2 | 4 | 8, &[s("n"), l(0), yes(), no()]),
        tf(0xc0944820, 2, &[l(9)]),
        t(0x57de635e, &[photo(1)]),
        t(0x31518e9b, &[i(3), v(&[user(11), channel(31)])]),
        t(0x93b31848, &[i(4), v(&[])]),
        tf(0x5060a3f4, 1, &[t(0xe0804116, &[l(8), i(0)])]),
        tf(0x5060a3f4, 2, &[t(0xe0804116, &[l(8), i(0)])]),
        tf(
            0x31c48347,
            1 | 2 | 4 | 8 | 16 | 32,
            &[
                channel(31),
                i(30),
                s("slug"),
                s("USD"),
                l(1),
                s("TON"),
                l(2),
                twe("m", &[]),
            ],
        ),
        tf(0x31c48347, 0, &[i(30), s("slug")]),
        tf(0xa80f51e4, 1, &[l(77)]),
        tf(0x87e2f155, 1, &[i(3), i(1)]),
        t(0xcc02aa6d, &[i(4)]),
        tf(
            0x41b3e202,
            1,
            &[
                channel(31),
                s("XTR"),
                l(5),
                y(&[1]),
                t(0xea02c27e, &[s("ch"), s("p")]),
            ],
        ),
        tf(0xb00c47a2, 4, &[l(500), s("tx"), channel(31), i(22)]),
        t(0xac1f1fcd, &[i(2), l(10)]),
        tf(0x84b88578, 1, &[l(25)]),
        tf(
            0x2ffe2f7a,
            1 | 2 | 16 | 4 | 8,
            &[l(6), i(12), v(&[user(11)])],
        ),
        tf(0x2ffe2f7a, 0, &[l(6)]),
        t(0xcc7c5c89, &[v(&[i(1)]), v(&[i(2)])]),
        t(
            0xc7edbc83,
            &[v(&[t(0xcba9a52f, &[i(3), twe("task", &[])])])],
        ),
        tf(0xee7a1596, 1 | 2 | 4 | 16, &[s("why"), stars(5)]),
        tf(0xee7a1596, 1 | 2 | 16, &[ton(6)]),
        tf(0xee7a1596, 1 | 2, &[]),
        tf(0xee7a1596, 1, &[]),
        tf(0xee7a1596, 2 | 16, &[stars(8)]),
        tf(0xee7a1596, 2 | 16, &[ton(9)]),
        tf(0xee7a1596, 2, &[]),
        tf(0xee7a1596, 8 | 16, &[i(900), stars(11)]),
        tf(0xee7a1596, 0, &[]),
        t(0x95ddcf69, &[ton(3)]),
        tf(0x69f916f8, 1, &[]),
        tf(0xa8a3c699, 1, &[s("USD"), l(1), s("TON"), l(2), s("tx")]),
        t(0x2c8f2a25, &[tf(0x6c8e1e06, 1, &[i(3), i(4), i(1990)])]),
        tf(0x774278d4, 1 | 2, &[gift(), stars(12), i(700)]),
        tf(
            0x444a6568,
            1 | 4096 | (1 << 30),
            &[l(44), gift(), l(1000), i(250), i(800), s("oa")],
        ),
        tf(0x73ada76b, 1, &[gift(), stars(13)]),
        t(0xb07ed085, &[l(11)]),
        t(0xe188503b, &[l(12)]),
        t(0xbf7d6572, &[yes(), no()]),
        tf(0x3e2793ba, 1, &[no(), yes()]),
        t(0xe509b17b, &[l(11)]),
        t(0x16605e3e, &[l(11)]),
        t(0x9da1cd6c, &[answer()]),
        t(0x399674dc, &[answer()]),
        tf(0x5d20bae8, 1, &[l(30)]),
        tf(0x5d20bae8, 0, &[]),
        t(0x4a8bfe80, &[l(30)]),
        tf(
            0x69b8c4bf,
            1 | 2 | 4 | 16,
            &[l(1), i(2), s("tp"), s("tr"), s("dapp")],
        ),
        i(0xc1d2f1c6),
        tf(
            0xea2c31d3,
            1 | 2
                | 4
                | 8
                | 16
                | 32
                | 256
                | 512
                | 1024
                | 2048
                | 4096
                | 8192
                | 16384
                | 32768
                | 65536
                | 131072
                | 262144
                | 524288,
            &[
                gift(),
                twe("g", &[]),
                l(20),
                i(21),
                l(22),
                user(11),
                channel(31),
                l(23),
                s("hash"),
                i(24),
                user(12),
                i(25),
            ],
        ),
        tf(0xea2c31d3, 0, &[gift()]),
    ];
    actions.push(tf(
        0x7e1c1187,
        1 | 2
            | 4
            | 8
            | 16
            | 32
            | 64
            | 128
            | 256
            | 512
            | 1024
            | 2048
            | 4096
            | 8192
            | 16384
            | 32768
            | 65536
            | 131072
            | 262144,
        &[
            gift(),
            i(31),
            l(32),
            user(11),
            channel(31),
            l(33),
            stars(34),
            i(35),
            i(36),
            l(37),
            i(38),
            twe("u", &[]),
        ],
    ));
    actions.push(tf(0x7e1c1187, 0, &[gift()]));
    actions
        .into_iter()
        .map(|action| observe("message", service(chat(20), 80, 0, action, &[]), false))
        .collect()
}

#[test]
fn every_service_action_maps_to_its_stored_action_peers_and_global_tags() {
    check(
        cases_d(),
        vec![
            a(r"", r"0/0/0", r""),
            a(r"u11 u12", r"0/0/0", r"groupCreated(title='c')"),
            a(r"", r"0/0/0", r"titleUpdated(title='t')"),
            a(r"", r"0/0/0", r"photoUpdated(image=$P;)"),
            a(r"", r"0/0/0", r"photoUpdated()"),
            a(r"u11", r"0/0/0", r"addedMembers(peerIds=[u11])"),
            a(r"u11", r"0/0/0", r"removedMembers(peerIds=[u11])"),
            a(r"u11", r"0/0/0", r"joinedByLink(inviter=u11)"),
            a(r"", r"0/0/0", r"groupCreated(title='ch')"),
            a(r"c30", r"0/0/0", r"groupMigratedToChannel(channelId=c30)"),
            a(
                r"g20",
                r"0/0/0",
                r"channelMigratedFromGroup(title='m',groupId=g20)",
            ),
            a(r"", r"0/0/0", r"pinnedMessageUpdated"),
            a(r"", r"0/0/0", r"historyCleared"),
            a(r"", r"0/0/0", r"gameScore(gameId=5,score=100)"),
            a(r"", r"0/0/0", r""),
            a(
                r"",
                r"0/0/0",
                r"paymentSent(currency='EUR',totalAmount=2,invoiceSlug='inv',isRecurringInit=true,isRecurringUsed=true)",
            ),
            a(
                r"",
                r"0/3/0",
                r"phoneCall(callId=6,discardReason=missed,duration=33,isVideo=true)",
            ),
            a(r"", r"0/1/0", r"phoneCall(callId=6,discardReason=busy)"),
            a(
                r"",
                r"0/1/0",
                r"phoneCall(callId=6,discardReason=disconnect)",
            ),
            a(r"", r"0/1/0", r"phoneCall(callId=6,discardReason=hangup)"),
            a(r"", r"0/1/0", r"phoneCall(callId=6,discardReason=hangup)"),
            a(r"", r"0/1/0", r"phoneCall(callId=6)"),
            a(r"", r"0/0/0", r"historyScreenshot"),
            a(r"", r"0/0/0", r"customText(text='custom')"),
            a(r"", r"0/0/0", r"botDomainAccessGranted(domain='d.test')"),
            a(
                r"",
                r"0/0/0",
                r"botAppAccessGranted(appName='App',type=attachMenu)",
            ),
            a(r"", r"0/0/0", r"botAppAccessGranted(type=request)"),
            a(r"", r"0/0/0", r""),
            a(
                r"",
                r"0/0/0",
                r"botSentSecureValues(types=[personalDetails,passport,driversLicense,idCard,address,bankStatement,utilityBill,rentalAgreement,phone,email,internalPassport,passportRegistration,temporaryRegistration])",
            ),
            a(r"", r"0/0/0", r"peerJoined"),
            a(
                r"u11 u12",
                r"0/0/0",
                r"geoProximityReached(from=u11,to=u12,distance=300)",
            ),
            a(
                r"",
                r"0/0/0",
                r"gramTransfer(amount=70,peerAddress='addr',transactionId='tx',comment='note',commentEncrypted=true,onrampProviderName='ramp')",
            ),
            a(
                r"",
                r"0/0/0",
                r"groupPhoneCall(callId=15,accessHash=16,duration=60)",
            ),
            a(r"", r"0/0/0", r""),
            a(
                r"u11",
                r"0/0/0",
                r"inviteToGroupPhoneCall(callId=15,accessHash=16,peerIds=[u11])",
            ),
            a(r"u11", r"0/0/0", r""),
            a(
                r"",
                r"0/0/0",
                r"messageAutoremoveTimeoutUpdated(period=86400,autoSettingSource=u11)",
            ),
            a(r"", r"0/0/0", r"messageAutoremoveTimeoutUpdated(period=0)"),
            a(
                r"",
                r"0/0/0",
                r"groupPhoneCall(callId=15,accessHash=16,scheduleDate=500)",
            ),
            a(r"", r"0/0/0", r""),
            a(r"", r"0/0/0", r"setChatTheme(chatTheme=emoticon('e'))"),
            a(r"", r"0/0/0", r"joinedByRequest"),
            a(r"", r"0/0/0", r"webViewData('btn')"),
            a(r"", r"0/0/0", r"webViewData('btn2')"),
            a(
                r"",
                r"0/0/0",
                r"giftPremium(currency='USD',amount=499,days=90,cryptoCurrency='TON',cryptoAmount=5,text='hb',entities=[MessageTextEntity(range=0..2,type=Bold)])",
            ),
            a(
                r"",
                r"0/0/0",
                r"giftPremium(currency='USD',amount=499,days=90)",
            ),
            a(
                r"",
                r"0/0/0",
                r"giftStars(currency='USD',amount=99,count=50,cryptoCurrency='TON',cryptoAmount=4,transactionId='tid')",
            ),
            topic(r"topicCreated(title='t',iconColor=5,iconFileId=6)"),
            a(
                r"",
                r"0/0/0",
                r"topicEdited(components=[title('n'),iconFileId(-),isClosed(true),isHidden(false)])",
            ),
            a(r"", r"0/0/0", r"topicEdited(components=[iconFileId(9)])"),
            a(r"", r"0/0/0", r"suggestedProfilePhoto(image=$P;)"),
            a(
                r"u11 c31",
                r"0/0/0",
                r"requestedPeer(buttonId=3,peerIds=[u11,c31])",
            ),
            a(r"", r"0/0/0", r"requestedPeer(buttonId=4)"),
            a(
                r"",
                r"0/0/0",
                r"setSameChatWallpaper(wallpaper=color(16777215))",
            ),
            a(
                r"",
                r"0/0/0",
                r"setChatWallpaper(wallpaper=color(16777215),forBoth=true)",
            ),
            a(
                r"c31",
                r"0/0/0",
                r"giftCode(slug='slug',fromGiveaway=true,isUnclaimed=true,boostPeerId=c31,months=30,currency='USD',amount=1,cryptoCurrency='TON',cryptoAmount=2,text='m')",
            ),
            a(r"", r"0/0/0", r"giftCode(slug='slug',months=30)"),
            a(r"", r"0/0/0", r"giveawayLaunched(stars=77)"),
            a(
                r"",
                r"0/0/0",
                r"giveawayResults(winners=3,unclaimed=1,stars=true)",
            ),
            a(r"", r"0/0/0", r"boostsApplied(boosts=4)"),
            a(
                r"c31",
                r"0/0/0",
                r"paymentRefunded(peerId=c31,currency='XTR',totalAmount=5,payload=x01,transactionId='ch')",
            ),
            a(
                r"c31",
                r"0/0/0",
                r"prizeStars(amount=500,isUnclaimed=true,boostPeerId=c31,transactionId='tx',giveawayMessageId=c31_0_22)",
            ),
            a(r"", r"0/0/0", r"paidMessagesRefunded(count=2,stars=10)"),
            a(
                r"",
                r"0/0/0",
                r"paidMessagesPriceEdited(stars=25,broadcastMessagesAllowed=true)",
            ),
            a(
                r"u11",
                r"0/3/0",
                r"conferenceCall(ConferenceCall(callId=6,duration=12,flags=7,otherParticipants=[u11]))",
            ),
            a(
                r"",
                r"0/1/0",
                r"conferenceCall(ConferenceCall(callId=6,flags=0))",
            ),
            a(
                r"",
                r"0/0/0",
                r"todoCompletions(completed=[1],incompleted=[2])",
            ),
            a(r"", r"0/0/0", r"todoAppendTasks([Item(text='task',id=3)])"),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=5,nanos=7),currency=stars)),comment='why'))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=6,nanos=0),currency=ton))))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=0,nanos=0),currency=stars))))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=generic))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=8,nanos=7),currency=stars))))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=9,nanos=0),currency=ton))))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=rejected(reason=lowBalance(balanceNeeded=CurrencyAmount(amount=StarsAmount(value=0,nanos=0),currency=stars))))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=approved(timestamp=900,amount=CurrencyAmount(amount=StarsAmount(value=11,nanos=7),currency=stars)))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostApprovalStatus(status=approved())",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostSuccess(amount=CurrencyAmount(amount=StarsAmount(value=3,nanos=0),currency=ton))",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedPostRefund(SuggestedPostRefund(isUserInitiated=true))",
            ),
            a(
                r"",
                r"0/0/0",
                r"giftTon(currency='USD',amount=1,cryptoCurrency='TON',cryptoAmount=2,transactionId='tx')",
            ),
            a(
                r"",
                r"0/0/0",
                r"suggestedBirthday(TelegramBirthday(day=3,month=4,year=1990))",
            ),
            a(
                r"",
                r"0/0/0",
                r"starGiftPurchaseOffer(gift=$G;,amount=CurrencyAmount(amount=StarsAmount(value=12,nanos=7),currency=stars),expireDate=700,isAccepted=true,isDeclined=true)",
            ),
            a(
                r"",
                r"0/0/0",
                r"starGiftOnchainOffer(StarGiftOnchainOffer(flags=4097,offerId=44,gift=$G;,amount=1000,feeBps=250,expiresAt=800,offerAddress='oa'))",
            ),
            a(
                r"",
                r"0/0/0",
                r"starGiftPurchaseOfferDeclined(gift=$G;,amount=CurrencyAmount(amount=StarsAmount(value=13,nanos=7),currency=stars),hasExpired=true)",
            ),
            a(
                r"u11",
                r"0/0/0",
                r"groupCreatorChange(GroupCreatorChange(kind=pending,targetPeerId=u11))",
            ),
            a(
                r"u12",
                r"0/0/0",
                r"groupCreatorChange(GroupCreatorChange(kind=applied,targetPeerId=u12))",
            ),
            a(r"", r"0/0/0", r"copyProtectionToggle(previousValue=true)"),
            a(
                r"",
                r"0/0/0",
                r"copyProtectionRequest(hasExpired=true,newValue=true)",
            ),
            a(r"", r"0/0/0", r"botInvite(inviterId=u11)"),
            a(r"u11", r"0/0/0", r"managedBotCreated(botId=u11)"),
            a(
                r"",
                r"0/0/0",
                r"pollOptionAppended(TelegramMediaPollOption(text='o',opaqueIdentifier=x01))",
            ),
            a(
                r"",
                r"0/0/0",
                r"pollOptionDeleted(TelegramMediaPollOption(text='o',opaqueIdentifier=x01))",
            ),
            a(r"c30", r"0/0/0", r"communityChanged(communityId=c30)"),
            a(r"", r"0/0/0", r"communityChanged()"),
            a(r"c30", r"0/0/0", r"joinedViaCommunity(communityId=c30)"),
            a(
                r"",
                r"0/0/0",
                r"walletTonConnectRequest(flags=23,sessionId=1,expires=2,topic='tp',traceId='tr',dappName='dapp')",
            ),
            a(r"", r"0/0/0", r"noPaidMessagesTokenUsed"),
            a(
                r"",
                r"0/0/0",
                r"starGift(gift=$G;,convertStars=20,text='g',nameHidden=true,savedToProfile=true,converted=true,upgraded=true,canUpgrade=true,upgradeStars=22,isRefunded=true,isPrepaidUpgrade=true,upgradeMessageId=21,peerId=c31,senderId=u11,savedId=23,prepaidUpgradeHash='hash',giftMessageId=24,upgradeSeparate=true,isAuctionAcquired=true,toPeerId=u12,number=25)",
            ),
            a(r"", r"0/0/0", r"starGift(gift=$G;)"),
            a(
                r"",
                r"0/0/0",
                r"starGiftUnique(gift=$G;,isUpgrade=true,isTransferred=true,savedToProfile=true,canExportDate=31,transferStars=32,isRefunded=true,isPrepaidUpgrade=true,peerId=c31,senderId=u11,savedId=33,resaleAmount=CurrencyAmount(amount=StarsAmount(value=34,nanos=7),currency=stars),canTransferDate=35,canResaleDate=36,dropOriginalDetailsStars=37,assigned=true,fromOffer=true,canCraftAt=38,isCrafted=true,text='u',nameHidden=true)",
            ),
            a(r"", r"0/0/0", r"starGiftUnique(gift=$G;)"),
        ],
    );
}
