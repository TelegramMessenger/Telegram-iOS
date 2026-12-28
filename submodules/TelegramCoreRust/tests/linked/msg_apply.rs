use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_apply";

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

const CHANNEL: i64 = (2 << 32) | 70;
const USER: i64 = 2000;

fn peer_user(id: i64) -> B {
    t(0x59511722, &[l(id)])
}
fn peer_channel(id: i64) -> B {
    t(0xa2a5371e, &[l(id)])
}
fn api_message(peer: B, id: u32, date: u32, text: &str, extra: u32, tail: &[B]) -> B {
    t(
        0xf901a47e,
        &[
            i(2 | extra),
            i(0),
            i(id),
            peer,
            i(date),
            s(text),
            tail.concat(),
        ],
    )
}
fn processing_message(peer: B, id: u32) -> B {
    t(
        0xf901a47e,
        &[i(2), i(1 << 4), i(id), peer, i(900), s("video")],
    )
}
fn assigned(id: u32, random: i64) -> B {
    t(0x4e90bfd6, &[i(id), l(random)])
}
fn new_message(message: B, pts: u32) -> B {
    t(0x1f2b0afd, &[message, i(pts), i(1)])
}
fn new_channel_message(message: B, pts: u32) -> B {
    t(0x62ba04d9, &[message, i(pts), i(1)])
}
fn updates(list: &[B]) -> B {
    t(0x74ae4240, &[v(list), v(&[]), v(&[]), i(1000), i(0)])
}
fn short_sent(flags: u32, id: u32, date: u32, tail: &[B]) -> B {
    tf(
        0x9015e101,
        flags,
        &[i(id), i(20), i(1), i(date), tail.concat()],
    )
}
fn geo_media() -> B {
    t(0x56e0d474, &[tf(0xb2a2f663, 0, &[d(2.5), d(1.5), l(9)])])
}
fn document_media(id: i64, attributes: &[B]) -> B {
    tf(
        0x52d8ccd9,
        1,
        &[tf(
            0x8fd4c4d8,
            0,
            &[
                l(id),
                l(1),
                y(&[1]),
                i(1),
                s("a/b"),
                l(10),
                i(2),
                v(attributes),
            ],
        )],
    )
}
fn sticker(id: i64) -> B {
    document_media(
        id,
        &[tf(0x6319d612, 0, &[s("s"), t(0x861cc8a0, &[s("pack")])])],
    )
}
fn gif(id: i64, linked: bool) -> B {
    let mut attributes = vec![t(0x11b58939, &[])];
    if linked {
        attributes.push(t(0x9801d2f7, &[]));
    }
    document_media(id, &attributes)
}
fn message_with_media(peer: B, id: u32, date: u32, media: B) -> B {
    api_message(peer, id, date, "server", 1 << 9, &[media])
}
fn photo_media(id: i64) -> B {
    tf(
        0xe216eb63,
        1,
        &[tf(
            0xfb197a65,
            0,
            &[
                l(id),
                l(1),
                y(&[1]),
                i(1),
                v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
                i(2),
            ],
        )],
    )
}
fn supergroup(flags: u32) -> B {
    tf(
        0x7ad15240,
        flags | (1 << 8) | (1 << 13),
        &[i(0), l(70), l(71), s("g"), t(0x37c1011c, &[]), i(5)],
    )
}

fn service_message(peer: B, id: u32) -> B {
    t(0x7a800e0a, &[i(2), i(id), peer, i(400), t(0x94bd38ed, &[])])
}
fn rich_message(peer: B, id: u32) -> B {
    let block = t(0x467a0766, &[t(0x744694e0, &[s("sent")])]);
    let rich = tf(0xbaf39d8b, 0, &[v(&[block]), v(&[]), v(&[])]);
    t(
        0xf901a47e,
        &[i(2), i(1 << 13), i(id), peer, i(200), s(""), rich],
    )
}
fn flagged_media(flags: u32) -> B {
    tf(
        0x52d8ccd9,
        1 | flags,
        &[tf(
            0x8fd4c4d8,
            0,
            &[
                l(70),
                l(1),
                y(&[1]),
                i(1),
                s("a/b"),
                l(10),
                i(2),
                v(&[t(0x15590068, &[s("f.bin")])]),
            ],
        )],
    )
}
fn local(id: u32, unique: i64) -> Value {
    json!({"id":id,"unique":unique})
}

