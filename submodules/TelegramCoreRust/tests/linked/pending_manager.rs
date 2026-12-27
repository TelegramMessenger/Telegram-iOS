use crate::common::batch;
use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const FORWARD: &str = "messages.forwardMessages";
const ALBUM: &str = "messages.sendMultiMedia";
const INLINE: &str = "messages.sendInlineBotResult";
const SCREENSHOT: &str = "messages.sendScreenshotNotification";
const UPLOAD: &str = "messages.uploadMedia";
const ACCOUNT: u64 = 1000;
const PEER: u64 = 1301;
const OTHER: u64 = 1302;
const CLOUD: u32 = 0;
const LOCAL: u32 = 1;
const EPHEMERAL: u32 = 8;
const UNSENT: u32 = 1;
const FAILED: u32 = 2;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: u64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn tl_bytes(bytes: &[u8]) -> Vec<u8> {
    assert!(bytes.len() < 254);
    let mut result = vec![bytes.len() as u8];
    result.extend_from_slice(bytes);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn tl_string(text: &str) -> Vec<u8> {
    tl_bytes(text.as_bytes())
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn input_peer(peer: u64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(peer), long(peer + 1000)])
}

fn text_request(peer: u64, text: &str, random: u64, flags: u32) -> Vec<u8> {
    wire([
        words(&[0xfef48f62, flags]),
        input_peer(peer),
        tl_string(text),
        long(random),
    ])
}

fn sent_updates(entries: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x74ae4240]),
        vector(entries),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}

fn server_message(id: u32, text: &str) -> Vec<u8> {
    wire([
        words(&[0x1f2b0afd, 0xf901a47e, 0x2102, 0, id, 0x59511722]),
        long(ACCOUNT),
        words(&[0x59511722]),
        long(PEER),
        words(&[7200]),
        tl_string(text),
        words(&[1, 1]),
    ])
}

fn id(peer: u64, id: u32, namespace: u32) -> Value {
    json!({"peer":peer,"id":id,"namespace":namespace})
}

fn key(peer: u64, id: u32, namespace: u32) -> Value {
    json!([peer, namespace, id])
}

fn local(id_value: u32) -> Value {
    id(PEER, id_value, LOCAL)
}

fn action(op: &str, mut details: Value) -> Value {
    details["op"] = json!(op);
    details
}

fn pending(peer: u64, id: u32, random: u64, text: &str, attributes: Value) -> Value {
    json!({"peer":peer,"id":id,"namespace":LOCAL,"date":7000+id,"author":ACCOUNT,"flags":UNSENT,
        "random":random,"infoFlags":0,"acknowledged":false,"text":text,"attributes":attributes,"media":[]})
}

fn store(rows: Vec<Value>) -> Value {
    action("store", json!({"rows":rows}))
}

fn reply(peer: u64, number: u32, subject: Value) -> Value {
    json!({"kind":"reply","message":id(peer,number,CLOUD),"quoted":false,"subject":subject})
}

fn rows(ids: Vec<Value>, fields: &[&str]) -> Value {
    action("rows", json!({"ids":ids,"fields":fields}))
}

fn failed(id: Value) -> Value {
    action(
        "waitRow",
        json!({"message":id,"flags":FAILED,"fields":["flags","text","date","error"]}),
    )
}

fn failed_row(id: u32, text: &str, error: &str) -> Value {
    json!({"flags":FAILED,"text":text,"date":7000+id,"error":error})
}

fn count(peer: u64, count: Option<u32>) -> Value {
    action("count", json!({"peer":peer,"count":count}))
}

fn requests(method: &str) -> Value {
    action("requests", json!({"method":method}))
}

fn events(name: &str, minimum: u32) -> Value {
    action("events", json!({"name":name,"minimum":minimum}))
}

fn status(running: Option<bool>, progress_bits: Option<u32>, failure: Option<&str>) -> Value {
    json!({"running":running,"progressBits":progress_bits,"failure":failure})
}

fn paid(price: u32, postponed: bool) -> Value {
    json!({"kind":"paid","value":price,"nanos":0,"postponed":postponed})
}

fn contract(
    users: &[u64],
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    let methods: Vec<_> = payloads.as_object().unwrap().keys().collect();
    (
        json!({"users":users,"replies":replies,"actions":actions,"methods":methods}),
        json!({"trace":trace,"payloads":payloads}),
    )
}

fn check_with(cases: impl IntoIterator<Item = (Value, Value)>, normalize: impl Fn(&mut Value)) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let mut actual = batch("linked-pending_manager", &inputs);
    for observation in &mut actual {
        normalize(observation);
    }
    assert_eq!(actual, expected);
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    check_with(cases, |_| {});
}

