use crate::common::batch;
use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const FORWARD: &str = "messages.forwardMessages";

const ACCOUNT: i64 = 1000;
const USER: i64 = 1301;
const OTHER: i64 = 1302;
const MONO: i64 = 2001;
const MAIN: i64 = 2002;
const FORUM: i64 = 2003;
const SCHEDULE: u32 = 2_100_000_000;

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

fn longs(values: &[i64]) -> Bytes {
    vector(&values.iter().map(|v| long(*v)).collect::<Vec<_>>())
}

fn user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}

fn myself() -> Bytes {
    words(&[0x7da07ec9])
}

fn italic(offset: u32, length: u32) -> Bytes {
    words(&[0x826f8b60, offset, length])
}

fn bold(offset: u32, length: u32) -> Bytes {
    words(&[0xbd610bc9, offset, length])
}

fn single(photo_id: i64, random: i64, text: &str, entities: Option<Bytes>) -> Bytes {
    let photo = [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(photo_id),
        long(photo_id + 500),
        tl(&[1, 2]),
    ]
    .concat();
    [
        words(&[0x1cc6e91f, u32::from(entities.is_some())]),
        photo,
        long(random),
        string(text),
        entities.map(|e| vector(&[e])).unwrap_or_default(),
    ]
    .concat()
}

fn album(flags: u32, peer: Bytes, reply: Bytes, singles: &[Bytes], tail: Bytes) -> Bytes {
    [
        words(&[0x1bf89d74, flags]),
        peer,
        reply,
        vector(singles),
        tail,
    ]
    .concat()
}

