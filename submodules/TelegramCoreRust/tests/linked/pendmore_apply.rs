use serde_json::{json, Value};

type Bytes = Vec<u8>;

const MEDIA: &str = "messages.sendMedia";
const TEXT: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const PEER: i64 = 1301;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED_CLOUD: i32 = 3;
const SCHEDULED: i32 = 4;
const QUICK_CLOUD: i32 = 5;
const QUICK: i32 = 6;
const LATER: i32 = 2000000000;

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
fn peer() -> Bytes {
    join(&[words(&[0xdde8a54c]), long(PEER), long(PEER + 1000)])
}
fn input_photo(id: i64) -> Bytes {
    join(&[
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        tl(&[1, 2]),
    ])
}
struct Server {
    id: i32,
    date: i32,
    text: &'static str,
    flags2: u32,
    group: Option<i64>,
    shortcut: Option<i32>,
}
fn server(id: i32, date: i32, text: &'static str) -> Server {
    Server {
        id,
        date,
        text,
        flags2: 0,
        group: None,
        shortcut: None,
    }
}
fn message(value: &Server) -> Bytes {
    let mut flags = 0x102;
    if value.group.is_some() {
        flags |= 1 << 17;
    }
    if value.shortcut.is_some() {
        flags |= 1 << 30;
    }
    let mut bytes = join(&[
        words(&[0xf901a47e, flags, value.flags2, value.id as u32]),
        words(&[0x59511722]),
        long(1000),
        words(&[0x59511722]),
        long(PEER),
        words(&[value.date as u32]),
        string(value.text),
    ]);
    if let Some(group) = value.group {
        bytes.extend(long(group));
    }
    if let Some(shortcut) = value.shortcut {
        bytes.extend(words(&[shortcut as u32]));
    }
    bytes
}
fn assigned(id: i32, random: i64) -> Bytes {
    join(&[words(&[0x4e90bfd6, id as u32]), long(random)])
}
fn added(value: &Server, pts: u32) -> Bytes {
    join(&[words(&[0x1f2b0afd]), message(value), words(&[pts, 1])])
}
fn scheduled(value: &Server) -> Bytes {
    join(&[words(&[0x39a51dfb]), message(value)])
}
fn quick(value: &Server) -> Bytes {
    join(&[words(&[0x3e050d0f]), message(value)])
}
fn updates(entries: &[Bytes]) -> Value {
    json!(join(&[
        words(&[0x74ae4240]),
        vector(entries),
        vector(&[]),
        vector(&[]),
        words(&[7300, 0]),
    ]))
}
fn mid(namespace: i32, id: i32) -> Value {
    json!([PEER, namespace, id])
}
fn row(id: Value, random: i64, text: &str, attributes: Value) -> Value {
    json!({"id":id,"random":random,"text":text,"attributes":attributes,"correlation":random + 1000})
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn photo(value: Value, id: i64) -> Value {
    with(value, "media", json!([{"kind":"photo","id":id}]))
}
fn store(rows: &[Value]) -> Value {
    json!({"op":"store","rows":rows})
}
fn close(last: i32) -> Value {
    json!({"op":"close","peer":PEER,"namespace":CLOUD,"last":last})
}
fn delivery() -> Value {
    json!({"op":"watch","name":"delivery","event":"delivery","peer":PEER})
}
fn delivered() -> Value {
    json!({"op":"events","name":"delivery","count":1})
}
fn gone(id: &Value) -> Value {
    json!({"op":"waitGone","id":id})
}
fn rows(ids: &[Value]) -> Value {
    json!({"op":"rows","ids":ids})
}
fn correlation(random: i64) -> Value {
    json!({"op":"correlation","id":random + 1000})
}
fn run(mut input: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    super::require_linked_backend();
    input["users"] = json!([1000, PEER]);
    input["actions"] = json!(actions);
    input["record"] = json!(methods);
    crate::common::batch("linked-pendmore_apply", &[input]).remove(0)
}
fn sent(id: &Value, text: &str, date: i32, attributes: &[&str]) -> Value {
    let mut all = attributes.to_vec();
    all.push("TextEntities");
    json!({"id":id,"flags":0,"text":text,"date":date,"attributes":all,"media":[]})
}
fn assert_requests(result: &Value, method: &str, expected: &[Bytes]) {
    let actual: Vec<Bytes> = serde_json::from_value(result["requests"][method].clone()).unwrap();
    assert_eq!(actual, expected, "{method}");
}

#[test]
fn a_scheduled_send_lands_in_the_scheduled_history_and_maps_its_correlation() {
    let local = mid(SCHEDULED, 11);
    let remote = mid(SCHEDULED_CLOUD, 90);
    let answer = server(90, LATER, "later");
    let result = run(
        json!({"replies":{(TEXT):[updates(&[assigned(90, 911), scheduled(&answer)])]}}),
        vec![
            delivery(),
            store(&[row(
                local.clone(),
                911,
                "later",
                json!([{"kind":"schedule","time":LATER}]),
            )]),
            delivered(),
            gone(&local),
            correlation(911),
            rows(&[remote.clone()]),
        ],
        &[TEXT],
    );

    assert_requests(
        &result,
        TEXT,
        &[join(&[
            words(&[0xfef48f62, 0x480]),
            peer(),
            string("later"),
            long(911),
            words(&[LATER as u32]),
        ])],
    );
    assert_eq!(
        result["trace"],
        json!([
            [[[remote, false, false]]],
            remote,
            [sent(&remote, "later", LATER, &[])]
        ])
    );
}

#[test]
fn a_video_still_processing_is_delivered_as_scheduled_and_pending() {
    let local = mid(LOCAL, 12);
    let remote = mid(SCHEDULED_CLOUD, 91);
    let mut answer = server(91, 7300, "video");
    answer.flags2 = 1 << 4;
    let result = run(
        json!({"replies":{(TEXT):[updates(&[assigned(91, 912), added(&answer, 1)])]}}),
        vec![
            delivery(),
            store(&[row(local.clone(), 912, "video", json!([{"kind":"muted"}]))]),
            delivered(),
            gone(&local),
            correlation(912),
            rows(&[remote.clone()]),
        ],
        &[],
    );

    assert_eq!(
        result["trace"],
        json!([
            [[[remote, false, true]]],
            remote,
            [sent(&remote, "video", 7300, &["PendingProcessing"])]
        ])
    );
}

#[test]
fn a_sent_quick_reply_keeps_no_thread_and_records_no_correlation() {
    let local = mid(QUICK, 13);
    let remote = mid(QUICK_CLOUD, 92);
    let mut answer = server(92, 7300, "quick");
    answer.shortcut = Some(500);
    let result = run(
        json!({"replies":{(TEXT):[updates(&[assigned(92, 913), quick(&answer)])]}}),
        vec![
            delivery(),
            store(&[row(
                local.clone(),
                913,
                "quick",
                json!([{"kind":"quickReply","shortcut":"hi"}]),
            )]),
            delivered(),
            gone(&local),
            correlation(913),
            rows(&[remote.clone()]),
        ],
        &[],
    );

    assert_eq!(
        result["trace"],
        json!([
            [[[remote, false, false]]],
            null,
            [sent(&remote, "quick", 7300, &[])]
        ])
    );
}

#[test]
fn a_quick_ack_marks_the_sending_message_before_the_answer_arrives() {
    let local = mid(LOCAL, 14);
    let remote = mid(CLOUD, 93);
    let answer = server(93, 7300, "ack");
    let held = json!({"hold": updates(&[assigned(93, 914), added(&answer, 1)])});
    let result = run(
        json!({"acknowledge":[TEXT],"replies":{(TEXT):[held]}}),
        vec![
            close(93),
            delivery(),
            store(&[row(local.clone(), 914, "ack", json!([]))]),
            json!({"op":"waitAcknowledged","id":local}),
            rows(&[local.clone()]),
            json!({"op":"release"}),
            delivered(),
            gone(&local),
            rows(&[remote.clone()]),
        ],
        &[TEXT],
    );

    assert_requests(
        &result,
        TEXT,
        &[join(&[
            words(&[0xfef48f62, 0x80]),
            peer(),
            string("ack"),
            long(914),
        ])],
    );
    assert_eq!(
        result["trace"],
        json!([
            [{"id":local,"flags":1,"text":"ack","date":7014,"attributes":["OutgoingMessageInfo"],
                "media":[],"error":null,"acknowledged":true}],
            [[[remote, false, false]]],
            [sent(&remote, "ack", 7300, &[])]
        ])
    );
}

fn album(namespace: i32, ids: [i32; 2], attributes: [Value; 2]) -> [Value; 2] {
    let [first, second] = attributes;
    let build = |id: i32, text: &str, attributes: Value, photo_id: i64| {
        with(
            photo(
                row(mid(namespace, id), 900 + id as i64, text, attributes),
                photo_id,
            ),
            "group",
            json!(77),
        )
    };
    [
        build(ids[0], "one", first, 301),
        build(ids[1], "two", second, 302),
    ]
}
fn album_request(flags: u32, randoms: [i64; 2], tail: &[Bytes]) -> Bytes {
    let single = |photo: i64, random: i64, text: &str| {
        join(&[
            words(&[0x1cc6e91f, 0]),
            input_photo(photo),
            long(random),
            string(text),
        ])
    };
    join(&[
        words(&[0x1bf89d74, flags]),
        peer(),
        vector(&[
            single(301, randoms[0], "one"),
            single(302, randoms[1], "two"),
        ]),
        tail.concat(),
    ])
}
fn album_answers(ids: [i32; 2], date: i32, flags2: u32) -> [Server; 2] {
    let mut first = server(ids[0], date, "first");
    let mut second = server(ids[1], date, "second");
    for value in [&mut first, &mut second] {
        value.flags2 = flags2;
        value.group = Some(55);
    }
    [first, second]
}
fn grouped(value: Value) -> Value {
    with(value, "group", json!(55))
}

#[test]
fn an_album_is_delivered_as_one_event_under_the_server_grouping() {
    let [first, second] = album(LOCAL, [21, 22], [json!([]), json!([])]);
    let [a, b] = album_answers([94, 95], 7300, 0);
    let remote = [mid(CLOUD, 94), mid(CLOUD, 95)];
    let result = run(
        json!({"replies":{(ALBUM):[updates(&[
            assigned(94, 921), assigned(95, 922), added(&a, 1), added(&b, 2)])]}}),
        vec![
            close(95),
            delivery(),
            store(&[first.clone(), second.clone()]),
            delivered(),
            gone(&first["id"]),
            gone(&second["id"]),
            correlation(921),
            correlation(922),
            rows(&remote),
        ],
        &[ALBUM],
    );

    assert_requests(&result, ALBUM, &[album_request(0x80, [921, 922], &[])]);
    assert_eq!(
        result["trace"],
        json!([
            [[[remote[0], false, false], [remote[1], false, false]]],
            remote[0],
            remote[1],
            [
                grouped(sent(&remote[0], "first", 7300, &[])),
                grouped(sent(&remote[1], "second", 7300, &[]))
            ]
        ])
    );
}

#[test]
fn scheduled_and_processing_albums_land_in_the_scheduled_history() {
    for (namespace, date, flags2, attributes, request, tail, marks) in [
        (
            SCHEDULED,
            LATER,
            0,
            json!([{"kind":"schedule","time":LATER}]),
            0x480,
            words(&[LATER as u32]),
            &[][..],
        ),
        (
            LOCAL,
            7300,
            1 << 4,
            json!([]),
            0x80,
            Vec::new(),
            &["PendingProcessing"][..],
        ),
    ] {
        let [first, second] = album(namespace, [23, 24], [attributes.clone(), attributes]);
        let [a, b] = album_answers([96, 97], date, flags2);
        let remote = [mid(SCHEDULED_CLOUD, 96), mid(SCHEDULED_CLOUD, 97)];
        let entries = if namespace == SCHEDULED {
            vec![
                assigned(96, 923),
                assigned(97, 924),
                scheduled(&a),
                scheduled(&b),
            ]
        } else {
            vec![
                assigned(96, 923),
                assigned(97, 924),
                added(&a, 1),
                added(&b, 2),
            ]
        };
        let result = run(
            json!({"replies":{(ALBUM):[updates(&entries)]}}),
            vec![
                delivery(),
                store(&[first.clone(), second.clone()]),
                delivered(),
                gone(&first["id"]),
                gone(&second["id"]),
                correlation(923),
                correlation(924),
                rows(&remote),
            ],
            &[ALBUM],
        );

        assert_requests(
            &result,
            ALBUM,
            &[album_request(request, [923, 924], &[tail])],
        );
        let processing = flags2 != 0;
        assert_eq!(
            result["trace"],
            json!([
                [[
                    [remote[0], false, processing],
                    [remote[1], false, processing]
                ]],
                remote[0],
                remote[1],
                [
                    grouped(sent(&remote[0], "first", date, marks)),
                    grouped(sent(&remote[1], "second", date, marks))
                ]
            ])
        );
    }
}

#[test]
fn a_quick_reply_album_reaches_its_shortcut_without_keeping_the_thread() {
    let named = json!([{"kind":"quickReply","shortcut":"hi"}]);
    let [first, second] = album(QUICK, [25, 26], [named.clone(), named]);
    let [mut a, mut b] = album_answers([98, 99], 7300, 0);
    a.shortcut = Some(501);
    b.shortcut = Some(501);
    let remote = [mid(QUICK_CLOUD, 98), mid(QUICK_CLOUD, 99)];
    let result = run(
        json!({"replies":{(ALBUM):[updates(&[
            assigned(98, 925), assigned(99, 926), quick(&a), quick(&b)])]}}),
        vec![
            delivery(),
            store(&[first.clone(), second.clone()]),
            delivered(),
            gone(&first["id"]),
            gone(&second["id"]),
            correlation(925),
            rows(&remote),
        ],
        &[ALBUM],
    );

    assert_requests(
        &result,
        ALBUM,
        &[album_request(
            0x20080,
            [925, 926],
            &[words(&[0x24596d41]), string("hi")],
        )],
    );
    let moved = |id: &Value, text: &str| grouped(sent(id, text, 7300, &[]));
    assert_eq!(
        result["trace"],
        json!([
            [[[remote[0], false, false], [remote[1], false, false]]],
            remote[0],
            [moved(&remote[0], "first"), moved(&remote[1], "second")]
        ])
    );
}

#[test]
fn an_album_resends_once_after_an_unindexed_reference_error_then_fails() {
    let [first, second] = album(
        LOCAL,
        [27, 28],
        [json!([{"kind":"effect","id":902}]), json!([])],
    );
    let [third, fourth] = album(LOCAL, [31, 32], [json!([]), json!([])]);
    let [a, b] = album_answers([100, 101], 7300, 0);
    let third = with(third, "group", json!(78));
    let fourth = with(fourth, "group", json!(78));
    let result = run(
        json!({"replies":{(ALBUM):[
            "FILEREF_INVALID",
            updates(&[assigned(100, 927), assigned(101, 928), added(&a, 1), added(&b, 2)]),
            "FILE_REFERENCE_INVALID",
            "FILE_REFERENCE_INVALID"
        ]}}),
        vec![
            close(101),
            delivery(),
            store(&[first.clone(), second.clone()]),
            delivered(),
            gone(&first["id"]),
            gone(&second["id"]),
            store(&[third.clone(), fourth.clone()]),
            json!({"op":"waitRow","id":third["id"],"flags":2}),
            json!({"op":"waitRow","id":fourth["id"],"flags":2}),
            rows(&[third["id"].clone(), fourth["id"].clone()]),
        ],
        &[ALBUM],
    );

    let retried = album_request(0x40080, [927, 928], &[long(902)]);
    let failing = album_request(0x80, [931, 932], &[]);
    assert_requests(
        &result,
        ALBUM,
        &[retried.clone(), retried, failing.clone(), failing],
    );
    let failed = |value: &Value, text: &str, date: i32| {
        json!({"id":value["id"],"flags":2,"text":text,"date":date,"group":78,
            "attributes":["OutgoingMessageInfo"],"media":["Image"],
            "error":"FILE_REFERENCE_INVALID","acknowledged":false})
    };
    assert_eq!(
        result["trace"][1],
        json!([failed(&third, "one", 7031), failed(&fourth, "two", 7032)])
    );
}

#[test]
fn rich_text_sends_its_page_blocks_with_and_without_cloud_photos() {
    let plain = row(
        mid(LOCAL, 41),
        941,
        "p",
        json!([{"kind":"rich","text":"p"}]),
    );
    let pictured = row(
        mid(LOCAL, 42),
        942,
        "q",
        json!([{"kind":"rich","text":"q","photo":303}]),
    );
    let mut actions = Vec::new();
    for value in [&plain, &pictured] {
        actions.push(store(std::slice::from_ref(value)));
        actions.push(json!({"op":"waitRow","id":value["id"],"flags":2}));
    }
    let result = run(
        json!({"replies":{(TEXT):["MESSAGE_ID_INVALID","MESSAGE_ID_INVALID"]}}),
        actions,
        &[TEXT, MEDIA],
    );

    let paragraph = |text: &str| join(&[words(&[0x467a0766, 0x744694e0]), string(text)]);
    let picture = join(&[
        words(&[0x1759c560, 0]),
        long(303),
        words(&[0x6f747657, 0x744694e0, 0, 0x744694e0, 0]),
    ]);
    let request = |random: i64, text: &str, rich: Bytes| {
        join(&[
            words(&[0xfef48f62, 0x800080]),
            peer(),
            string(text),
            long(random),
            words(&[0xe4c449fc]),
            rich,
        ])
    };
    assert_requests(
        &result,
        TEXT,
        &[
            request(941, "p", join(&[words(&[0]), vector(&[paragraph("p")])])),
            request(
                942,
                "q",
                join(&[
                    words(&[4]),
                    vector(&[paragraph("q"), picture]),
                    vector(&[join(&[
                        words(&[0x3bb3b94a]),
                        long(303),
                        long(803),
                        tl(&[1, 2]),
                    ])]),
                ]),
            ),
        ],
    );
    assert_requests(&result, MEDIA, &[]);
}

#[test]
fn a_short_sent_answer_takes_the_server_id_and_date_without_a_correlation() {
    let local = mid(LOCAL, 51);
    let remote = mid(CLOUD, 120);
    let answer = json!(words(&[0x9015e101, 2, 120, 1, 1, 7400]));
    let result = run(
        json!({"replies":{(TEXT):[answer]}}),
        vec![
            close(120),
            delivery(),
            store(&[row(local.clone(), 951, "short", json!([]))]),
            delivered(),
            gone(&local),
            correlation(951),
            rows(&[remote.clone()]),
        ],
        &[],
    );

    assert_eq!(
        result["trace"],
        json!([
            [[[remote, false, false]]],
            null,
            [{"id":remote,"flags":0,"text":"short","date":7400,
                "attributes":["OutgoingMessageInfo"],"media":[],"error":null,"acknowledged":false}]
        ])
    );
}

#[test]
fn a_quick_ack_keeps_the_forward_header_and_skips_a_message_without_send_info() {
    let headed = mid(LOCAL, 52);
    let bare = mid(LOCAL, 53);
    let mut first = row(headed.clone(), 952, "headed", json!([]));
    first["forwardedFrom"] = json!({"author":1000,"date":100,"signature":"sig"});
    let second = json!({"id":bare,"text":"bare"});
    let held = |id: i32, random: i64| {
        let stranger = join(&[
            words(&[0x1f2b0afd, 0xf901a47e, 0x102, 0, 7, 0x59511722]),
            long(1000),
            words(&[0x59511722]),
            long(1000),
            words(&[7500]),
            string("other chat"),
            words(&[1, 1]),
        ]);
        let answer = server(id, 7500, "done");
        json!({"hold": updates(&[assigned(id, random), stranger, added(&answer, 2)])})
    };
    let result = run(
        json!({"acknowledge":[TEXT],"replies":{(TEXT):[held(130, 952), held(131, 0)]}}),
        vec![
            close(131),
            store(&[first]),
            json!({"op":"waitAcknowledged","id":headed}),
            rows(&[headed.clone()]),
            store(&[second]),
            json!({"op":"requested","method":TEXT,"count":2}),
            rows(&[bare.clone()]),
            json!({"op":"release"}),
            gone(&headed),
            gone(&bare),
            rows(&[mid(CLOUD, 130), mid(CLOUD, 131)]),
        ],
        &[TEXT],
    );

    assert_requests(
        &result,
        TEXT,
        &[
            join(&[
                words(&[0xfef48f62, 0x80]),
                peer(),
                string("headed"),
                long(952),
            ]),
            join(&[words(&[0xfef48f62, 0x80]), peer(), string("bare"), long(0)]),
        ],
    );
    assert_eq!(
        result["trace"],
        json!([
            [{"id":headed,"flags":1,"text":"headed","date":7052,"attributes":["OutgoingMessageInfo"],
                "media":[],"error":null,"acknowledged":true,"forwarded":[1000,100,"sig"]}],
            [{"id":bare,"flags":1,"text":"bare","date":7053,"attributes":[],"media":[]}],
            [
                sent(&mid(CLOUD, 130), "done", 7500, &[]),
                sent(&mid(CLOUD, 131), "done", 7500, &[])
            ]
        ])
    );
}
