use serde_json::{json, Value};

const GET: &str = "phone.getGroupCall";
const FILE: &str = "upload.getFile";
const JOIN: &str = "phone.getGroupCallJoinAs";
const SEND: &str = "phone.sendGroupCallMessage";
const DONORS: &str = "phone.getGroupCallStars";
const DELETE: &str = "phone.deleteGroupCallMessages";
const REMOVE: &str = "phone.deleteGroupCallParticipantMessages";
const VECTOR: u32 = 0x1cb5c415;
type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(v: i64) -> Bytes {
    v.to_le_bytes().to_vec()
}
fn string(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}
fn call() -> Bytes {
    words(&[0xd8aa840f, 73, 0, 94, 0])
}
fn peer(id: u32) -> Bytes {
    words(&[0xdde8a54c, id, 0, id + 1000, 0])
}
fn scenario(users: &[i64], actions: Value, replies: Value) -> Value {
    json!({"users":users,"call":73,"hash":94,"actions":actions,"replies":replies,"routes":{}})
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-call_broadcast", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn stream() -> Bytes {
    words(&[
        0x9e727aad, 0xefb2b617, 16, 73, 0, 94, 0, 3, 2, 5, 1, VECTOR, 0, 0, VECTOR, 0, VECTOR, 0,
    ])
}
fn lookup() -> Bytes {
    [words(&[0x041845db]), call(), words(&[4])].concat()
}
fn part(video: bool, duration: i64) -> Value {
    if video {
        json!({"op":"video","duration":duration,"time":98765,"channel":6,"quality":2})
    } else {
        json!({"op":"audio","duration":duration,"time":98765})
    }
}
fn request(video: bool, scale: i32) -> Bytes {
    let mut bytes = words(&[0xbe5335be, 0, 0x0598a92a, u32::from(video)]);
    bytes.extend(call());
    bytes.extend(long(98765));
    bytes.extend(scale.to_le_bytes());
    if video {
        bytes.extend(words(&[6, 2]));
    }
    bytes.extend(words(&[0, 0, if video { 524288 } else { 131072 }]));
    bytes
}

#[test]
fn stream_requires_an_active_call_with_a_stream_datacenter() {
    let discarded = words(&[
        0x9e727aad, 0x7780bcb4, 73, 0, 94, 0, 120, VECTOR, 0, 0, VECTOR, 0, VECTOR, 0,
    ]);
    let no_dc = words(&[
        0x9e727aad, 0xefb2b617, 0, 73, 0, 94, 0, 3, 5, 1, VECTOR, 0, 0, VECTOR, 0, VECTOR, 0,
    ]);
    let input = scenario(
        &[],
        json!([{"op":"source"},{"op":"source"},{"op":"source"},{"op":"source"}]),
        json!({(GET):["GROUPCALL_INVALID",discarded,no_dc,stream()],(FILE):[]}),
    );
    assert_eq!(
        batch(vec![input]),
        vec![json!({"trace":[false,false,false,true],"rpc":{(GET):vec![lookup();4],(FILE):[]}})]
    );
}

#[test]
fn audio_and_video_choose_distinct_limits_and_reject_unsupported_durations_locally() {
    let file = [words(&[0x096a18d5, 0xaa963b05, 1]), string("chunk")].concat();
    let input = scenario(
        &[],
        json!([{"op":"source"},part(false,32000),part(true,250),part(false,1000),part(false,500),
        part(true,1000),part(true,500),part(true,32000)]),
        json!({(GET):[stream()],(FILE):vec![file;5]}),
    );
    let data = json!(["data", 7200, b"chunk"]);
    assert_eq!(
        batch(vec![input]),
        vec![json!({
            "trace":[true,["notReady",98.765],["notReady",98.765],data,data,data,data,data],
            "rpc":{(GET):[lookup()],(FILE):[request(false,0),request(false,1),request(true,0),request(true,1),request(true,-5)]}
        })]
    );
}

