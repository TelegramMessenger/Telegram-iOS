use crate::common::batch;
use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const MEDIA: &str = "messages.sendMedia";
const ALBUM: &str = "messages.sendMultiMedia";
const FORWARD: &str = "messages.forwardMessages";
const UPLOAD: &str = "messages.uploadMedia";
const PART: &str = "upload.saveFilePart";
const TYPING: &str = "messages.setTyping";

const ACCOUNT: i64 = 1000;
const USER: i64 = 1301;
const OTHER: i64 = 1302;
const SYNC: i64 = 1303;

type Bytes = Vec<u8>;

fn words(values: &[u32]) -> Bytes {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn tl(bytes: &[u8]) -> Bytes {
    assert!(bytes.len() < 254);
    let mut result = vec![bytes.len() as u8];
    result.extend_from_slice(bytes);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn string(text: &str) -> Bytes {
    tl(text.as_bytes())
}

fn vector(records: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    vector(&values.iter().map(|v| words(&[*v])).collect::<Vec<_>>())
}

fn user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}

fn text_request(peer: i64, id: u32) -> Bytes {
    [
        words(&[0xfef48f62, 1 << 7]),
        user(peer),
        string(&format!("m{id}")),
        long(900 + i64::from(id)),
    ]
    .concat()
}

fn single(photo_id: i64, id: u32) -> Bytes {
    [
        words(&[0x1cc6e91f, 0, 0xe3af4434, 0, 0x3bb3b94a]),
        long(photo_id),
        long(photo_id + 500),
        tl(&[1, 2]),
        long(900 + i64::from(id)),
        string(&format!("m{id}")),
    ]
    .concat()
}

fn album(flags: u32, peer: Bytes, singles: &[Bytes]) -> Bytes {
    [words(&[0x1bf89d74, flags]), peer, vector(singles)].concat()
}

fn channel_value(id: i64) -> Value {
    json!({ "channel": id })
}

fn row(peer: Value, id: u32, attributes: Value) -> Value {
    json!({"id":[peer,1,id],"random":900+i64::from(id),"text":format!("m{id}"),"attributes":attributes})
}

fn set(mut row: Value, key: &str, value: Value) -> Value {
    row[key] = value;
    row
}

fn text(id: u32) -> Value {
    row(json!(USER), id, json!([]))
}

fn photo(peer: Value, id: u32, group: i64, attributes: Value) -> Value {
    let row = set(row(peer, id, attributes), "group", json!(group));
    set(
        row,
        "media",
        json!([{"kind":"photo","id":10+i64::from(id)}]),
    )
}

fn local(id: u32, kind: &str, resource: i64) -> Value {
    set(text(id), "media", json!([{"kind":kind,"id":resource}]))
}

fn resource(id: i64) -> Value {
    json!({"op":"resource","id":id,"size":id - 68})
}

fn store(rows: Vec<Value>) -> Value {
    json!({"op":"store","rows":rows})
}

fn failed(peer: Value, id: u32) -> Value {
    json!({"op":"waitRow","id":[peer,1,id],"flags":2})
}

fn rows(ids: Vec<(Value, u32)>) -> Value {
    let ids: Vec<Value> = ids
        .into_iter()
        .map(|(peer, id)| json!([peer, 1, id]))
        .collect();
    json!({"op":"rows","ids":ids})
}

fn state(
    peer: Value,
    id: u32,
    flags: u32,
    thread: Value,
    error: Value,
    reply: Value,
    text: &str,
) -> Value {
    json!({"id":[peer,1,id],"flags":flags,"text":text,"date":7000+id,"thread":thread,"error":error,"replyTo":reply,"forwardAuthor":null})
}

fn requested(method: &str, count: u32) -> Value {
    json!({"op":"requested","method":method,"count":count})
}

fn counted(method: &str) -> Value {
    json!({"op":"count","method":method})
}

fn watch(name: &str, event: &str, peer: Value) -> Value {
    json!({"op":"watch","name":name,"event":event,"peer":peer})
}

fn status(name: &str, id: u32) -> Value {
    json!({"op":"watch","name":name,"event":"status","message":[USER,1,id]})
}

fn latest(name: &str, value: Value) -> Value {
    json!({"op":"latest","name":name,"value":value})
}

fn journal(name: &str) -> Value {
    json!({"op":"journal","name":name})
}

fn draft(peer: i64, on: bool) -> Value {
    json!({"op":"draft","peer":peer,"on":on})
}

fn forwarded(id: u32, peer: i64, source: Value) -> Value {
    row(
        json!(peer),
        id,
        json!([{"kind":"forward","message":source}]),
    )
}

fn forward(source: i64, id: u32, message: u32, target: i64) -> Bytes {
    [
        words(&[0x13704a7c, 0]),
        user(source),
        ints(&[id]),
        vector(&[long(900 + i64::from(message))]),
        user(target),
    ]
    .concat()
}

struct Case {
    input: Value,
    trace: Vec<Value>,
    requests: Vec<(&'static str, Vec<Bytes>)>,
}

fn case(
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    requests: Vec<(&'static str, Vec<Bytes>)>,
) -> Case {
    let record: Vec<&str> = requests.iter().map(|(method, _)| *method).collect();
    Case {
        input: json!({"users":[ACCOUNT,USER,OTHER,SYNC,1304,1305],"replies":replies,"actions":actions,"record":record}),
        trace,
        requests,
    }
}

impl Case {
    fn with_text_failures(mut self, count: usize) -> Case {
        self.input["replies"][TEXT] = json!(vec!["PEER_FLOOD"; count]);
        self
    }
}

fn run(cases: Vec<Case>) -> (Vec<Value>, Vec<Value>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases.iter().map(|case| case.input.clone()).collect();
    let expected = cases
        .into_iter()
        .map(|case| {
            let mut requests = serde_json::Map::new();
            for (method, payloads) in case.requests {
                requests.insert(method.to_string(), json!(payloads));
            }
            json!({"trace":case.trace,"requests":requests})
        })
        .collect();
    (batch("linked-pending_send_manager_flow", &inputs), expected)
}

fn check(cases: Vec<Case>) {
    let (actual, expected) = run(cases);
    if actual != expected {}
    assert_eq!(actual, expected);
}

fn sync(id: u32) -> [Value; 2] {
    [
        store(vec![row(json!(SYNC), id, json!([]))]),
        failed(json!(SYNC), id),
    ]
}

#[test]
fn a_live_typing_draft_parks_texts_albums_and_forwards_until_it_clears() {
    let flood = json!(["PEER_FLOOD"]);
    let grouped = |id: u32, group: i64| photo(json!(USER), id, group, json!([]));
    let mut actions = vec![
        draft(USER, true),
        store(vec![
            text(1),
            text(2),
            grouped(3, 7),
            grouped(4, 7),
            grouped(5, 8),
            grouped(6, 8),
            forwarded(7, USER, json!([OTHER, 0, 41])),
        ]),
    ];
    actions.extend(sync(9));
    actions.extend([counted(TEXT), counted(ALBUM), counted(FORWARD)]);
    actions.push(draft(USER, false));
    actions.extend([1, 2, 4, 6, 7].map(|id| failed(json!(USER), id)));
    check(vec![case(
        json!({TEXT: ["PEER_FLOOD","PEER_FLOOD","PEER_FLOOD"], ALBUM: ["PEER_FLOOD","PEER_FLOOD"], FORWARD: flood}),
        actions,
        vec![json!(1), json!(0), json!(0)],
        vec![
            (
                TEXT,
                vec![
                    text_request(SYNC, 9),
                    text_request(USER, 1),
                    text_request(USER, 2),
                ],
            ),
            (
                ALBUM,
                vec![
                    album(1 << 7, user(USER), &[single(13, 3), single(14, 4)]),
                    album(1 << 7, user(USER), &[single(15, 5), single(16, 6)]),
                ],
            ),
            (FORWARD, vec![forward(OTHER, 41, 7, USER)]),
        ],
    )]);
}

#[test]
fn deleting_parked_forwards_removes_them_from_the_drain() {
    let mut actions = vec![
        draft(USER, true),
        draft(OTHER, true),
        store(vec![
            forwarded(1, USER, json!([OTHER, 0, 41])),
            forwarded(2, USER, json!([OTHER, 0, 42])),
        ]),
    ];
    actions.extend(sync(11));
    actions.push(store(vec![forwarded(3, USER, json!([OTHER, 8, 43]))]));
    actions.extend(sync(12));
    actions.push(store(vec![
        forwarded(4, OTHER, json!([USER, 0, 44])),
        forwarded(5, OTHER, json!([USER, 0, 45])),
    ]));
    actions.extend(sync(13));
    actions.push(json!({"op":"delete","ids":[[USER,1,1],[USER,1,3],[OTHER,1,4],[OTHER,1,5]]}));
    actions.extend(sync(14));
    actions.extend([
        draft(USER, false),
        failed(json!(USER), 2),
        draft(OTHER, false),
    ]);
    actions.extend(sync(15));
    actions.push(counted(FORWARD));
    check(vec![case(
        json!({ FORWARD: ["PEER_FLOOD"] }),
        actions,
        vec![json!(1)],
        vec![(FORWARD, vec![forward(OTHER, 42, 2, USER)])],
    )
    .with_text_failures(5)]);
}

#[test]
fn later_media_waits_for_the_earlier_upload_while_text_goes_ahead() {
    check(vec![case(
        json!({}),
        vec![
            resource(71),
            resource(72),
            watch("u", "uploads", json!(USER)),
            status("s", 2),
            store(vec![
                local(1, "localPhoto", 71),
                local(2, "localPhoto", 72),
                text(3),
            ]),
            requested(PART, 1),
            failed(json!(USER), 3),
            counted(PART),
            latest("u", json!([[[USER, 1, 1], 0], [[USER, 1, 2], 0]])),
            json!({"op":"delete","ids":[[USER,1,1]]}),
            requested(PART, 2),
            latest("u", json!([[[USER, 1, 2], 0]])),
            latest("s", json!([true, 0, null])),
            journal("s"),
        ],
        vec![
            json!(1),
            json!([[null, null, null], [false, 0, null], [true, 0, null]]),
        ],
        vec![(TEXT, vec![text_request(USER, 3)])],
    )
    .with_text_failures(1)]);
}

fn media(photo_id: i64, id: u32) -> Bytes {
    [
        words(&[0x57af76ca, 1 << 7]),
        user(USER),
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(photo_id),
        long(photo_id + 500),
        tl(&[1, 2]),
        string(&format!("m{id}")),
        long(900 + i64::from(id)),
    ]
    .concat()
}

fn accepted() -> Value {
    json!(words(&[0x997275b5]))
}

#[test]
fn a_waiting_upload_starts_after_the_earlier_one_and_is_sent() {
    check(vec![case(
        json!({PART: [accepted(), accepted()], UPLOAD: [photo_reply(81), photo_reply(82)], MEDIA: ["PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            resource(71),
            resource(72),
            status("s", 2),
            store(vec![
                local(1, "localPhoto", 71),
                set(local(2, "localPhoto", 72), "thread", json!(5)),
            ]),
            failed(json!(USER), 1),
            failed(json!(USER), 2),
            latest("s", json!([null, null, "flood"])),
            counted(PART),
        ],
        vec![json!(2)],
        vec![(MEDIA, vec![media(81, 1), media(82, 2)])],
    )]);
}

#[test]
fn an_upload_error_fails_the_first_upload_but_is_ignored_for_a_waiting_one() {
    let pending = |id: u32| {
        state(
            json!(USER),
            id,
            1,
            Value::Null,
            Value::Null,
            Value::Null,
            &format!("m{id}"),
        )
    };
    check(vec![
        case(
            json!({PART: ["FILE_PART_INVALID"]}),
            vec![
                resource(71),
                watch("e", "errors", json!(USER)),
                status("s", 1),
                store(vec![local(1, "localPhoto", 71)]),
                failed(json!(USER), 1),
                latest("s", json!([null, null, null])),
                journal("e"),
                rows(vec![(json!(USER), 1)]),
            ],
            vec![
                json!(["internal"]),
                json!([state(
                    json!(USER),
                    1,
                    2,
                    Value::Null,
                    json!("internal"),
                    Value::Null,
                    "m1"
                )]),
            ],
            vec![],
        ),
        case(
            json!({PART: [accepted(), "FILE_PART_INVALID"], UPLOAD: [photo_reply(81)], MEDIA: ["PEER_FLOOD"]}),
            vec![
                resource(71),
                resource(72),
                resource(73),
                status("s", 2),
                store(vec![local(1, "localPhoto", 71), local(2, "localPhoto", 72)]),
                failed(json!(USER), 1),
                requested(PART, 2),
                store(vec![local(3, "localPhoto", 73)]),
                store(vec![text(4)]),
                failed(json!(USER), 4),
                latest("s", json!([true, 0, null])),
                rows(vec![(json!(USER), 2), (json!(USER), 3)]),
                counted(PART),
            ],
            vec![json!([pending(2), pending(3)]), json!(2)],
            vec![],
        )
        .with_text_failures(1),
    ]);
}

fn photo_reply(id: i64) -> Value {
    json!([
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 500),
        tl(&[1, 2]),
        words(&[100]),
        vector(&[[words(&[0x75c78e60]), string("m"), words(&[10, 10, 3])].concat()]),
        words(&[2])
    ]
    .concat())
}

#[test]
fn an_album_waits_for_every_member_upload_before_sending() {
    let member = |id: u32, resource: i64| set(local(id, "localPhoto", resource), "group", json!(7));
    check(vec![case(
        json!({PART: [accepted(), accepted()], UPLOAD: [photo_reply(81), photo_reply(82)], ALBUM: ["PEER_FLOOD"]}),
        vec![
            resource(71),
            resource(72),
            store(vec![member(1, 71), member(2, 72)]),
            failed(json!(USER), 1),
            failed(json!(USER), 2),
        ],
        vec![],
        vec![(
            ALBUM,
            vec![album(1 << 7, user(USER), &[single(81, 1), single(82, 2)])],
        )],
    )]);
}

#[test]
fn albums_hold_back_while_a_member_uploads_or_sends() {
    let grouped = |id: u32| photo(json!(USER), id, 7, json!([]));
    let first = case(
        json!({ ALBUM: ["PEER_FLOOD"] }),
        vec![
            resource(72),
            store(vec![
                grouped(1),
                set(local(2, "localPhoto", 72), "group", json!(7)),
            ]),
            requested(PART, 1),
            json!({"op":"delete","ids":[[USER,1,2]]}),
            failed(json!(USER), 1),
        ],
        vec![],
        vec![(ALBUM, vec![album(1 << 7, user(USER), &[single(11, 1)])])],
    );
    let second = case(
        json!({}),
        vec![
            store(vec![grouped(1)]),
            requested(ALBUM, 1),
            store(vec![grouped(2)]),
            store(vec![row(json!(SYNC), 9, json!([]))]),
            requested(TEXT, 1),
            counted(ALBUM),
            json!({"op":"reply","method":ALBUM,"replies":["PEER_FLOOD"]}),
            json!({"op":"delete","ids":[[USER,1,1]]}),
            failed(json!(USER), 2),
        ],
        vec![json!(1)],
        vec![(
            ALBUM,
            vec![
                album(1 << 7, user(USER), &[single(11, 1)]),
                album(1 << 7, user(USER), &[single(12, 2)]),
            ],
        )],
    );
    check(vec![first, second]);
}

fn typing(peer: Bytes, top: Option<u32>, action: u32) -> Bytes {
    [
        words(&[0x58943ee2, u32::from(top.is_some())]),
        peer,
        top.map(|id| words(&[id])).unwrap_or_default(),
        words(&[action, 0]),
    ]
    .concat()
}

#[test]
fn uploads_report_a_typing_activity_matching_the_media_kind() {
    let to = |id: u32, group: i64, kind: &str| {
        set(
            local(id, kind, 70 + i64::from(id)),
            "id",
            json!([channel_value(group), 1, id]),
        )
    };
    let kinds = ["video", "round", "document", "localPhoto", "voice"];
    let mut actions: Vec<Value> = (71..=75).map(resource).collect();
    actions.push(store(
        kinds
            .iter()
            .enumerate()
            .map(|(index, kind)| {
                let id = index as u32 + 1;
                let message = to(id, 2010 + i64::from(id), kind);
                if *kind == "localPhoto" {
                    set(message, "thread", json!(5))
                } else {
                    message
                }
            })
            .collect(),
    ));
    actions.extend([requested(PART, 5), requested(TYPING, 4)]);
    let mut uploads = case(json!({}), actions, vec![], vec![(TYPING, vec![])]);
    uploads.input["channels"] = json!((2011..=2015)
        .map(|id| json!({ "id": id }))
        .collect::<Vec<_>>());
    let (mut actual, mut expected) = run(vec![uploads]);
    let mut seen: Vec<Bytes> =
        serde_json::from_value(actual[0]["requests"][TYPING].take()).unwrap();
    seen.sort();
    seen.dedup();
    actual[0]["requests"][TYPING] = json!(seen);
    let mut wanted = vec![
        typing(channel(2011), None, 0xe9763aec),
        typing(channel(2012), None, 0x243e1c66),
        typing(channel(2013), None, 0xaa0cd9e4),
        typing(channel(2014), Some(5), 0xd1d34a26),
    ];
    wanted.sort();
    expected[0]["requests"][TYPING] = json!(wanted);
    assert_eq!(actual, expected);
}

#[test]
fn a_secret_message_marked_sent_is_reported_as_delivered() {
    let secret = json!({"secret":5});
    let message = |id: u32, attributes: Value| {
        set(
            row(secret.clone(), id, attributes),
            "media",
            json!([{"kind":"localPhoto","id":70+i64::from(id)}]),
        )
    };
    let flags = |id: u32, flags: u32| json!({"op":"flags","id":[secret,1,id],"flags":flags});
    let mut case = case(
        json!({}),
        vec![
            resource(71),
            resource(72),
            resource(73),
            watch("d", "delivery", secret.clone()),
            watch("c", "count", secret.clone()),
            store(vec![
                message(1, json!([{"kind":"muted"}])),
                message(2, json!([])),
                message(3, json!([])),
            ]),
            requested(PART, 1),
            flags(1, 0),
            json!({"op":"events","name":"d","count":1}),
            flags(2, 0),
            json!({"op":"events","name":"d","count":2}),
            flags(3, 2),
            latest("c", json!([])),
            journal("d"),
        ],
        vec![
            json!([[[[secret, 0, 1], true, false]]]),
            json!([
                [[[secret, 0, 1], true, false]],
                [[[secret, 0, 2], false, false]]
            ]),
            json!([
                [[[secret, 0, 1], true, false]],
                [[[secret, 0, 2], false, false]]
            ]),
        ],
        vec![],
    );
    case.input["secrets"] = json!([{"id":5,"regular":OTHER,"layer":"sequence"}]);
    check(vec![case]);
}
