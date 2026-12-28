use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TEXT: &str = "messages.sendMessage";
const CREATE: &str = "messages.createForumTopic";
const TOPICS: &str = "messages.getForumTopicsByID";
const PEER: i64 = 1301;
const CHANNEL: i64 = 1500;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 4;
const NEW_TOPIC: i64 = 2147483646;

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
fn channel() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(CHANNEL), long(CHANNEL + 2000)])
}
fn run(mut input: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    super::require_linked_backend();
    input["actions"] = json!(actions);
    input["record"] = json!(methods);
    crate::common::batch("linked-pendmore_events", &[input]).remove(0)
}
fn mid(peer: &Value, namespace: i32, id: i32) -> Value {
    json!([peer, namespace, id])
}
fn row(id: Value, random: i64, text: &str) -> Value {
    json!({"id":id,"random":random,"text":text,"attributes":[]})
}
fn watch(name: &str, event: &str, peer: &Value, scheduled: bool) -> Value {
    json!({"op":"watch","name":name,"event":event,"peer":peer,"scheduled":scheduled})
}
fn unwatch(name: &str) -> Value {
    json!({"op":"unwatch","name":name})
}
fn sync() -> Value {
    json!({"op":"sync"})
}
fn journal(name: &str) -> Value {
    json!({"op":"journal","name":name})
}
fn send(value: Value) -> [Value; 2] {
    let id = value["id"].clone();
    [
        json!({"op":"store","rows":[value]}),
        json!({"op":"waitRow","id":id,"flags":2}),
    ]
}

#[test]
fn failure_reasons_map_known_codes_and_split_scheduled_sends() {
    let peer = json!(PEER);
    let codes = [
        "BALANCE_TOO_LOW",
        "PEER_FLOOD",
        "MESSAGE_ID_INVALID",
        "SENDING_TOO_FAST",
        "USER_BANNED_IN_CHANNEL",
        "CHAT_SEND_PHOTOS_FORBIDDEN",
        "SLOWMODE_WAIT_5",
        "VOICE_MESSAGES_FORBIDDEN",
        "PRIVACY_PREMIUM_REQUIRED",
    ];
    let mut replies: Vec<&str> = codes.to_vec();
    replies.extend(["SCHEDULE_TOO_MUCH", "PEER_FLOOD_7", "SLOWMODE_WAIT_9"]);
    let mut actions = vec![
        watch("reasons", "reasons", &peer, false),
        watch("errors", "errors", &peer, false),
        watch("later", "reasons", &peer, true),
    ];
    for index in 0..codes.len() as i32 {
        actions.extend(send(row(
            mid(&peer, LOCAL, 20 + index),
            800 + index as i64,
            "x",
        )));
    }
    let mut scheduled = row(mid(&peer, SCHEDULED, 40), 840, "x");
    scheduled["attributes"] = json!([{"kind":"schedule","time":2000000000}]);
    actions.extend(send(scheduled));
    actions.extend([
        journal("reasons"),
        journal("errors"),
        journal("later"),
        unwatch("reasons"),
        sync(),
    ]);
    actions.extend(send(row(mid(&peer, LOCAL, 41), 841, "x")));
    actions.extend([
        journal("errors"),
        journal("reasons"),
        unwatch("errors"),
        unwatch("later"),
        sync(),
        watch("again", "errors", &peer, false),
    ]);
    actions.extend(send(row(mid(&peer, LOCAL, 42), 842, "x")));
    actions.push(journal("again"));
    let result = run(
        json!({"users":[1000,PEER],"replies":{(TEXT):replies}}),
        actions,
        &[],
    );

    let reasons = json!([
        "starsBalanceTooLow",
        "flood",
        "sendingTooFast",
        "publicBan",
        "mediaRestricted",
        "slowmodeActive",
        "voiceMessagesForbidden",
        "nonPremiumMessagesForbidden"
    ]);
    let mut after = codes.to_vec();
    after.push("PEER_FLOOD_7");
    assert_eq!(
        result["trace"],
        json!([
            reasons,
            codes,
            ["tooMuchScheduled"],
            after,
            reasons,
            ["SLOWMODE_WAIT_9"]
        ])
    );
}