#[test]
fn missing_join_flood_clock_errors_and_cdn_redirects_have_distinct_retry_statuses() {
    let redirect = words(&[0xf18cda44, 2, 0, 0, 0, VECTOR, 0]);
    let replies = json!([
        "GROUPCALL_JOIN_MISSING",
        "FLOOD_WAIT_60",
        "TIME_TOO_BIG",
        redirect,
        "TIME_INVALID",
        "TIME_TOO_SMALL",
        "VIDEO_CHANNEL_INVALID",
        "OTHER"
    ]);
    let mut inputs = vec![];
    let mut expected = vec![];
    for video in [false, true] {
        let mut actions = vec![json!({"op":"source"})];
        actions.extend(vec![part(video, 500); 8]);
        inputs.push(scenario(
            &[],
            json!(actions),
            json!({(GET):[stream()],(FILE):replies}),
        ));
        expected.push(json!({"trace":[true,["rejoinNeeded",7200],["notReady",7200],["notReady",7200],["notReady",7200],
            ["resyncNeeded",7200],["resyncNeeded",7200],["resyncNeeded",7200],["resyncNeeded",7200]],
            "rpc":{(GET):[lookup()],(FILE):vec![request(video,1);8]}}));
    }
    assert_eq!(batch(inputs), expected);
}

#[test]
fn display_as_cache_stores_peer_ids_per_chat_and_retries_empty_results() {
    let group = [
        words(&[0x41cbf256, 0, 54, 0]),
        string("Forum"),
        words(&[0x37c1011c, 23, 300, 1]),
    ]
    .concat();
    let response = [
        words(&[0xafe5623f, VECTOR, 0]),
        vector(&[group]),
        vector(&[]),
    ]
    .concat();
    let empty = words(&[0xafe5623f, VECTOR, 0, VECTOR, 0, VECTOR, 0]);
    let fetch = json!({"op":"fetch","peer":7});
    let cache = json!({"op":"cache","peer":7});
    let input = scenario(
        &[7, 8],
        json!([cache,fetch,cache,fetch,{"op":"fetch","peer":8},{"op":"clear","peer":7},cache,
        {"op":"cache","peer":8},fetch,cache,fetch,cache,fetch,cache,{"op":"fetch","peer":8}]),
        json!({(JOIN):[response,response,"INVALID",empty,response]}),
    );
    let group_id = (1_i64 << 32) | 54;
    let fresh = json!([[group_id, 23]]);
    let cached = json!([[group_id, null]]);
    let a = [words(&[0xef7c213a]), peer(7)].concat();
    let b = [words(&[0xef7c213a]), peer(8)].concat();
    assert_eq!(
        batch(vec![input]),
        vec![json!({
        "trace":[null,fresh,[group_id],cached,fresh,true,null,[group_id],[],[],[],[],fresh,[group_id],cached],
        "rpc":{(JOIN):[a,b,a,a,a]}})]
    );
}

fn updates(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(rows),
        words(&[VECTOR, 0, VECTOR, 0, 7200, 0]),
    ]
    .concat()
}
fn ack(id: u32, random: i64) -> Bytes {
    updates(&[
        [words(&[0x4e90bfd6, 888]), long(random.wrapping_add(1))].concat(),
        [words(&[0x4e90bfd6, id]), long(random)].concat(),
    ])
}
fn poll() -> Bytes {
    [words(&[0x6f636302]), call()].concat()
}
fn chat(live: bool) -> Value {
    json!({"op":"chat","live":live,"lifetime":42})
}
fn state(field: &str, value: i64) -> Value {
    json!({"op":"state","field":field,"value":value})
}
fn send(author: u32, random: i64, text: &str, stars: Option<i64>) -> Value {
    json!({"op":"send","author":author,"random":random,"text":text,"stars":stars,"admin":false,"bold":[]})
}
fn stars(amount: i64, admin: bool) -> Value {
    json!({"op":"stars","author":7,"admin":admin,"amount":amount,"delay":true})
}
fn send_request(
    flags: u32,
    random: i64,
    text: &str,
    entities: &[Bytes],
    price: Option<i64>,
    sender: Option<u32>,
) -> Bytes {
    [
        words(&[0xb1d11410, flags]),
        call(),
        long(random),
        words(&[0x751f3146]),
        string(text),
        vector(entities),
        price.map(long).unwrap_or_default(),
        sender.map(peer).unwrap_or_default(),
    ]
    .concat()
}
fn snapshot(messages: Value, pins: Value, donors: Value, total: i64, pending: i64) -> Value {
    json!({"messages":messages,"pins":pins,"donors":donors,"total":total,"pending":pending})
}
fn empty() -> Value {
    json!([])
}