fn forward(
    flags: u32,
    source: Bytes,
    ids: &[u32],
    randoms: &[i64],
    target: Bytes,
    tail: Bytes,
) -> Bytes {
    [
        words(&[0x13704a7c, flags]),
        source,
        ints(ids),
        longs(randoms),
        target,
        tail,
    ]
    .concat()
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

fn photo(peer: Value, id: u32, group: i64, attributes: Value) -> Value {
    let row = set(row(peer, id, attributes), "group", json!(group));
    set(
        row,
        "media",
        json!([{"kind":"photo","id":10+i64::from(id)}]),
    )
}

fn forwarded(peer: Value, id: u32, source: Value, attributes: Value) -> Value {
    let mut list = vec![json!({"kind":"forward","message":source})];
    list.extend(attributes.as_array().unwrap().iter().cloned());
    row(peer, id, json!(list))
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

fn failure(peer: Value, id: u32, error: &str) -> Value {
    state(
        peer,
        id,
        2,
        Value::Null,
        json!(error),
        Value::Null,
        &format!("m{id}"),
    )
}

fn counted(method: &str) -> Value {
    json!({"op":"count","method":method})
}

fn watch(name: &str, event: &str, peer: Value) -> Value {
    json!({"op":"watch","name":name,"event":event,"peer":peer})
}

fn channels() -> Value {
    json!([
        {"id":MONO,"flags":["monoforum"],"linked":{"channel":MAIN}},
        {"id":MAIN,"flags":["creator"]},
        {"id":FORUM,"flags":["forum","creator"]}
    ])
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
        input: json!({"users":[ACCOUNT,USER,OTHER],"channels":channels(),"replies":replies,"actions":actions,"record":record}),
        trace,
        requests,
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
    (batch("linked-pending_send_manager", &inputs), expected)
}

fn check(cases: Vec<Case>) {
    let (actual, expected) = run(cases);
    assert_eq!(actual, expected);
}

#[test]
fn albums_carry_every_first_message_attribute_and_fail_together() {
    let attributes = json!([
        {"kind":"reply","message":[OTHER,0,15],"quote":"quoted","todo":17},
        {"kind":"muted"},
        {"kind":"schedule","time":SCHEDULE,"repeat":86400},
        {"kind":"forwardOptions","hideNames":true,"hideCaptions":true},
        {"kind":"sendAs","peer":ACCOUNT},
        {"kind":"effect","id":901},
        {"kind":"invert"},
        {"kind":"paid","value":5},
        {"kind":"suggested","time":SCHEDULE},
        {"kind":"videoTimestamp","time":3},
        {"kind":"entities"}
    ]);
    let second = set(photo(json!(USER), 2, 7, json!([])), "bubbleUp", json!(true));
    let flags =
        1 | 1 << 5 | 1 << 7 | 1 << 10 | 1 << 13 | 1 << 15 | 1 << 16 | 1 << 18 | 1 << 21 | 1 << 24;
    let reply = [
        words(&[0x75c1ad70, 2 | 4 | 8 | 16 | 64, 15]),
        user(OTHER),
        string("quoted"),
        vector(&[italic(0, 1)]),
        words(&[2, 17]),
    ]
    .concat();
    let request = album(
        flags,
        user(USER),
        reply,
        &[
            single(11, 901, "m1", Some(bold(0, 2))),
            single(12, 902, "m2", None),
        ],
        [words(&[SCHEDULE]), myself(), long(901), long(10)].concat(),
    );
    check(vec![case(
        json!({ ALBUM: ["SENDING_TOO_FAST"] }),
        vec![
            json!({"op":"watch","name":"s","event":"status","message":[USER,1,1]}),
            watch("e", "errors", json!(USER)),
            store(vec![photo(json!(USER), 1, 7, attributes), second]),
            failed(json!(USER), 1),
            failed(json!(USER), 2),
            json!({"op":"latest","name":"s","value":[null,null,"sendingTooFast"]}),
            json!({"op":"journal","name":"e"}),
            rows(vec![(json!(USER), 1), (json!(USER), 2)]),
        ],
        vec![
            json!(["SENDING_TOO_FAST"]),
            json!([
                state(
                    json!(USER),
                    1,
                    2,
                    Value::Null,
                    json!("SENDING_TOO_FAST"),
                    json!([OTHER, 0, 15]),
                    "m1"
                ),
                failure(json!(USER), 2, "SENDING_TOO_FAST")
            ]),
        ],
        vec![(ALBUM, vec![request])],
    )]);
}

#[test]
fn albums_address_topics_monoforums_stories_and_quick_replies() {
    let forum = channel_value(FORUM);
    let mono = channel_value(MONO);
    let thread = |row: Value, id: i64| set(row, "thread", json!(id));
    let first = thread(
        photo(
            forum.clone(),
            1,
            7,
            json!([
                {"kind":"reply","message":[forum,0,9],"threadMessage":[forum,0,4],"option":[7,8]},
                {"kind":"quickReply","shortcut":"x"}
            ]),
        ),
        5,
    );
    let second = thread(photo(forum.clone(), 2, 7, json!([])), 5);
    let third = thread(photo(mono.clone(), 3, 8, json!([])), OTHER);
    let fourth = thread(photo(mono.clone(), 4, 8, json!([])), OTHER);
    let fifth = thread(
        photo(
            mono.clone(),
            5,
            9,
            json!([{"kind":"reply","message":[mono,0,8]}]),
        ),
        OTHER,
    );
    let sixth = thread(photo(mono.clone(), 6, 9, json!([])), OTHER);
    let seventh = photo(
        json!(USER),
        7,
        10,
        json!([{"kind":"story","peer":OTHER,"id":7},{"kind":"quickReply","shortcut":"hi"}]),
    );
    let eighth = photo(json!(USER), 8, 10, json!([]));
    let pair = |a: u32, b: u32| {
        [
            single(
                10 + i64::from(a),
                900 + i64::from(a),
                &format!("m{a}"),
                None,
            ),
            single(
                10 + i64::from(b),
                900 + i64::from(b),
                &format!("m{b}"),
                None,
            ),
        ]
    };
    let requests = vec![
        album(
            1 | 1 << 7 | 1 << 9 | 1 << 17,
            channel(FORUM),
            [
                words(&[0x75c1ad70, 1 | 2 | 128, 9, 5]),
                channel(FORUM),
                tl(&[7, 8]),
            ]
            .concat(),
            &pair(1, 2),
            words(&[0x1190cf1, 5]),
        ),
        album(
            1 | 1 << 7,
            channel(MONO),
            [words(&[0x69d66c45]), user(OTHER)].concat(),
            &pair(3, 4),
            vec![],
        ),
        album(
            1 | 1 << 7,
            channel(MONO),
            [words(&[0x75c1ad70, 32, 8]), user(OTHER)].concat(),
            &pair(5, 6),
            vec![],
        ),
        album(
            1 | 1 << 7 | 1 << 17,
            user(USER),
            [words(&[0x5881323a]), user(OTHER), words(&[7])].concat(),
            &pair(7, 8),
            [words(&[0x24596d41]), string("hi")].concat(),
        ),
    ];
    check(vec![case(
        json!({ALBUM: ["VOICE_MESSAGES_FORBIDDEN","PEER_FLOOD","PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            watch("e", "errors", forum.clone()),
            store(vec![first, second]),
            failed(forum.clone(), 2),
            store(vec![third, fourth]),
            failed(mono.clone(), 4),
            store(vec![fifth, sixth]),
            failed(mono.clone(), 6),
            store(vec![seventh, eighth]),
            failed(json!(USER), 8),
            json!({"op":"journal","name":"e"}),
        ],
        vec![json!(["VOICE_MESSAGES_FORBIDDEN"])],
        vec![(ALBUM, requests)],
    )]);
}

#[test]
fn albums_without_media_and_albums_in_terminated_secret_chats_fail_locally() {
    let secret = json!({"secret":5});
    let grouped = |peer: Value, id: u32| set(row(peer, id, json!([])), "group", json!(7));
    let dropped = |id: u32| {
        state(
            secret.clone(),
            id,
            2,
            Value::Null,
            Value::Null,
            Value::Null,
            &format!("m{id}"),
        )
    };
    let mut secret_case = case(
        json!({}),
        vec![
            store(vec![grouped(secret.clone(), 1), grouped(secret.clone(), 2)]),
            failed(secret.clone(), 1),
            failed(secret.clone(), 2),
            rows(vec![(secret.clone(), 1), (secret.clone(), 2)]),
            json!({"op":"operations","peer":secret}),
        ],
        vec![json!([dropped(1), dropped(2)]), json!([])],
        vec![(ALBUM, vec![])],
    );
    secret_case.input["secrets"] = json!([{"id":5,"regular":OTHER,"layer":"terminated"}]);
    check(vec![
        case(
            json!({}),
            vec![
                watch("e", "errors", json!(USER)),
                store(vec![grouped(json!(USER), 1), grouped(json!(USER), 2)]),
                failed(json!(USER), 1),
                failed(json!(USER), 2),
                rows(vec![(json!(USER), 1), (json!(USER), 2)]),
                json!({"op":"journal","name":"e"}),
                counted(ALBUM),
            ],
            vec![
                json!([
                    failure(json!(USER), 1, "internal"),
                    failure(json!(USER), 2, "internal")
                ]),
                json!([]),
                json!(0),
            ],
            vec![],
        ),
        secret_case,
    ]);
}

#[test]
fn grouped_forwards_apply_options_and_send_every_source_id_at_once() {
    let options = json!([
        {"kind":"forwardOptions","hideNames":true,"hideCaptions":true},
        {"kind":"muted"},
        {"kind":"schedule","time":SCHEDULE,"repeat":86400},
        {"kind":"sendAs","peer":ACCOUNT},
        {"kind":"videoTimestamp","time":3},
        {"kind":"paid","value":5},
        {"kind":"suggested","time":SCHEDULE}
    ]);
    let first = set(
        forwarded(json!(USER), 1, json!([OTHER, 0, 41]), options),
        "group",
        json!(7),
    );
    let second = set(
        forwarded(json!(USER), 2, json!([OTHER, 0, 42]), json!([])),
        "group",
        json!(7),
    );
    let flags = 1 << 5
        | 1 << 8
        | 1 << 10
        | 1 << 11
        | 1 << 12
        | 1 << 13
        | 1 << 20
        | 1 << 21
        | 1 << 23
        | 1 << 24;
    let request = forward(
        flags,
        user(OTHER),
        &[41, 42],
        &[901, 902],
        user(USER),
        [
            words(&[SCHEDULE, 86400]),
            myself(),
            words(&[3]),
            long(10),
            words(&[0x0e8e37e5, 1, SCHEDULE]),
        ]
        .concat(),
    );
    check(vec![case(
        json!({ FORWARD: ["SLOWMODE_WAIT_5"] }),
        vec![
            watch("e", "errors", json!(USER)),
            store(vec![first, second]),
            failed(json!(USER), 1),
            failed(json!(USER), 2),
            json!({"op":"journal","name":"e"}),
        ],
        vec![json!(["SLOWMODE_WAIT_5"])],
        vec![(FORWARD, vec![request])],
    )]);
}

#[test]
fn forwards_target_topics_monoforums_quick_replies_and_ephemeral_sources() {
    let forum = channel_value(FORUM);
    let mono = channel_value(MONO);
    let quick = json!([{"kind":"quickReply","shortcut":"x"}]);
    let first = set(
        forwarded(forum.clone(), 1, json!([OTHER, 0, 41]), quick.clone()),
        "thread",
        json!(5),
    );
    let second = set(
        forwarded(mono.clone(), 2, json!([OTHER, 0, 42]), json!([])),
        "thread",
        json!(OTHER),
    );
    let third = forwarded(json!(USER), 3, json!([OTHER, 8, 43]), quick);
    let silent = set(
        forwarded(json!(USER), 4, json!([OTHER, 0, 44]), json!([])),
        "random",
        Value::Null,
    );
    let requests = vec![
        forward(
            1 << 9 | 1 << 17,
            user(OTHER),
            &[41],
            &[901],
            channel(FORUM),
            words(&[5, 0x1190cf1, 5]),
        ),
        forward(
            1 << 22,
            user(OTHER),
            &[42],
            &[902],
            channel(MONO),
            [words(&[0x69d66c45]), user(OTHER)].concat(),
        ),
        forward(
            1 << 17 | 1 << 25,
            user(OTHER),
            &[43],
            &[903],
            user(USER),
            [words(&[0x24596d41]), string("x")].concat(),
        ),
    ];
    check(vec![case(
        json!({FORWARD: ["PEER_FLOOD","PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            store(vec![first]),
            failed(forum, 1),
            store(vec![second]),
            failed(mono, 2),
            store(vec![third]),
            failed(json!(USER), 3),
            store(vec![silent]),
            store(vec![row(json!(OTHER), 5, json!([]))]),
            failed(json!(OTHER), 5),
            rows(vec![(json!(USER), 4)]),
            counted(FORWARD),
        ],
        vec![
            json!([state(
                json!(USER),
                4,
                1,
                Value::Null,
                Value::Null,
                Value::Null,
                "m4"
            )]),
            json!(3),
        ],
        vec![(FORWARD, requests)],
    )
    .with_text_failures(1)]);
}

impl Case {
    fn with_text_failures(mut self, count: usize) -> Case {
        self.input["replies"][TEXT] = json!(vec!["PEER_FLOOD"; count]);
        self
    }
}

fn many(peer: i64, ids: std::ops::RangeInclusive<u32>) -> Vec<Value> {
    ids.map(|id| forwarded(json!(peer), id, json!([OTHER, 0, id]), json!([])))
        .collect()
}

fn album_forwards(peer: i64, ids: std::ops::RangeInclusive<u32>) -> Vec<Value> {
    many(peer, ids)
        .into_iter()
        .map(|row| set(row, "group", json!(7)))
        .collect()
}

fn batch_request(flags: u32, ids: std::ops::RangeInclusive<u32>) -> Bytes {
    let ids: Vec<u32> = ids.collect();
    let randoms: Vec<i64> = ids.iter().map(|id| 900 + i64::from(*id)).collect();
    forward(flags, user(OTHER), &ids, &randoms, user(USER), vec![])
}

#[test]
fn forwards_split_into_batches_of_one_hundred() {
    let mut mixed = many(USER, 1..=60);
    mixed.extend(album_forwards(USER, 61..=62));
    mixed.extend(many(USER, 63..=112));
    let replies = json!({FORWARD: ["PEER_FLOOD","PEER_FLOOD"]});
    check(vec![
        case(
            replies.clone(),
            vec![
                store(many(USER, 1..=101)),
                failed(json!(USER), 101),
                failed(json!(USER), 100),
                rows(vec![(json!(USER), 1), (json!(USER), 101)]),
            ],
            vec![json!([
                failure(json!(USER), 1, "PEER_FLOOD"),
                failure(json!(USER), 101, "PEER_FLOOD")
            ])],
            vec![(
                FORWARD,
                vec![batch_request(0, 1..=100), batch_request(0, 101..=101)],
            )],
        ),
        case(
            replies,
            vec![
                store(mixed),
                failed(json!(USER), 112),
                failed(json!(USER), 100),
            ],
            vec![],
            vec![(
                FORWARD,
                vec![batch_request(1 << 8, 1..=100), batch_request(0, 101..=112)],
            )],
        ),
    ]);
}

#[test]
fn an_album_overflowing_a_forward_batch_waits_for_an_unrelated_message() {
    let mut messages = many(USER, 1..=99);
    messages.extend(album_forwards(USER, 100..=101));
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
    check(vec![case(
        json!({FORWARD: ["PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            store(messages),
            failed(json!(USER), 99),
            rows(vec![(json!(USER), 100), (json!(USER), 101)]),
            counted(FORWARD),
            store(vec![row(json!(OTHER), 150, json!([]))]),
            failed(json!(USER), 101),
            failed(json!(OTHER), 150),
        ],
        vec![json!([pending(100), pending(101)]), json!(1)],
        vec![(
            FORWARD,
            vec![batch_request(0, 1..=99), batch_request(1 << 8, 100..=101)],
        )],
    )
    .with_text_failures(1)]);
}