#[test]
fn two_delivery_watchers_see_each_delivery_until_they_leave() {
    let peer = json!(PEER);
    let server = |id: i32, random: i64| {
        let message = join(&[
            words(&[0xf901a47e, 0x102, 0, id as u32, 0x59511722]),
            long(1000),
            words(&[0x59511722]),
            long(PEER),
            words(&[7300]),
            string("ok"),
        ]);
        json!(join(&[
            words(&[0x74ae4240]),
            vector(&[
                join(&[words(&[0x4e90bfd6, id as u32]), long(random)]),
                join(&[words(&[0x1f2b0afd]), message, words(&[id as u32, 1])]),
            ]),
            vector(&[]),
            vector(&[]),
            words(&[7300, 0]),
        ]))
    };
    let deliver = |local: i32, remote: i32, random: i64| {
        vec![
            json!({"op":"close","peer":PEER,"namespace":0,"last":remote}),
            json!({"op":"store","rows":[row(mid(&peer, LOCAL, local), random, "ok")]}),
            json!({"op":"waitGone","id":mid(&peer, LOCAL, local)}),
        ]
    };
    let events = |name: &str, count: i32| json!({"op":"events","name":name,"count":count});
    let mut actions = vec![
        watch("first", "delivery", &peer, false),
        watch("second", "delivery", &peer, false),
    ];
    actions.extend(deliver(11, 90, 911));
    actions.extend([
        events("first", 1),
        events("second", 1),
        unwatch("first"),
        sync(),
    ]);
    actions.extend(deliver(12, 91, 912));
    actions.extend([events("second", 2), journal("first")]);
    let result = run(
        json!({"users":[1000,PEER],"replies":{(TEXT):[server(90, 911), server(91, 912)]}}),
        actions,
        &[],
    );

    let delivered = |id: i32| json!([[mid(&peer, 0, id), false, false]]);
    assert_eq!(
        result["trace"],
        json!([
            [delivered(90)],
            [delivered(90)],
            [delivered(90), delivered(91)],
            [delivered(90)]
        ])
    );
}

fn topic_created(topic: i32, title: &str) -> Value {
    let message = join(&[
        words(&[0x7a800e0a, 0x100, topic as u32, 0x59511722]),
        long(1000),
        words(&[0xa2a5371e]),
        long(CHANNEL),
        words(&[7300, 0x0d999256, 0]),
        string(title),
        words(&[0]),
    ]);
    json!(join(&[
        words(&[0x74ae4240]),
        vector(&[join(&[words(&[0x62ba04d9]), message, words(&[1, 1]),])]),
        vector(&[]),
        vector(&[]),
        words(&[7300, 0]),
    ]))
}

#[test]
fn a_send_to_a_new_topic_creates_it_announces_the_move_and_replies_to_its_root() {
    let forum = json!({ "channel": CHANNEL });
    let mut long_title = row(mid(&forum, LOCAL, 11), 911, "A rather long topic opening");
    long_title["thread"] = json!(NEW_TOPIC);
    let mut untitled = row(mid(&forum, LOCAL, 12), 912, "");
    untitled["thread"] = json!(NEW_TOPIC);
    let mut actions = vec![
        watch("topic", "topic", &forum, false),
        watch("other", "topic", &forum, false),
    ];
    actions.extend(send(long_title));
    actions.extend([
        json!({"op":"events","name":"topic","count":2}),
        unwatch("other"),
        sync(),
    ]);
    actions.extend(send(untitled));
    actions.extend([
        json!({"op":"events","name":"topic","count":4}),
        journal("other"),
        json!({"op":"rows","ids":[mid(&forum, LOCAL, 11), mid(&forum, LOCAL, 12)]}),
    ]);
    let result = run(
        json!({"users":[1000],"channels":[{"id":CHANNEL,"flags":["forum"]}],"replies":{
            (CREATE):[topic_created(600, "A rather long to"), topic_created(601, "New Thread")],
            (TOPICS):["CHANNEL_INVALID","CHANNEL_INVALID"],
            (TEXT):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"]
        }}),
        actions,
        &[CREATE, TEXT],
    );

    let creations: Vec<Bytes> = serde_json::from_value(result["requests"][CREATE].clone()).unwrap();
    let creation = |title: &str| {
        join(&[
            words(&[0x2f98c3d5, 0x11]),
            channel(),
            string(title),
            words(&[0]),
        ])
    };
    let without_random: Vec<Bytes> = creations
        .iter()
        .map(|bytes| bytes[..bytes.len() - 8].to_vec())
        .collect();
    assert_eq!(
        without_random,
        vec![creation("A rather long to"), creation("New Thread")]
    );
    let sends: Vec<Bytes> = serde_json::from_value(result["requests"][TEXT].clone()).unwrap();
    let request = |topic: u32, text: &str, random: i64| {
        join(&[
            words(&[0xfef48f62, 0x81]),
            channel(),
            words(&[0x75c1ad70, 1, topic, topic]),
            string(text),
            long(random),
        ])
    };
    assert_eq!(
        sends,
        vec![
            request(600, "A rather long topic opening", 911),
            request(601, "", 912)
        ]
    );

    let moved = |from: &str, topic: i64| json!([from, NEW_TOPIC, topic]);
    let failed = |id: i32, topic: i32, text: &str, date: i32| {
        json!({"id":mid(&forum, LOCAL, id),"flags":2,"text":text,"date":date,"thread":topic,
            "reply":mid(&forum, 0, topic),"attributes":["OutgoingMessageInfo","Reply"],
            "media":[],"error":"MESSAGE_ID_INVALID","acknowledged":false})
    };
    let first = json!([moved("willMove", 600), moved("didMove", 600)]);
    assert_eq!(
        result["trace"],
        json!([
            first,
            [
                moved("willMove", 600),
                moved("didMove", 600),
                moved("willMove", 601),
                moved("didMove", 601)
            ],
            first,
            [
                failed(11, 600, "A rather long topic opening", 7011),
                failed(12, 601, "", 7012)
            ]
        ])
    );
}