#[test]
fn paid_ack_keeps_stable_identity_merges_my_donation_and_hides_only_the_pin() {
    let donors = vector(&[
        words(&[0xee430c85, 9, 0x59511722, 8, 0, 40, 0]),
        words(&[0xee430c85, 8, 0x59511722, 1000, 0, 20, 0]),
        words(&[0xee430c85, 4, 15, 0]),
    ]);
    let feed = [
        words(&[0x9d1dbd26, 75, 0]),
        donors,
        words(&[VECTOR, 0, VECTOR, 0]),
    ]
    .concat();
    let input = scenario(
        &[7, 8, 1000],
        json!([chat(true),state("total",75),{"op":"price","amount":50},
        {"op":"send","author":7,"admin":true,"random":901,"text":"Hi","bold":[[0,2]],"stars":50},
        state("remote",61),{"op":"price","amount":51},state("pins",0)]),
        json!({(DONORS):[feed],(SEND):[ack(61,901)]}),
    );
    let initial = json!([
        [8, 40, true, false, false],
        [1000, 20, false, true, false],
        [null, 15, false, false, true]
    ]);
    let ranked = json!([
        [7, 70, true, true, false],
        [8, 40, true, false, false],
        [null, 15, false, false, true]
    ]);
    let message = json!([[
        "remote",
        61,
        0,
        7,
        true,
        false,
        "Hi",
        [[0, 2, "Bold"]],
        120,
        50
    ]]);
    let request = send_request(
        3,
        901,
        "Hi",
        &[words(&[0xbd610bc9, 0, 2])],
        Some(50),
        Some(7),
    );
    assert_eq!(
        batch(vec![input]),
        vec![json!({"trace":[snapshot(empty(),empty(),initial,75,0),
        snapshot(message.clone(),message.clone(),ranked.clone(),125,0),snapshot(message,empty(),ranked,125,0)],
        "rpc":{(DONORS):[poll()],(SEND):[request]}})]
    );
}

#[test]
fn ordinary_self_send_omits_send_as_and_uses_configured_lifetime() {
    let input = scenario(
        &[1000],
        json!([
            chat(false),
            send(1000, 43, "Hello", None),
            state("remote", 105)
        ]),
        json!({(DONORS):["OTHER"],(SEND):[ack(105,43)]}),
    );
    let sent = snapshot(
        json!([["remote", 105, 0, 1000, false, false, "Hello", [], 42, null]]),
        empty(),
        empty(),
        0,
        0,
    );
    assert_eq!(
        batch(vec![input]),
        vec![
            json!({"trace":[sent],"rpc":{(DONORS):[poll()],(SEND):[send_request(0,43,"Hello",&[],None,None)]}})
        ]
    );
}

fn delayed(id: i64, amount: i64, admin: bool, lifetime: i32, pinned: bool) -> Value {
    let message = json!(["local", id, 0, 7, admin, false, "", [], lifetime, amount]);
    let pins = if pinned {
        json!([["local", id, 1, 7, admin, false, "", [], lifetime, amount]])
    } else {
        empty()
    };
    snapshot(json!([message]), pins, empty(), 0, amount)
}

#[test]
fn delayed_stars_accumulate_in_place_and_cancel_without_a_send() {
    let input = scenario(
        &[7],
        json!([chat(true),{"op":"price","amount":50},stars(30,false),state("pending",30),
        stars(20,true),state("pending",50),stars(50,true),state("pending",100),{"op":"cancel"},{"op":"commit"},state("pending",0)]),
        json!({(DONORS):["GROUPCALL_INVALID"],(SEND):[]}),
    );
    let actual = batch(vec![input]).pop().unwrap();
    let id = actual["trace"][0]["messages"][0][1].as_i64().unwrap();
    assert_eq!(
        actual,
        json!({"trace":[delayed(id,30,false,60,false),delayed(id,50,true,120,true),delayed(id,100,true,300,true),
        snapshot(empty(),empty(),empty(),0,0)],"rpc":{(DONORS):[poll()],(SEND):[]}})
    );
}