fn sorted_payloads(payloads: &[Vec<u8>]) -> Value {
    let mut ordered = payloads.to_vec();
    ordered.sort();
    json!(ordered)
}

fn sort_observed_payloads(observed: &mut Value, method: &str) {
    let mut payloads: Vec<Vec<u8>> =
        serde_json::from_value(observed["payloads"][method].take()).unwrap();
    payloads.sort();
    observed["payloads"][method] = json!(payloads);
}

#[test]
fn cross_peer_todo_reply_delivers_the_canonical_message_and_resolves_correlation() {
    let mut row = pending(
        PEER,
        21,
        701,
        "Bold text",
        json!([
            reply(OTHER,15,json!({"kind":"todo","id":17})),{"kind":"notification","flags":1},{"kind":"content","flags":1},
            {"kind":"bold","start":0,"end":4},{"kind":"sendAs","peer":ACCOUNT},{"kind":"effect","id":901}
        ]),
    );
    row["correlation"] = json!(7001);
    let updates = sent_updates(&[
        wire([words(&[0x4e90bfd6, 81]), long(701)]),
        server_message(81, "canonical"),
    ]);
    let request = wire([
        words(&[0xfef48f62, 0x000420ab]),
        input_peer(PEER),
        words(&[0x75c1ad70, 66, 15]),
        input_peer(OTHER),
        words(&[17]),
        tl_string("Bold text"),
        long(701),
        vector(&[words(&[0xbd610bc9, 0, 4])]),
        words(&[0x7da07ec9]),
        long(901),
    ]);
    check([contract(
        &[ACCOUNT, PEER, OTHER],
        json!({(TEXT):[updates]}),
        vec![
            action(
                "watch",
                json!({"event":"delivery","name":"delivery","peer":PEER}),
            ),
            action(
                "closeHistory",
                json!({"peer":PEER,"namespace":CLOUD,"first":1,"last":81}),
            ),
            store(vec![row]),
            events("delivery", 1),
            action("correlation", json!({"id":7001})),
            rows(
                vec![local(21), id(PEER, 81, CLOUD)],
                &["id", "text", "date", "unsent", "failed"],
            ),
        ],
        vec![
            json!(true),
            json!(true),
            json!([[{"id":key(PEER,81,CLOUD),"silent":true,"pendingProcessing":false}]]),
            key(PEER, 81, CLOUD),
            json!([null,{"id":key(PEER,81,CLOUD),"text":"canonical","date":7200,"unsent":false,"failed":false}]),
        ],
        json!({(TEXT):[request]}),
    )]);
}

#[test]
fn an_expired_reference_retries_once_and_reports_the_final_premium_failure() {
    let code = "PRIVACY_PREMIUM_REQUIRED";
    let reason = "nonPremiumMessagesForbidden";
    let request = text_request(PEER, "Retry", 702, 128);
    check_with(
        [contract(
            &[ACCOUNT, PEER],
            json!({(TEXT):["FILE_REFERENCE_EXPIRED",code]}),
            vec![
                action(
                    "watch",
                    json!({"event":"failure","name":"failure","peer":PEER,"scheduled":false}),
                ),
                action(
                    "watch",
                    json!({"event":"status","name":"status","message":local(22)}),
                ),
                store(vec![pending(PEER, 22, 702, "Retry", json!([]))]),
                events("failure", 1),
                failed(local(22)),
                count(PEER, None),
                events("status", 1),
            ],
            vec![
                json!(true),
                json!([code]),
                failed_row(22, "Retry", code),
                json!({}),
                json!([
                    status(None, None, None),
                    status(Some(true), Some(0), None),
                    status(Some(true), Some(0), Some(reason)),
                    status(None, None, Some(reason))
                ]),
            ],
            json!({(TEXT):vec![request;2]}),
        )],
        |actual| {
            let journal = actual["trace"][4].as_array().unwrap();
            let active = journal
                .iter()
                .find(|state| **state == status(Some(true), Some(0), None))
                .unwrap();
            let mapped = journal
                .iter()
                .find(|state| **state == status(Some(true), Some(0), Some(reason)))
                .unwrap();
            actual["trace"][4] = json!([
                journal.first().unwrap(),
                active,
                mapped,
                journal.last().unwrap()
            ]);
        },
    );
}