fn short_cases() -> Vec<Value> {
    let bold = v(&[t(0xbd610bc9, &[i(0), i(2)])]);
    vec![
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"entities":true,"stale":true,"schedule":99}],
            "updates":short_sent((1 << 7) | (1 << 9) | (1 << 25), 5, 2_000_000_000, &[geo_media(), bold, i(60)])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"entities":true,"stale":true,"forwarded":true,"pinned":true,"thread":4}],
            "updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"entities":true}],
            "updates":short_sent(1 << 7, 5, 200, &[v(&[])])}),
        json!({"peer":USER,"messages":[{"id":1,"unique":11}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"history":[4],"filled":true,"statePts":19,"messages":[{"id":1,"unique":11}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"history":[4],"filled":true,"statePts":18,"messages":[{"id":1,"unique":11}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"history":[5],"messages":[{"id":1,"unique":11}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":4}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"schedule":200}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":6,"quick":"hi"}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"media":gif(40, false)}],"updates":short_sent(1 << 9, 5, 200, &[gif(41, false)])}),
    ]
}

fn edge_cases() -> Vec<Value> {
    let user = peer_user(USER);
    let channel = peer_channel(70);
    let forum = json!([supergroup(1 << 30)]);
    let grouped = |list: &[B], messages: Value| json!({"peer":USER,"grouped":true,"filled":true,"messages":messages,"updates":updates(list)});
    vec![
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":updates(&[assigned(5, 11), new_message(service_message(user.clone(), 5), 20)])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":updates(&[assigned(5, 11), new_message(t(0x90a6ca84, &[i(1), i(5), user.clone()]), 20)])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":short_sent(1 << 9, 5, 200, &[flagged_media((1 << 3) | (1 << 4))])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":4}],"updates":updates(&[assigned(5, 11)])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":6,"quick":"go","thread":8}],"updates":short_sent(0, 5, 200, &[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"stale":true}],
            "updates":updates(&[assigned(5, 11), new_channel_message(api_message(channel.clone(), 5, 200, "elsewhere", 0, &[]), 33)])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"rich":true}],
            "updates":updates(&[assigned(5, 11), new_message(rich_message(user.clone(), 5), 20)])}),
        json!({"peer":CHANNEL,"filled":true,"chats":[tf(0x7ad15240, (1 << 5) | (1 << 13), &[i(0), l(70), l(71), s("b"), t(0x37c1011c, &[]), i(5)])],"slowMode":30,"messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_channel_message(api_message(channel.clone(), 5, 200, "post", 0, &[]), 30)])}),
        json!({"peer":CHANNEL,"grouped":true,"filled":true,"chats":forum,"messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_channel_message(api_message(channel.clone(), 5, 200, "topic", 0, &[]), 30)])}),
        grouped(
            &[
                assigned(6, 11),
                new_message(api_message(user.clone(), 6, 200, "quiet", 1 << 13, &[]), 20),
            ],
            json!([{"id":1,"unique":11,"media":document_media(67, &[t(0x15590068, &[s("f.bin")])])}]),
        ),
    ]
}

fn full_cases() -> Vec<Value> {
    let user = peer_user(USER);
    let reply = |random: i64, id: u32, date: u32| {
        updates(&[
            assigned(id, random),
            new_message(api_message(peer_user(USER), id, date, "server", 0, &[]), 20),
        ])
    };
    vec![
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":reply(11, 5, 200)}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],
        "updates":updates(&[
            new_message(api_message(user.clone(), 6, 201, "other", 0, &[]), 19),
            assigned(5, 11),
            new_message(api_message(peer_user(3000), 5, 202, "elsewhere", 0, &[]), 20),
            new_message(api_message(user.clone(), 5, 203, "mine", 1 << 13, &[]), 21),
        ])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":updates(&[])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":4}],"updates":updates(&[])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],"updates":updates(&[assigned(5, 11)])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":4}],
            "updates":updates(&[assigned(5, 11), t(0x39a51dfb, &[api_message(user.clone(), 5, 300, "later", 0, &[])])])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"processing":true}],"updates":reply(11, 5, 200)}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_message(processing_message(user.clone(), 5), 20)])}),
        json!({"peer":USER,"filled":true,"messages":[{"id":1,"unique":11,"ns":4,"schedule":300}],
            "updates":updates(&[assigned(5, 11), t(0x39a51dfb, &[api_message(user.clone(), 5, 300, "later", 0, &[])])])}),
        json!({"peer":USER,"filled":true,"cache":"file","messages":[{"id":1,"unique":11,"media":document_media(40, &[])}],
            "updates":updates(&[assigned(5, 11), new_message(message_with_media(user.clone(), 5, 200, sticker(50)), 20)])}),
        json!({"peer":USER,"filled":true,"cache":"image","messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_message(message_with_media(user.clone(), 5, 200, photo_media(51)), 20)])}),
        json!({"peer":USER,"filled":true,"cache":"image","messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_message(message_with_media(user.clone(), 5, 200, geo_media()), 20)])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_message(message_with_media(user.clone(), 5, 200, gif(52, false)), 20)])}),
        json!({"peer":USER,"filled":true,"messages":[local(1, 11)],
            "updates":updates(&[assigned(5, 11), new_message(message_with_media(user.clone(), 5, 200, gif(53, true)), 20)])}),
        json!({"peer":USER,"filled":true,"packs":[1,2,3],"messages":[{"id":1,"unique":11,"bubble":[3,9,2]}],"updates":reply(11, 5, 200)}),
    ]
}

fn channel_cases() -> Vec<Value> {
    let answer = updates(&[
        assigned(5, 11),
        new_channel_message(api_message(peer_channel(70), 5, 200, "server", 0, &[]), 30),
    ]);
    [
        (1 << 22, 30, false),
        (1 << 22, -1, false),
        (0, 30, false),
        (1 << 22 | 1, 30, false),
        (1 << 22, 30, true),
    ]
    .into_iter()
    .map(|(flags, slow, incoming)| {
        let mut message = json!({"id":1,"unique":11,"thread":2,"ts":150,"stale":true});
        if incoming {
            message["incoming"] = json!(true);
        }
        json!({"peer":CHANNEL,"filled":true,"history":[2],"channelPts":29,"chats":[supergroup(flags)],"slowMode":slow,"messages":[message],"updates":answer})
    })
    .collect()
}

fn group_cases() -> Vec<Value> {
    let user = peer_user(USER);
    let answer = |extra: u32| {
        updates(&[
            assigned(7, 12),
            assigned(6, 11),
            new_message(api_message(user.clone(), 6, 200, "first", extra, &[]), 20),
            new_message(api_message(user.clone(), 7, 200, "second", extra, &[]), 21),
        ])
    };
    let grouped = |key: i64, id: u32, media: B| {
        tf(
            0xf901a47e,
            2 | (1 << 9) | (1 << 17),
            &[
                i(0),
                i(id),
                peer_user(USER),
                i(200),
                s("server"),
                media,
                l(key),
            ],
        )
    };
    let album = updates(&[
        assigned(6, 11),
        assigned(7, 12),
        new_message(grouped(900, 6, sticker(61)), 20),
        new_message(grouped(900, 7, gif(62, false)), 21),
    ]);
    let two = json!([local(2, 11), local(1, 12)]);
    vec![
        json!({"peer":USER,"grouped":true,"filled":true,"messages":two,"updates":answer(0)}),
        json!({"peer":USER,"grouped":true,"messages":two,"updates":answer(0)}),
        json!({"peer":USER,"grouped":true,"filled":true,"messages":[{"id":1,"unique":11,"schedule":200},{"id":2,"unique":12,"schedule":200}],"updates":answer(0)}),
        json!({"peer":USER,"grouped":true,"filled":true,"packs":[1,2,3],
            "messages":[{"id":1,"unique":11,"group":5,"media":sticker(63),"bubble":[2]},{"id":2,"unique":12,"group":5,"media":gif(64, false),"bubble":[2,3]}],
            "updates":album}),
        json!({"peer":USER,"grouped":true,"filled":true,"messages":[{"id":1,"unique":11,"media":gif(65, true),"forwarded":true},{"id":2,"unique":99,"media":gif(66, false)}],"updates":answer(0)}),
        json!({"peer":USER,"grouped":true,"filled":true,"messages":[{"id":1,"unique":11,"ns":6,"quick":"q"},{"id":2,"unique":12,"ns":6,"quick":"q"}],"updates":updates(&[
            assigned(6, 11),
            assigned(7, 12),
            t(0x3e050d0f, &[api_message(user.clone(), 6, 200, "first", 1 << 30, &[i(8)])]),
            t(0x3e050d0f, &[api_message(user.clone(), 7, 200, "second", 1 << 30, &[i(8)])]),
        ])}),
        json!({"peer":USER,"grouped":true,"filled":true,"messages":two,"updates":updates(&[
            assigned(6, 11),
            assigned(7, 12),
            t(0x39a51dfb, &[processing_message(user.clone(), 6)]),
            t(0x39a51dfb, &[processing_message(user.clone(), 7)]),
        ])}),
        json!({"peer":USER,"grouped":true,"empty":true,"messages":[local(1, 11)],"updates":updates(&[])}),
    ]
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
fn short_sent_answers_rewrite_the_local_copy() {
    observe(
        short_cases(),
        vec![
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=2000000000 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","ChannelMessageStateVersionAttribute(pts=1)","TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..2,type=Bold)])","AutoremoveTimeoutMessageAttribute(timeout=60,countdownBeginTime=2000000000,automaticTimestampBasedAttribute=(0,2000000060))","TelegramMediaMap"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=1024 thread=4 forward=3:sig local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..1,type=Italic)])","ChannelMessageStateVersionAttribute(pts=1)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..1,type=Italic)])"]]}),
            json!({"events":["1:1 silent=false processing=false"],"messages":[["1:1 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","DeferredCloudIdMessageAttribute(id=5,pts=19)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["1:1 silent=false processing=false"],"messages":[["1:1 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","DeferredCloudIdMessageAttribute(id=5,pts=19)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["3:5 silent=false processing=false"],"messages":[["3:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["5:5 silent=false processing=false"],"messages":[["5:5 ts=200 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"gifs":"m5:41","messages":[["0:5 ts=200 flags=0 tags=128 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","TelegramMediaFile m5:41"]]}),
        ],
    );
}

#[test]
fn full_answers_take_the_server_message_and_record_sent_media() {
    observe(
        full_cases(),
        vec![
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 server","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["0:5 silent=true processing=false"],"messages":[["0:5 ts=203 flags=0 tags=0 mine","TextEntitiesMessageAttribute()","NotificationInfoMessageAttribute(flags=1)"]]}),
            json!({"events":["1:1 silent=false processing=false"],"messages":[["1:1 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["4:1 silent=false processing=false"],"messages":[["4:1 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=300 flags=0 tags=0 later","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 server","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["3:5 silent=false processing=true"],"messages":[["3:5 ts=900 flags=0 tags=0 video","PendingProcessingMessageAttribute(approximateCompletionTime=900)","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["3:5 silent=false processing=false"],"messages":[["3:5 ts=300 flags=0 tags=0 later","TextEntitiesMessageAttribute()"]]}),
            json!({"cached":"m5:50","events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 server","TextEntitiesMessageAttribute()","TelegramMediaFile m5:50"]],"stickers":"m5:50"}),
            json!({"cached":"m0:51","events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=257 server","TextEntitiesMessageAttribute()","TelegramMediaImage m0:51"]]}),
            json!({"cached":"-","events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 server","TelegramMediaMap"]]}),
            json!({"events":["0:5 silent=false processing=false"],"gifs":"m5:52","messages":[["0:5 ts=200 flags=0 tags=128 server","TextEntitiesMessageAttribute()","TelegramMediaFile m5:52"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=128 server","TextEntitiesMessageAttribute()","TelegramMediaFile m5:53"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 server","TextEntitiesMessageAttribute()"]],"packs":"3 2 1"}),
        ],
    );
}