#[test]
fn duplicate_commit_sends_once_and_spam_deletion_removes_both_remote_rows() {
    let mut input = scenario(
        &[7],
        json!([chat(true),stars(64,false),state("pending",64),{"op":"commit"},{"op":"commit"},
        state("remote",87),{"op":"delete","id":87,"spam":true},{"op":"wait","method":DELETE,"count":1},state("messages",0)]),
        json!({(DONORS):["GROUPCALL_INVALID"]}),
    );
    let response = updates(&[words(&[0x4e90bfd6, 87, 0, 0])]);
    input["routes"] = json!({(SEND):{"bytes":response,"copies":[[28,20,8]]},(DELETE):{"bytes":updates(&[]),"copies":[]}});
    let actual = batch(vec![input]).pop().unwrap();
    let random = actual["trace"][0]["messages"][0][1].as_i64().unwrap();
    let sent = send_request(3, random, "", &[], Some(64), Some(7));
    let deletion = [words(&[0xf64f54f7, 1]), call(), vector(&[words(&[87])])].concat();
    let donors = json!([[7, 64, true, true, false]]);
    let posted = snapshot(
        json!([["remote", 87, 0, 7, false, false, "", [], 120, 64]]),
        json!([["remote", 87, 1, 7, false, false, "", [], 120, 64]]),
        donors.clone(),
        64,
        0,
    );
    assert_eq!(
        actual,
        json!({"trace":[delayed(random,64,false,120,true),posted,1,snapshot(empty(),empty(),donors,64,0)],
        "rpc":{(DONORS):[poll()],(SEND):[sent],(DELETE):[deletion]}})
    );
}

#[test]
fn removing_one_author_preserves_the_other_message_and_pin_and_does_not_refund_stars() {
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for spam in [false, true] {
        let mut actions = vec![chat(true)];
        let mut answers = Vec::new();
        let mut requests = Vec::new();
        let mut messages = Vec::new();
        let mut trace = Vec::new();
        for (stable, (author, random, remote, total)) in
            [(7, 1, 70, 25), (8, 2, 80, 50), (7, 3, 90, 75)]
                .into_iter()
                .enumerate()
        {
            actions.extend([
                send(author, random, "post", Some(25)),
                state("remote", i64::from(remote)),
            ]);
            answers.push(ack(remote, random));
            requests.push(send_request(3, random, "post", &[], Some(25), Some(author)));
            messages.push(json!([
                "remote",
                remote,
                stable,
                author,
                false,
                false,
                "post",
                [],
                60,
                25
            ]));
            trace.push(snapshot(
                json!(messages),
                json!(messages),
                json!([[author, total, true, true, false]]),
                total,
                0,
            ));
        }
        actions.extend([
            json!({"op":"removeAuthor","author":7,"spam":spam}),
            json!({"op":"wait","method":REMOVE,"count":1}),
            state("messages", 1),
        ]);
        let mut input = scenario(
            &[7, 8],
            json!(actions),
            json!({(DONORS):["GROUPCALL_INVALID"],(SEND):answers}),
        );
        input["routes"] = json!({(REMOVE):{"bytes":updates(&[]),"copies":[]}});
        inputs.push(input);
        let remaining = json!([messages[1]]);
        trace.extend([
            json!(1),
            snapshot(
                remaining.clone(),
                remaining,
                json!([[7, 75, true, true, false]]),
                75,
                0,
            ),
        ]);
        let deletion = [words(&[0x1dbfeca0, u32::from(spam)]), call(), peer(7)].concat();
        expected.push(
            json!({"trace":trace,"rpc":{(DONORS):[poll()],(SEND):requests,(REMOVE):[deletion]}}),
        );
    }
    assert_eq!(batch(inputs), expected);
}
