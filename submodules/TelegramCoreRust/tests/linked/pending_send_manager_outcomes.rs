use crate::common::batch;
use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const FORWARD: &str = "messages.forwardMessages";
const PART: &str = "upload.saveFilePart";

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

fn user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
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
    (
        batch("linked-pending_send_manager_outcomes", &inputs),
        expected,
    )
}

fn check(cases: Vec<Case>) {
    let (actual, expected) = run(cases);
    if actual != expected {}
    assert_eq!(actual, expected);
}

fn latest(name: &str, value: Value) -> Value {
    json!({"op":"latest","name":name,"value":value})
}

fn sent(id: u32, peer: i64, server: u32) -> Value {
    let update_id = [words(&[0x4e90bfd6, server]), long(900 + i64::from(id))].concat();
    let message = [
        words(&[0x1f2b0afd, 0xf901a47e, 0x102, 0, server, 0x59511722]),
        long(ACCOUNT),
        words(&[0x59511722]),
        long(peer),
        words(&[7200]),
        string(&format!("m{id}")),
        words(&[1, 1]),
    ]
    .concat();
    json!([
        words(&[0x74ae4240]),
        vector(&[update_id, message]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0])
    ]
    .concat())
}

#[test]
fn server_errors_map_to_failure_reasons() {
    let codes = [
        ("BALANCE_TOO_LOW", Some("starsBalanceTooLow")),
        ("PEER_FLOOD", Some("flood")),
        ("SENDING_TOO_FAST", Some("sendingTooFast")),
        ("USER_BANNED_IN_CHANNEL", Some("publicBan")),
        ("CHAT_SEND_PHOTOS_FORBIDDEN", Some("mediaRestricted")),
        ("SLOWMODE_WAIT_10", Some("slowmodeActive")),
        ("SCHEDULE_TOO_MUCH", Some("tooMuchScheduled")),
        ("VOICE_MESSAGES_FORBIDDEN", Some("voiceMessagesForbidden")),
        (
            "PRIVACY_PREMIUM_REQUIRED",
            Some("nonPremiumMessagesForbidden"),
        ),
        ("CHAT_SEND_PLAIN_OTHER", None),
    ];
    let mut actions = vec![
        watch("e", "errors", json!(USER)),
        watch("r", "reasons", json!(USER)),
    ];
    for (index, _) in codes.iter().enumerate() {
        let id = index as u32 + 1;
        actions.push(store(vec![text(id)]));
        actions.push(failed(json!(USER), id));
    }
    actions.push(json!({"op":"events","name":"r","count":9}));
    actions.push(journal("e"));
    let errors: Vec<&str> = codes.iter().map(|(code, _)| *code).collect();
    let reasons: Vec<&str> = codes.iter().filter_map(|(_, reason)| *reason).collect();
    check(vec![case(
        json!({ TEXT: errors }),
        actions,
        vec![json!(reasons), json!(errors)],
        vec![],
    )]);
}

#[test]
fn summary_subscribers_are_removed_one_at_a_time() {
    let mut actions = vec![
        watch("d", "delivery", json!(USER)),
        watch("e", "errors", json!(USER)),
        watch("r", "errors", json!(USER)),
        watch("t", "topic", json!(USER)),
        status("s", 1),
        json!({"op":"events","name":"s","count":1}),
    ];
    for (index, name) in ["r", "d", "e"].iter().enumerate() {
        actions.push(json!({"op":"unwatch","name":name}));
        let sync = format!("s{index}");
        actions.push(status(&sync, 1));
        actions.push(json!({"op":"events","name":sync,"count":1}));
    }
    actions.extend([
        watch("late", "errors", json!(USER)),
        store(vec![text(1)]),
        failed(json!(USER), 1),
        json!({"op":"events","name":"late","count":1}),
        journal("e"),
        journal("t"),
    ]);
    let empty = json!([[null, null, null]]);
    check(vec![case(
        json!({ TEXT: ["PEER_FLOOD"] }),
        actions,
        vec![
            empty.clone(),
            empty.clone(),
            empty.clone(),
            empty,
            json!(["PEER_FLOOD"]),
            json!([]),
            json!([]),
        ],
        vec![],
    )]);
}

#[test]
fn a_sent_paid_message_moves_to_the_cloud_and_is_reported() {
    let paid = set(
        row(json!(USER), 1, json!([{"kind":"paid","value":5}])),
        "correlation",
        json!(77),
    );
    let request = [
        words(&[0xfef48f62, 1 << 7 | 1 << 21]),
        user(USER),
        string("m1"),
        long(901),
        long(5),
    ]
    .concat();
    check(vec![case(
        json!({ TEXT: [sent(1, USER, 500)] }),
        vec![
            json!({"op":"stars"}),
            watch("d", "delivery", json!(USER)),
            status("s", 1),
            store(vec![paid]),
            json!({"op":"events","name":"d","count":1}),
            latest("s", json!([null, null, null])),
            journal("d"),
            json!({"op":"correlation","id":77}),
            json!({"op":"rows","ids":[[USER,1,1],[USER,0,500]]}),
        ],
        vec![
            json!([[[[USER, 1, 1], false, false]]]),
            json!([[[[USER, 1, 1], false, false]]]),
            json!([USER, 0, 500]),
            json!([{"id":[USER,1,1],"flags":0,"text":"m1","date":7200,"thread":null,"error":null,"replyTo":null,"forwardAuthor":null},null]),
        ],
        vec![(TEXT, vec![request])],
    )]);
}