#[test]
fn typing_drafts_park_same_peer_sends_and_deleting_a_parked_row_cancels_it() {
    let other_error = "MESSAGE_ID_INVALID";
    let kept_error = "PEER_FLOOD";
    let start_draft = action(
        "draft",
        json!({"peer":PEER,"entry":{"id":900,"namespace":CLOUD,"author":PEER,
        "clockOffset":0,"text":"incoming draft","stopped":false}}),
    );
    let other_request = text_request(OTHER, "other", 705, 128);
    let kept_request = text_request(PEER, "keep", 703, 128);
    let running = |number| action("status", json!({"message":local(number),"running":true}));
    check([contract(
        &[ACCOUNT, PEER, OTHER],
        json!({(TEXT):[other_error,kept_error]}),
        vec![
            start_draft,
            store(vec![
                pending(PEER, 23, 703, "keep", json!([])),
                pending(PEER, 24, 704, "remove", json!([])),
                pending(OTHER, 25, 705, "other", json!([])),
            ]),
            running(23),
            running(24),
            failed(id(OTHER, 25, LOCAL)),
            requests(TEXT),
            rows(vec![local(23), local(24)], &["unsent"]),
            action("delete", json!({"ids":[local(24)]})),
            count(PEER, Some(1)),
            action("draft", json!({"peer":PEER,"entry":null})),
            failed(local(23)),
            rows(vec![local(24)], &["flags"]),
        ],
        vec![
            json!(true),
            json!(true),
            status(Some(true), Some(0), None),
            status(Some(true), Some(0), None),
            failed_row(25, "other", other_error),
            json!([other_request]),
            json!([{"unsent":true},{"unsent":true}]),
            json!(true),
            json!({(PEER.to_string()):1}),
            json!(true),
            failed_row(23, "keep", kept_error),
            json!([null]),
        ],
        json!({(TEXT):[other_request,kept_request]}),
    )]);
}

fn photo(id: u64) -> Value {
    json!({"kind":"cloudPhoto","id":id,"hash":id+500,"namespace":0,"dc":2,"spec":"m","size":3,
        "reference":[1,2],"width":10,"height":20})
}

fn input_photo(id: u64) -> Vec<u8> {
    wire([
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        tl_bytes(&[1, 2]),
    ])
}

#[test]
fn album_retries_one_indexed_expired_reference_and_persists_failure_for_both_rows() {
    let mut first = pending(
        PEER,
        31,
        731,
        "one",
        json!([
            reply(OTHER,40,json!({"kind":"poll","option":[6]})),{"kind":"notification","flags":1},
            {"kind":"invert"},paid(7,false),{"kind":"bold","start":0,"end":3}
        ]),
    );
    let mut second = pending(PEER, 32, 732, "two", json!([]));
    first["group"] = json!(77);
    second["group"] = json!(77);
    first["media"] = json!([photo(201)]);
    second["media"] = json!([photo(202)]);
    let a = wire([
        words(&[0x1cc6e91f, 1]),
        input_photo(201),
        long(731),
        tl_string("one"),
        vector(&[words(&[0xbd610bc9, 0, 3])]),
    ]);
    let b = wire([
        words(&[0x1cc6e91f, 0]),
        input_photo(202),
        long(732),
        tl_string("two"),
    ]);
    let request = wire([
        words(&[0x1bf89d74, 0x2100a1]),
        input_peer(PEER),
        words(&[0x75c1ad70, 130, 40]),
        input_peer(OTHER),
        tl_bytes(&[6]),
        vector(&[a, b]),
        long(14),
    ]);
    let error = "FILE_REFERENCE_1_EXPIRED";
    check([contract(
        &[ACCOUNT, PEER, OTHER],
        json!({(ALBUM):[error,error]}),
        vec![
            store(vec![first, second]),
            failed(local(31)),
            failed(local(32)),
        ],
        vec![
            json!(true),
            failed_row(31, "one", error),
            failed_row(32, "two", error),
        ],
        json!({(ALBUM):vec![request;2],(UPLOAD):[]}),
    )]);
}

fn forward_source(number: u32, namespace: u32) -> Value {
    json!({"kind":"forwardSource","message":id(OTHER,number,namespace)})
}

