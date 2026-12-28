use crate::common::batch;
use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const CREATE: &str = "messages.createForumTopic";
const TOPICS: &str = "messages.getForumTopicsByID";

const ACCOUNT: i64 = 1000;
const USER: i64 = 1301;
const OTHER: i64 = 1302;
const SYNC: i64 = 1303;
const FORUM: i64 = 2003;
const NEW_TOPIC: i64 = i32::MAX as i64 - 1;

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

fn channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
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

fn photo(peer: Value, id: u32, group: i64, attributes: Value) -> Value {
    let row = set(row(peer, id, attributes), "group", json!(group));
    set(
        row,
        "media",
        json!([{"kind":"photo","id":10+i64::from(id)}]),
    )
}

fn store(rows: Vec<Value>) -> Value {
    json!({"op":"store","rows":rows})
}

fn failed(peer: Value, id: u32) -> Value {
    json!({"op":"waitRow","id":[peer,1,id],"flags":2})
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

fn channels() -> Value {
    json!([{"id":FORUM,"flags":["forum","creator"]}])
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
        input: json!({"users":[ACCOUNT,USER,OTHER,SYNC,1304,1305],"channels":channels(),"replies":replies,"actions":actions,"record":record}),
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
    (
        batch("linked-pending_send_manager_topic", &inputs),
        expected,
    )
}

fn check(cases: Vec<Case>) {
    let (actual, expected) = run(cases);
    if actual != expected {}
    assert_eq!(actual, expected);
}

fn topic_created(id: u32) -> Value {
    let service = [
        words(&[0x7a800e0a, 0x100, id, 0x59511722]),
        long(ACCOUNT),
        words(&[0xa2a5371e]),
        long(FORUM),
        words(&[7200, 0x0d999256, 0]),
        string("A very long topi"),
        words(&[0]),
    ]
    .concat();
    let update = [words(&[0x62ba04d9]), service, words(&[1, 1])].concat();
    json!([
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0])
    ]
    .concat())
}

fn no_topics() -> Value {
    json!([
        words(&[0xa9ce6e95, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1])
    ]
    .concat())
}

fn topic_message(id: u32, text: &str, attributes: Value) -> Value {
    let row = set(
        row(channel_value(FORUM), id, attributes),
        "thread",
        json!(NEW_TOPIC),
    );
    set(row, "text", json!(text))
}

fn create_request() -> Bytes {
    [
        words(&[0x2f98c3d5, 1 | 1 << 4]),
        channel(FORUM),
        string("A very long topi"),
        words(&[0]),
        long(0),
    ]
    .concat()
}

fn threaded_text(reply: u32, text: &str, random: i64) -> Bytes {
    [
        words(&[0xfef48f62, 1 | 1 << 7]),
        channel(FORUM),
        words(&[0x75c1ad70, 1, reply, 700]),
        string(text),
        long(random),
    ]
    .concat()
}

#[test]
fn new_topic_messages_create_one_topic_and_move_into_it() {
    let forum = channel_value(FORUM);
    let first = topic_message(1, "A very long topic title", json!([]));
    let second = topic_message(2, "", json!([{"kind":"reply","message":[forum,0,9]}]));
    let moved = |id: u32, text: &str, reply: u32| {
        state(
            forum.clone(),
            id,
            2,
            json!(700),
            json!("PEER_FLOOD"),
            json!([forum, 0, reply]),
            text,
        )
    };
    let cases = vec![case(
        json!({CREATE: [topic_created(700)], TOPICS: [no_topics()], TEXT: ["PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            watch("t", "topic", forum.clone()),
            store(vec![first, second]),
            json!({"op":"events","name":"t","count":2}),
            failed(forum.clone(), 1),
            failed(forum.clone(), 2),
            json!({"op":"rows","ids":[[forum,1,1],[forum,1,2]]}),
        ],
        vec![
            json!([["willMove", NEW_TOPIC, 700], ["didMove", NEW_TOPIC, 700]]),
            json!([moved(1, "A very long topic title", 700), moved(2, "", 9)]),
        ],
        vec![
            (CREATE, vec![create_request()]),
            (
                TOPICS,
                vec![[words(&[0xaf0a4a08]), channel(FORUM), ints(&[700])].concat()],
            ),
            (
                TEXT,
                vec![
                    threaded_text(700, "A very long topic title", 901),
                    threaded_text(9, "", 902),
                ],
            ),
        ],
    )];
    let (mut actual, expected) = run(cases);
    let payload = actual[0]["requests"][CREATE][0].as_array_mut().unwrap();
    let length = payload.len();
    for byte in &mut payload[length - 8..] {
        *byte = json!(0);
    }
    assert_eq!(actual, expected);
}

#[test]
fn deleting_a_message_waiting_for_its_topic_releases_its_album() {
    let forum = channel_value(FORUM);
    let waiting = set(
        set(
            photo(forum.clone(), 1, 7, json!([])),
            "thread",
            json!(NEW_TOPIC),
        ),
        "text",
        json!("A very long topic title"),
    );
    let ready = set(photo(forum.clone(), 2, 7, json!([])), "thread", json!(5));
    let request = album(1 << 7 | 1 << 9, channel(FORUM), &[single(12, 2)]);
    check(vec![case(
        json!({ ALBUM: ["PEER_FLOOD"] }),
        vec![
            watch("c", "count", forum.clone()),
            store(vec![waiting, ready]),
            requested(CREATE, 1),
            store(vec![row(json!(OTHER), 3, json!([]))]),
            failed(json!(OTHER), 3),
            counted(ALBUM),
            json!({"op":"delete","ids":[[forum,1,1]]}),
            failed(forum.clone(), 2),
        ],
        vec![json!(0)],
        vec![(ALBUM, vec![request])],
    )
    .with_text_failures(1)]);
}

#[test]
fn a_failed_topic_creation_strands_every_later_new_topic_message() {
    let forum = channel_value(FORUM);
    let message = |id: u32| topic_message(id, "A very long topic title", json!([]));
    let control = |id: u32| row(json!(OTHER), id, json!([]));
    let stuck = |id: u32| {
        state(
            forum.clone(),
            id,
            1,
            json!(NEW_TOPIC),
            Value::Null,
            Value::Null,
            "A very long topic title",
        )
    };
    check(vec![case(
        json!({ CREATE: ["CHAT_ADMIN_REQUIRED"] }),
        vec![
            store(vec![message(1)]),
            requested(CREATE, 1),
            store(vec![control(3)]),
            failed(json!(OTHER), 3),
            store(vec![message(2)]),
            store(vec![control(4)]),
            failed(json!(OTHER), 4),
            json!({"op":"rows","ids":[[forum,1,1],[forum,1,2]]}),
            counted(CREATE),
        ],
        vec![json!([stuck(1), stuck(2)]), json!(1)],
        vec![],
    )
    .with_text_failures(2)]);
}