#[test]
fn drafts_do_not_gate_scheduled_cloud_messages_or_saved_messages() {
    let scheduled = set(text(1), "id", json!([USER, 3, 1]));
    let saved = row(json!(ACCOUNT), 2, json!([]));
    check(vec![case(
        json!({TEXT: ["PEER_FLOOD","PEER_FLOOD"]}),
        vec![
            draft(USER, true),
            draft(ACCOUNT, true),
            store(vec![scheduled]),
            json!({"op":"waitRow","id":[USER,3,1],"flags":2}),
            store(vec![saved]),
            failed(json!(ACCOUNT), 2),
        ],
        vec![],
        vec![(TEXT, vec![text_request(USER, 1), text_request(ACCOUNT, 2)])],
    )]);
}

fn grouped(peer: i64, id: u32, group: i64) -> Value {
    photo(json!(peer), id, group, json!([]))
}

#[test]
fn clearing_one_draft_drains_only_its_peer_and_thread() {
    let thread = |row: Value| set(row, "thread", json!(5));
    let mut actions = vec![
        draft(USER, true),
        draft(OTHER, true),
        json!({"op":"draft","peer":USER,"thread":5,"on":true}),
        store(vec![
            text(1),
            grouped(USER, 2, 7),
            grouped(USER, 3, 7),
            forwarded(4, USER, json!([OTHER, 0, 44])),
            thread(text(5)),
            thread(grouped(USER, 6, 8)),
            row(json!(OTHER), 7, json!([])),
            grouped(OTHER, 8, 9),
        ]),
        store(vec![row(json!(SYNC), 20, json!([]))]),
        failed(json!(SYNC), 20),
        draft(USER, false),
    ];
    actions.extend([1, 3].map(|id| failed(json!(USER), id)));
    actions.push(json!({"op":"waitRow","id":[USER,1,4],"flags":0}));
    actions.extend([
        store(vec![row(json!(SYNC), 21, json!([]))]),
        failed(json!(SYNC), 21),
        counted(TEXT),
        counted(ALBUM),
        draft(OTHER, false),
        failed(json!(OTHER), 8),
        json!({"op":"draft","peer":USER,"thread":5,"on":false}),
        failed(json!(USER), 5),
        failed(json!(USER), 6),
    ]);
    check(vec![case(
        json!({
            TEXT: ["PEER_FLOOD","PEER_FLOOD","PEER_FLOOD","PEER_FLOOD","PEER_FLOOD"],
            ALBUM: ["PEER_FLOOD","PEER_FLOOD","PEER_FLOOD"],
            "messages.forwardMessages": [sent(4, USER, 600)]
        }),
        actions,
        vec![json!(3), json!(1)],
        vec![],
    )]);
}

#[test]
fn an_album_member_without_a_random_id_fails_the_album() {
    let anonymous = set(grouped(USER, 2, 7), "random", Value::Null);
    check(vec![case(
        json!({}),
        vec![
            store(vec![grouped(USER, 1, 7), anonymous]),
            failed(json!(USER), 1),
            failed(json!(USER), 2),
            counted(ALBUM),
        ],
        vec![json!(0)],
        vec![],
    )]);
}

#[test]
fn deleting_every_waiting_album_member_sends_nothing() {
    let member = |id: u32, resource: i64| set(local(id, "localPhoto", resource), "group", json!(7));
    check(vec![case(
        json!({}),
        vec![
            resource(72),
            resource(73),
            resource(74),
            store(vec![
                grouped(USER, 1, 7),
                member(2, 72),
                member(3, 73),
                member(4, 74),
            ]),
            requested(PART, 1),
            json!({"op":"delete","ids":[[USER,1,1],[USER,1,3],[USER,1,4]]}),
            store(vec![row(json!(SYNC), 20, json!([]))]),
            failed(json!(SYNC), 20),
            json!({"op":"delete","ids":[[USER,1,2]]}),
            store(vec![row(json!(SYNC), 21, json!([]))]),
            failed(json!(SYNC), 21),
            counted(ALBUM),
        ],
        vec![json!(0)],
        vec![],
    )
    .with_text_failures(2)]);
}

#[test]
fn a_forwarded_message_keeps_its_forward_header_when_moved_into_a_new_topic() {
    let forum = json!({"channel":2003});
    let new_topic = i32::MAX - 1;
    let message = set(
        set(row(forum.clone(), 1, json!([])), "thread", json!(new_topic)),
        "forwardAuthor",
        json!(OTHER),
    );
    let service = [
        words(&[0x7a800e0a, 0x100, 700, 0x59511722]),
        long(ACCOUNT),
        words(&[0xa2a5371e]),
        long(2003),
        words(&[7200, 0x0d999256, 0]),
        string("m1"),
        words(&[0]),
    ]
    .concat();
    let update = [words(&[0x62ba04d9]), service, words(&[1, 1])].concat();
    let created = json!([
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0])
    ]
    .concat());
    let topics = json!([
        words(&[0xa9ce6e95, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1])
    ]
    .concat());
    let mut case = case(
        json!({"messages.createForumTopic": [created], "messages.getForumTopicsByID": [topics], TEXT: ["PEER_FLOOD"]}),
        vec![
            store(vec![message]),
            failed(forum.clone(), 1),
            json!({"op":"rows","ids":[[forum,1,1]]}),
        ],
        vec![
            json!([{"id":[forum,1,1],"flags":2,"text":"m1","date":7001,"thread":700,
            "error":"PEER_FLOOD","replyTo":[forum,0,700],"forwardAuthor":OTHER}]),
        ],
        vec![],
    );
    case.input["channels"] = json!([{"id":2003,"flags":["forum","creator"]}]);
    check(vec![case]);
}