#[test]
fn forwarding_separates_ephemeral_sources_and_keeps_album_members_in_order() {
    let mut first = pending(
        PEER,
        41,
        741,
        "one",
        json!([
            forward_source(61,CLOUD),{"kind":"forwardOptions","hideNames":true,"hideCaptions":true},
            {"kind":"forwardVideo","timestamp":22}
        ]),
    );
    let mut second = pending(PEER, 42, 742, "two", json!([forward_source(62, CLOUD)]));
    let ephemeral = pending(
        PEER,
        43,
        743,
        "three",
        json!([forward_source(63, EPHEMERAL)]),
    );
    first["group"] = json!(71);
    second["group"] = json!(71);
    let first_batch = wire([
        words(&[0x13704a7c, 0x101900]),
        input_peer(OTHER),
        vector(&[words(&[61]), words(&[62])]),
        vector(&[long(741), long(742)]),
        input_peer(PEER),
        words(&[22]),
    ]);
    let second_batch = wire([
        words(&[0x13704a7c, 1 << 25]),
        input_peer(OTHER),
        vector(&[words(&[63])]),
        vector(&[long(743)]),
        input_peer(PEER),
    ]);
    let error = "CHAT_SEND_PLAIN_FORBIDDEN";
    check_with(
        [contract(
            &[ACCOUNT, PEER, OTHER],
            json!({(FORWARD):[error,error]}),
            vec![
                store(vec![first, second, ephemeral]),
                failed(local(41)),
                failed(local(42)),
                failed(local(43)),
            ],
            vec![
                json!(true),
                failed_row(41, "one", error),
                failed_row(42, "two", error),
                failed_row(43, "three", error),
            ],
            json!({(FORWARD):sorted_payloads(&[first_batch,second_batch]),(TEXT):[]}),
        )],
        |actual| sort_observed_payloads(actual, FORWARD),
    );
}

#[test]
fn inline_results_and_screenshots_use_story_replies_and_missing_peer_fallbacks() {
    let story = json!({"kind":"replyStory","peer":OTHER,"id":60});
    let missing = json!({"kind":"replyStory","peer":1303,"id":61});
    let shot = json!([{"kind":"screenshot"}]);
    let inline = pending(
        PEER,
        51,
        751,
        "bot",
        json!([
            {"kind":"inline","query":950,"id":"game","hideVia":true},story,{"kind":"sendAs","peer":ACCOUNT}
        ]),
    );
    let mut screenshot = pending(PEER, 52, 752, "", json!([story]));
    let mut fallback = pending(PEER, 53, 753, "", json!([missing]));
    screenshot["media"] = shot.clone();
    fallback["media"] = shot;
    let story_reply = wire([words(&[0x5881323a]), input_peer(OTHER), words(&[60])]);
    let inline_request = wire([
        words(&[0xc0cf7646, 0x2881]),
        input_peer(PEER),
        story_reply.clone(),
        long(751),
        long(950),
        tl_string("game"),
        words(&[0x7da07ec9]),
    ]);
    let screenshot_request = wire([
        words(&[0xa1405817]),
        input_peer(PEER),
        story_reply,
        long(752),
    ]);
    let fallback_request = wire([
        words(&[0xa1405817]),
        input_peer(PEER),
        words(&[0x75c1ad70, 0, 0]),
        long(753),
    ]);
    let inline_error = "QUERY_ID_INVALID";
    let screenshot_error = "MESSAGE_ID_INVALID";
    check_with(
        [contract(
            &[ACCOUNT, PEER, OTHER],
            json!({(INLINE):[inline_error],(SCREENSHOT):[screenshot_error,screenshot_error]}),
            vec![
                store(vec![inline, screenshot, fallback]),
                failed(local(51)),
                failed(local(52)),
                failed(local(53)),
            ],
            vec![
                json!(true),
                failed_row(51, "bot", inline_error),
                failed_row(52, "", screenshot_error),
                failed_row(53, "", screenshot_error),
            ],
            json!({(INLINE):[inline_request],(SCREENSHOT):sorted_payloads(&[screenshot_request,fallback_request]),(TEXT):[]}),
        )],
        |actual| sort_observed_payloads(actual, SCREENSHOT),
    );
}

#[test]
fn postponed_paid_queue_waits_for_its_own_peer_and_clears_the_action_after_sending() {
    let request = wire([text_request(PEER, "paid", 754, 0x200080), long(9)]);
    let error = "BALANCE_TOO_LOW";
    let row = pending(PEER, 54, 754, "paid", json!([paid(9, true)]));
    check([contract(
        &[ACCOUNT, PEER, OTHER],
        json!({(TEXT):[error]}),
        vec![
            action("startPaidWorker", json!({})),
            store(vec![row]),
            action("paidActions", json!({"message":local(54)})),
            requests(TEXT),
            count(PEER, Some(1)),
            action("paidAction", json!({"message":local(54)})),
            action("forcePaid", json!({"peer":OTHER})),
            requests(TEXT),
            action("forcePaid", json!({"peer":PEER})),
            failed(local(54)),
            action("paidActions", json!({"empty":true})),
            count(PEER, None),
        ],
        vec![
            json!(true),
            json!([{"id":key(PEER,54,LOCAL),"postponedPaid":true}]),
            json!([]),
            json!({(PEER.to_string()):1}),
            json!(true),
            json!([]),
            failed_row(54, "paid", error),
            json!([]),
            json!({}),
        ],
        json!({(TEXT):[request]}),
    )]);
}
