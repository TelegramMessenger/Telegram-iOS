use serde_json::{json, Value};

type Bytes = Vec<u8>;

const MEDIA: &str = "messages.sendMedia";
const TEXT: &str = "messages.sendMessage";
const INLINE: &str = "messages.sendInlineBotResult";
const SCREENSHOT: &str = "messages.sendScreenshotNotification";
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 4;
const QUICK: i32 = 6;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn tl(bytes: &[u8]) -> Bytes {
    assert!(bytes.len() < 254);
    let mut data = vec![bytes.len() as u8];
    data.extend_from_slice(bytes);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn string(value: &str) -> Bytes {
    tl(value.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn user(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn channel(id: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(id + 2000)])
}
fn own() -> Bytes {
    words(&[0x7da07ec9])
}
fn input_photo(id: i64) -> Bytes {
    join(&[
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        tl(&[1, 2]),
    ])
}
fn bold() -> Bytes {
    vector(&[words(&[0xbd610bc9, 0, 2])])
}
fn chat(id: i64) -> Value {
    json!({ "channel": id })
}
fn mid(peer: &Value, namespace: i32, id: i32) -> Value {
    json!([peer, namespace, id])
}
fn row(id: Value, random: i64, text: &str, attributes: Value) -> Value {
    json!({"id":id,"random":random,"text":text,"attributes":attributes})
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn photo(value: Value, id: i64) -> Value {
    with(value, "media", json!([{"kind":"photo","id":id}]))
}
fn shot(value: Value) -> Value {
    with(value, "media", json!([{"kind":"screenshot"}]))
}
fn reply(message: Value) -> Value {
    json!({"kind":"reply","message":message})
}
fn send(rows: &[Value]) -> Vec<Value> {
    rows.iter()
        .flat_map(|row| {
            [
                json!({"op":"store","rows":[row]}),
                json!({"op":"waitRow","id":row["id"],"flags":2}),
            ]
        })
        .collect()
}
fn run(mut input: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    super::require_linked_backend();
    input["actions"] = json!(actions);
    input["record"] = json!(methods);
    crate::common::batch("linked-pendmore_media", &[input]).remove(0)
}
fn errors(method: &str, count: usize) -> Value {
    json!({ (method): vec!["MESSAGE_ID_INVALID"; count] })
}
fn rows(ids: &[&Value]) -> Value {
    json!({"op":"rows","ids":ids})
}
fn monoforum() -> Value {
    json!([
        {"id":1600,"flags":["monoforum"],"linked":chat(1601)},
        {"id":1601,"flags":["creator","manageDirect"]}
    ])
}
fn failed(id: &Value, text: &str, date: i32, attributes: &[&str], media: &[&str]) -> Value {
    let mut all = vec!["OutgoingMessageInfo"];
    all.extend_from_slice(attributes);
    json!({"id":id,"flags":2,"text":text,"date":date,"attributes":all,"media":media,
        "error":"MESSAGE_ID_INVALID","acknowledged":false})
}
fn assert_requests(result: &Value, method: &str, expected: &[Bytes]) {
    let actual: Vec<Bytes> = serde_json::from_value(result["requests"][method].clone()).unwrap();
    assert_eq!(actual, expected, "{method}");
}

#[test]
fn a_forum_thread_photo_carries_every_send_option_and_keeps_them_after_failing() {
    let forum = chat(1500);
    let id = mid(&forum, SCHEDULED, 11);
    let mut message = photo(
        row(
            id.clone(),
            811,
            "cap",
            json!([
                reply(mid(&forum, CLOUD, 40)),
                {"kind":"muted"},
                {"kind":"schedule","time":2000000000,"repeat":86400},
                {"kind":"sendAs","peer":1000},
                {"kind":"effect","id":901},
                {"kind":"paid","value":5},
                {"kind":"suggested","time":2000000100,"amount":30},
                {"kind":"entities"},
                {"kind":"invert"}
            ]),
        ),
        201,
    );
    message["thread"] = json!(40);
    message["bubbleUp"] = json!(true);
    let mut actions = send(&[message]);
    actions.push(rows(&[&id]));
    let result = run(
        json!({"users":[1000],"channels":[{"id":1500,"flags":["forum"]}],"replies":errors(MEDIA, 1)}),
        actions,
        &[MEDIA],
    );

    assert_requests(
        &result,
        MEDIA,
        &[join(&[
            words(&[0x57af76ca, 0x0165a4a9]),
            channel(1500),
            words(&[0x75c1ad70, 1, 40, 40]),
            input_photo(201),
            string("cap"),
            long(811),
            bold(),
            words(&[2000000000, 86400]),
            own(),
            long(901),
            long(5),
            words(&[0x0e8e37e5, 9, 0xbbb6b4a3]),
            long(30),
            words(&[7, 2000000100]),
        ])],
    );
    let mut expected = failed(
        &id,
        "cap",
        7011,
        &[
            "Reply",
            "NotificationInfo",
            "OutgoingScheduleInfo",
            "SendAs",
            "Effect",
            "PaidStars",
            "SuggestedPost",
            "TextEntities",
            "InvertMedia",
        ],
        &["Image"],
    );
    expected["thread"] = json!(40);
    expected["reply"] = mid(&forum, CLOUD, 40);
    assert_eq!(result["trace"], json!([[expected]]));
}

#[test]
fn photo_replies_quote_another_chat_and_mark_poll_options_and_todo_items() {
    let peer = json!(1301);
    let quoted =
        json!({"kind":"reply","message":[1302, CLOUD, 15],"quote":"quoted","option":[6,7]});
    let todo = json!({"kind":"reply","message":mid(&peer, CLOUD, 16),"todo":17});
    let first = photo(
        row(
            mid(&peer, LOCAL, 21),
            821,
            "one",
            json!([quoted, {"kind":"preview","leading":true}]),
        ),
        202,
    );
    let second = photo(
        row(
            mid(&peer, LOCAL, 22),
            822,
            "",
            json!([todo, {"kind":"preview","leading":false}]),
        ),
        203,
    );
    let result = run(
        json!({"users":[1000,1301,1302],"replies":errors(MEDIA, 2)}),
        send(&[first, second]),
        &[MEDIA],
    );

    assert_requests(
        &result,
        MEDIA,
        &[
            join(&[
                words(&[0x57af76ca, 0x10081]),
                user(1301),
                words(&[0x75c1ad70, 0x9e, 15]),
                user(1302),
                string("quoted"),
                vector(&[words(&[0x826f8b60, 0, 1])]),
                words(&[2]),
                tl(&[6, 7]),
                input_photo(202),
                string("one"),
                long(821),
            ]),
            join(&[
                words(&[0x57af76ca, 0x81]),
                user(1301),
                words(&[0x75c1ad70, 0x40, 16, 17]),
                input_photo(203),
                string(""),
                long(822),
            ]),
        ],
    );
}

#[test]
fn monoforum_topic_sends_address_the_topic_peer_with_and_without_a_reply() {
    let forum = chat(1600);
    let topic = |value: Value| with(value, "thread", json!(1302));
    let target = mid(&forum, CLOUD, 30);
    let photo_reply = topic(photo(
        row(
            mid(&forum, LOCAL, 31),
            831,
            "a",
            json!([reply(target.clone())]),
        ),
        204,
    ));
    let photo_plain = topic(photo(row(mid(&forum, LOCAL, 32), 832, "b", json!([])), 205));
    let text_reply = topic(row(
        mid(&forum, LOCAL, 33),
        833,
        "c",
        json!([reply(target.clone()), {"kind":"invert"}]),
    ));
    let text_plain = topic(row(
        mid(&forum, LOCAL, 34),
        834,
        "d",
        json!([{"kind":"preview","leading":true}]),
    ));
    let result = run(
        json!({"users":[1000,1302],"channels":monoforum(),
            "replies":{(MEDIA):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"],(TEXT):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"]}}),
        send(&[photo_reply, photo_plain, text_reply, text_plain]),
        &[MEDIA, TEXT],
    );

    let with_reply = join(&[words(&[0x75c1ad70, 0x20, 30]), user(1302)]);
    let without_reply = join(&[words(&[0x69d66c45]), user(1302)]);
    assert_requests(
        &result,
        MEDIA,
        &[
            join(&[
                words(&[0x57af76ca, 0x81]),
                channel(1600),
                with_reply.clone(),
                input_photo(204),
                string("a"),
                long(831),
            ]),
            join(&[
                words(&[0x57af76ca, 0x81]),
                channel(1600),
                without_reply.clone(),
                input_photo(205),
                string("b"),
                long(832),
            ]),
        ],
    );
    assert_requests(
        &result,
        TEXT,
        &[
            join(&[
                words(&[0xfef48f62, 0x10081]),
                channel(1600),
                with_reply,
                string("c"),
                long(833),
            ]),
            join(&[
                words(&[0xfef48f62, 0x10081]),
                channel(1600),
                without_reply,
                string("d"),
                long(834),
            ]),
        ],
    );
}

#[test]
fn story_replies_and_quick_reply_shortcuts_are_addressed_by_thread_or_name() {
    let peer = json!(1301);
    let story = json!({"kind":"story","peer":1302,"id":60});
    let missing = json!({"kind":"story","peer":1399,"id":61});
    let named = json!({"kind":"quickReply","shortcut":"hi"});
    let photo_named = photo(
        row(
            mid(&peer, QUICK, 41),
            841,
            "a",
            json!([story.clone(), named.clone()]),
        ),
        206,
    );
    let mut photo_numbered = photo(
        row(
            mid(&peer, QUICK, 42),
            842,
            "b",
            json!([named.clone(), missing.clone()]),
        ),
        207,
    );
    photo_numbered["thread"] = json!(77);
    let mut text_numbered = row(
        mid(&peer, QUICK, 43),
        843,
        "c",
        json!([story, named.clone()]),
    );
    text_numbered["thread"] = json!(78);
    let text_named = row(mid(&peer, QUICK, 44), 844, "d", json!([named, missing]));
    let result = run(
        json!({"users":[1000,1301,1302],
            "replies":{(MEDIA):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"],(TEXT):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"]}}),
        send(&[photo_named, photo_numbered, text_numbered, text_named]),
        &[MEDIA, TEXT],
    );

    let story_reply = join(&[words(&[0x5881323a]), user(1302), words(&[60])]);
    let by_name = join(&[words(&[0x24596d41]), string("hi")]);
    assert_requests(
        &result,
        MEDIA,
        &[
            join(&[
                words(&[0x57af76ca, 0x20081]),
                user(1301),
                story_reply.clone(),
                input_photo(206),
                string("a"),
                long(841),
                by_name.clone(),
            ]),
            join(&[
                words(&[0x57af76ca, 0x20080]),
                user(1301),
                input_photo(207),
                string("b"),
                long(842),
                words(&[0x01190cf1, 77]),
            ]),
        ],
    );
    assert_requests(
        &result,
        TEXT,
        &[
            join(&[
                words(&[0xfef48f62, 0x20081]),
                user(1301),
                story_reply,
                string("c"),
                long(843),
                words(&[0x01190cf1, 78]),
            ]),
            join(&[
                words(&[0xfef48f62, 0x20080]),
                user(1301),
                string("d"),
                long(844),
                by_name,
            ]),
        ],
    );
}

#[test]
fn inline_results_reply_to_messages_topics_and_quick_reply_shortcuts() {
    let peer = json!(1301);
    let forum = chat(1600);
    let inline = |id: &str| json!({"kind":"inline","query":950,"id":id,"hideVia":false});
    let target = mid(&peer, CLOUD, 50);
    let quoted = row(
        mid(&peer, LOCAL, 51),
        851,
        "",
        json!([
            inline("a"),
            {"kind":"reply","message":[1302, CLOUD, 15],"quote":"q","todo":3},
            {"kind":"paid","value":4},
            {"kind":"muted"}
        ]),
    );
    let polled = row(
        mid(&peer, QUICK, 52),
        852,
        "",
        json!([inline("b"), {"kind":"reply","message":target,"option":[9]}, {"kind":"quickReply","shortcut":"go"}]),
    );
    let mut topic = row(mid(&forum, LOCAL, 53), 853, "", json!([inline("c")]));
    topic["thread"] = json!(1302);
    let mut numbered = row(
        mid(&peer, QUICK, 54),
        854,
        "",
        json!([inline("d"), {"kind":"quickReply","shortcut":"go"}]),
    );
    numbered["thread"] = json!(79);
    let mut topic_reply = row(
        mid(&forum, LOCAL, 55),
        855,
        "",
        json!([inline("e"), reply(mid(&forum, CLOUD, 30))]),
    );
    topic_reply["thread"] = json!(1302);
    let result = run(
        json!({"users":[1000,1301,1302],"channels":monoforum(),"replies":errors(INLINE, 5)}),
        send(&[quoted, polled, topic, numbered, topic_reply]),
        &[INLINE],
    );

    let call = |flags: u32, peer: Bytes, reply: Bytes, random: i64, id: &str, tail: &[Bytes]| {
        join(&[
            words(&[0xc0cf7646, flags]),
            peer,
            reply,
            long(random),
            long(950),
            string(id),
            tail.concat(),
        ])
    };
    assert_requests(
        &result,
        INLINE,
        &[
            call(
                0x2000a1,
                user(1301),
                join(&[
                    words(&[0x75c1ad70, 0x5e, 15]),
                    user(1302),
                    string("q"),
                    vector(&[words(&[0x826f8b60, 0, 1])]),
                    words(&[2, 3]),
                ]),
                851,
                "a",
                &[long(4)],
            ),
            call(
                0x20081,
                user(1301),
                join(&[words(&[0x75c1ad70, 0x80, 50]), tl(&[9])]),
                852,
                "b",
                &[words(&[0x24596d41]), string("go")],
            ),
            call(
                0x81,
                channel(1600),
                join(&[words(&[0x69d66c45]), user(1302)]),
                853,
                "c",
                &[],
            ),
            call(
                0x20080,
                user(1301),
                Vec::new(),
                854,
                "d",
                &[words(&[0x01190cf1, 79])],
            ),
            call(
                0x81,
                channel(1600),
                join(&[words(&[0x75c1ad70, 0x20, 30]), user(1302)]),
                855,
                "e",
                &[],
            ),
        ],
    );
}

#[test]
fn screenshot_notices_point_at_the_reply_or_at_no_message() {
    let peer = json!(1301);
    let forum = chat(1600);
    let replying = shot(row(
        mid(&peer, LOCAL, 61),
        861,
        "",
        json!([reply(mid(&peer, CLOUD, 50))]),
    ));
    let plain = shot(row(
        mid(&peer, LOCAL, 62),
        862,
        "",
        json!([
            {"kind":"forward","message":[1302, CLOUD, 7]},
            {"kind":"videoTimestamp","time":3}
        ]),
    ));
    let mut topic = shot(row(mid(&forum, LOCAL, 63), 863, "", json!([])));
    topic["thread"] = json!(1302);
    let result = run(
        json!({"users":[1000,1301,1302],"channels":monoforum(),"replies":errors(SCREENSHOT, 3)}),
        send(&[replying, plain, topic]),
        &[SCREENSHOT],
    );

    let call = |peer: Bytes, reply: Bytes, random: i64| {
        join(&[words(&[0xa1405817]), peer, reply, long(random)])
    };
    assert_requests(
        &result,
        SCREENSHOT,
        &[
            call(user(1301), words(&[0x75c1ad70, 0, 50]), 861),
            call(user(1301), words(&[0x75c1ad70, 0, 0]), 862),
            call(channel(1600), words(&[0x75c1ad70, 0, 0]), 863),
        ],
    );
}

#[test]
fn text_sends_mark_sticker_promotion_and_suggested_terms_and_topic_inline_replies() {
    let peer = json!(1301);
    let forum = chat(1500);
    let mut promoted = row(
        mid(&peer, LOCAL, 71),
        871,
        "e",
        json!([{"kind":"suggested","time":2000000200}]),
    );
    promoted["bubbleUp"] = json!(true);
    let mut topic = row(
        mid(&forum, LOCAL, 72),
        872,
        "",
        json!([{"kind":"inline","query":950,"id":"t","hideVia":true}, reply(mid(&forum, CLOUD, 40))]),
    );
    topic["thread"] = json!(40);
    let result = run(
        json!({"users":[1000,1301],"channels":[{"id":1500,"flags":["forum"]}],
            "replies":{(TEXT):["MESSAGE_ID_INVALID"],(INLINE):["MESSAGE_ID_INVALID"]}}),
        send(&[promoted, topic]),
        &[TEXT, INLINE],
    );

    assert_requests(
        &result,
        TEXT,
        &[join(&[
            words(&[0xfef48f62, 0x408080]),
            user(1301),
            string("e"),
            long(871),
            words(&[0x0e8e37e5, 1, 2000000200]),
        ])],
    );
    assert_requests(
        &result,
        INLINE,
        &[join(&[
            words(&[0xc0cf7646, 0x881]),
            channel(1500),
            words(&[0x75c1ad70, 1, 40, 40]),
            long(872),
            long(950),
            string("t"),
        ])],
    );
}

#[test]
fn a_message_to_a_peer_that_is_not_stored_fails_as_internal_without_a_request() {
    let id = mid(&json!(1399), LOCAL, 73);
    let mut actions = send(&[row(id.clone(), 873, "nobody", json!([]))]);
    actions.push(rows(&[&id]));
    let result = run(json!({"users":[1000],"replies":{}}), actions, &[TEXT]);

    assert_requests(&result, TEXT, &[]);
    assert_eq!(
        result["trace"],
        json!([[{"id":id,"flags":2,"text":"nobody","date":7073,"attributes":["OutgoingMessageInfo"],
            "media":[],"error":"internal","acknowledged":false}]])
    );
}