#[test]
fn channel_sends_record_pts_and_start_slow_mode() {
    observe(
        channel_cases(),
        vec![
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 thread=2 server","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"180"}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 thread=2 server","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"-"}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 thread=2 server","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"-"}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 thread=2 server","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"-"}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 thread=2 server","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"-"}),
        ],
    );
}

#[test]
fn albums_are_applied_in_server_order() {
    observe(
        group_cases(),
        vec![
            json!({"events":["0:6 silent=false processing=false","0:7 silent=false processing=false"],"messages":[["0:6 ts=200 flags=0 tags=0 first","TextEntitiesMessageAttribute()"],["0:7 ts=200 flags=0 tags=0 second","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["0:6 silent=false processing=false","0:7 silent=false processing=false"],"messages":[["1:1 ts=200 flags=0 tags=0 second","TextEntitiesMessageAttribute()","DeferredCloudIdMessageAttribute(id=7,pts=19)"],["1:2 ts=200 flags=0 tags=0 first","TextEntitiesMessageAttribute()","DeferredCloudIdMessageAttribute(id=6,pts=19)"]]}),
            json!({"events":["3:6 silent=false processing=false","3:7 silent=false processing=false"],"messages":[["3:6 ts=200 flags=0 tags=0 first","TextEntitiesMessageAttribute()"],["3:7 ts=200 flags=0 tags=0 second","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["0:6 silent=false processing=false","0:7 silent=false processing=false"],"gifs":"m5:64","messages":[["0:6 ts=200 flags=0 tags=0 group=900 server","TextEntitiesMessageAttribute()","TelegramMediaFile m5:61"],["0:7 ts=200 flags=0 tags=128 group=900 server","TextEntitiesMessageAttribute()","TelegramMediaFile m5:62"]],"packs":"2 3 1","stickers":"m5:63"}),
            json!({"events":["0:6 silent=false processing=false"],"messages":[["0:6 ts=200 flags=0 tags=0 forward=3:sig first","TextEntitiesMessageAttribute()"],["1:2 ts=50 flags=32 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=99,flags=0)","TelegramMediaFile m5:66"]]}),
            json!({"events":["5:6 silent=false processing=false","5:7 silent=false processing=false"],"messages":[["5:6 ts=200 flags=0 tags=0 first","TextEntitiesMessageAttribute()"],["5:7 ts=200 flags=0 tags=0 second","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["3:6 silent=false processing=true","3:7 silent=false processing=true"],"messages":[["3:6 ts=900 flags=0 tags=0 video","PendingProcessingMessageAttribute(approximateCompletionTime=900)","TextEntitiesMessageAttribute()"],["3:7 ts=900 flags=0 tags=0 video","PendingProcessingMessageAttribute(approximateCompletionTime=900)","TextEntitiesMessageAttribute()"]]}),
            json!({"events":[],"messages":[["1:1 ts=50 flags=32 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
        ],
    );
}

#[test]
fn service_scheduled_forum_and_rich_answers() {
    observe(
        edge_cases(),
        vec![
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=400 flags=0 tags=0 ","TelegramMediaAction"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=2 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","NonPremiumMessageAttribute()","MediaSpoilerMessageAttribute()","TelegramMediaFile m5:70"]]}),
            json!({"events":["3:5 silent=false processing=false"],"messages":[["3:5 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["5:5 silent=false processing=false"],"messages":[["5:5 ts=200 flags=0 tags=0 thread=8 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=50 flags=0 tags=0 local","OutgoingMessageInfoAttribute(uniqueId=11,flags=0)","AutoremoveTimeoutMessageAttribute(timeout=1)","ChannelMessageStateVersionAttribute(pts=33)"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 ","TextEntitiesMessageAttribute()","RichTextMessageAttribute(instantPage=InstantPage(blocks=[paragraph(plain('sent'))],isComplete=true,url=''))"]]}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 post","TextEntitiesMessageAttribute()","ChannelMessageStateVersionAttribute(pts=30)"]],"slowModeUntil":"-"}),
            json!({"events":["0:5 silent=false processing=false"],"messages":[["0:5 ts=200 flags=0 tags=0 topic","TextEntitiesMessageAttribute()"]]}),
            json!({"events":["0:6 silent=true processing=false"],"messages":[["0:6 ts=200 flags=0 tags=0 quiet","TextEntitiesMessageAttribute()","NotificationInfoMessageAttribute(flags=1)"]]}),
        ],
    );
}
