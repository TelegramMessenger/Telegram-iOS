use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const PUBLIC: i64 = 30;
const HASHLESS: i64 = 40;
const UNKNOWN: i64 = 99;
const CLOUD: i32 = 0;
const EPHEMERAL: i32 = 7;
const ANCHORED: i32 = 8;
const REPORT: &str = "messages.report";
const EPHEMERAL_REPORT: &str = "ephemeral.reportMessage";
const STORIES: &str = "stories.report";
const AD: &str = "messages.reportSponsoredMessage";
const DELIVERY: &str = "messages.reportMessagesDelivery";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn string(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[i32]) -> Bytes {
    vector(
        &values
            .iter()
            .map(|x| x.to_le_bytes().to_vec())
            .collect::<Vec<_>>(),
    )
}

fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn user(id: i64, access: &str) -> Value {
    json!({"id": id, "access": access})
}

fn message(peer_id: i64, namespace: i32, id: i32, ephemeral: bool) -> Value {
    json!({"id": [peer_id, namespace, id], "ephemeral": if ephemeral { json!(1000) } else { Value::Null }})
}

fn content(subject: Value, option: Option<&[u8]>, comment: Option<&str>) -> Value {
    json!({"do": "content", "subject": subject, "option": option, "comment": comment})
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-msglast_reports",
        &[json!({
            "users": [user(ANN, "personal"), user(BOB, "personal"), user(PUBLIC, "public"), user(HASHLESS, "none")],
            "messages": [
                message(ANN, CLOUD, 1, false),
                message(ANN, EPHEMERAL, 2, true),
                message(ANN, ANCHORED, 3, true),
                message(ANN, EPHEMERAL, 4, false),
                message(BOB, EPHEMERAL, 5, true),
            ],
            "replies": replies,
            "actions": actions,
            "methods": [REPORT, EPHEMERAL_REPORT, STORIES, AD, DELIVERY],
        })],
    )
    .remove(0)
}

fn completed(value: Value) -> Value {
    json!([value, "completed"])
}

fn failed(kind: &str) -> Value {
    json!([["error", kind]])
}

#[test]
fn ephemeral_messages_are_reported_one_by_one_after_a_locally_chosen_reason() {
    let ids = |ids: Value| json!({"kind": "messages", "ids": ids});
    let both = || ids(json!([[ANN, EPHEMERAL, 2], [ANN, ANCHORED, 3]]));
    let reported = words(&[0x8db33c4b]);
    let observed = run(
        json!({EPHEMERAL_REPORT: [reported, reported, "MESSAGE_ID_REQUIRED", reported]}),
        vec![
            content(both(), None, None),
            content(both(), Some(b"other"), None),
            content(both(), Some(b"spam"), None),
            content(
                ids(json!([[ANN, EPHEMERAL, 2]])),
                Some(b"other"),
                Some("why"),
            ),
            content(
                ids(json!([[ANN, EPHEMERAL, 4], [ANN, EPHEMERAL, 77]])),
                Some(b"spam"),
                None,
            ),
            content(ids(json!([[UNKNOWN, EPHEMERAL, 2]])), Some(b"spam"), None),
            content(
                ids(json!([[ANN, ANCHORED, 3], [ANN, EPHEMERAL, 4]])),
                Some(b"violence"),
                None,
            ),
        ],
    );
    let options = [
        ("Spam", "spam"),
        ("Violence", "violence"),
        ("Pornography", "pornography"),
        ("Child Abuse", "child_abuse"),
        ("Illegal Drugs", "illegal_drugs"),
        ("Personal Details", "personal_details"),
        ("Other", "other"),
    ]
    .map(|(title, value)| json!([title, value.as_bytes()]));
    assert_eq!(
        observed["trace"],
        json!([
            [
                ANN,
                true,
                completed(json!(["options", "Report", options, true]))
            ],
            [
                ANN,
                true,
                completed(json!(["comment", false, b"other".to_vec()]))
            ],
            [ANN, true, completed(json!("reported"))],
            [ANN, true, failed("generic")],
            [ANN, true, failed("generic")],
            [UNKNOWN, true, failed("generic")],
            [ANN, true, completed(json!("reported"))],
        ])
    );
    let call = |id: u32, option: &str, comment: &str| {
        [
            words(&[0x8704f2bf]),
            peer(ANN),
            words(&[id]),
            string(option),
            string(comment),
        ]
        .concat()
    };
    assert_eq!(
        observed["requests"][EPHEMERAL_REPORT],
        json!([
            call(2, "spam", ""),
            call(3, "spam", ""),
            call(2, "other", "why"),
            call(3, "violence", ""),
        ])
    );
    assert_eq!(observed["requests"][REPORT], json!([]));
}

#[test]
fn cloud_reports_follow_the_subject_and_translate_the_server_questions() {
    let option =
        |text: &str, value: &[u8]| [words(&[0x7903e3d9]), string(text), blob(value)].concat();
    let choose = [
        words(&[0xf0e4e0b6]),
        string("Why?"),
        vector(&[option("Spam", &[1]), option("Fake", &[2, 3])]),
    ]
    .concat();
    let ask = |flags: u32| [words(&[0x6f09ac31, flags]), blob(&[9, 8])].concat();
    let reported = words(&[0x8db33c4b]);
    let observed = run(
        json!({
            REPORT: [choose, ask(1), ask(0), reported, "MESSAGE_ID_REQUIRED", "CHAT_INVALID", reported, reported, reported],
            STORIES: [reported],
        }),
        vec![
            content(json!({"kind": "peer", "peer": ANN}), None, None),
            content(
                json!({"kind": "messages", "ids": [[ANN, CLOUD, 1]]}),
                Some(&[1]),
                None,
            ),
            content(
                json!({"kind": "messages", "ids": [[ANN, CLOUD, 1], [ANN, EPHEMERAL, 2]]}),
                Some(&[2, 3]),
                Some("note"),
            ),
            content(json!({"kind": "peer", "peer": BOB}), Some(&[4]), None),
            content(json!({"kind": "peer", "peer": ANN}), None, None),
            content(json!({"kind": "peer", "peer": ANN}), None, None),
            content(
                json!({"kind": "stories", "peer": ANN, "ids": [7, 8]}),
                Some(&[5]),
                Some("s"),
            ),
            content(
                json!({"kind": "peer", "peer": PUBLIC, "source": [ANN, CLOUD, 1]}),
                None,
                None,
            ),
            content(json!({"kind": "peer", "peer": PUBLIC}), None, None),
            content(
                json!({"kind": "peer", "peer": HASHLESS, "source": [BOB, CLOUD, 6]}),
                None,
                None,
            ),
            content(json!({"kind": "peer", "peer": HASHLESS}), None, None),
            content(json!({"kind": "peer", "peer": UNKNOWN}), None, None),
        ],
    );
    let done = || completed(json!("reported"));
    assert_eq!(
        observed["trace"],
        json!([
            [
                ANN,
                true,
                completed(json!([
                    "options",
                    "Why?",
                    [["Spam", [1]], ["Fake", [2, 3]]],
                    true
                ]))
            ],
            [ANN, true, completed(json!(["comment", true, [9, 8]]))],
            [ANN, true, completed(json!(["comment", false, [9, 8]]))],
            [BOB, true, done()],
            [ANN, true, failed("messageIdRequired")],
            [ANN, true, failed("generic")],
            [ANN, true, done()],
            [PUBLIC, true, done()],
            [PUBLIC, true, done()],
            [HASHLESS, true, done()],
            [HASHLESS, true, failed("generic")],
            [UNKNOWN, true, failed("generic")],
        ])
    );
    let report = |input_peer: Bytes, ids: &[i32], option: &[u8], comment: &str| {
        [
            words(&[0xfc78af9b]),
            input_peer,
            ints(ids),
            blob(option),
            string(comment),
        ]
        .concat()
    };
    let from_message = |source: i64, message: u32, user: i64| {
        [
            words(&[0xa87b0a1c]),
            peer(source),
            words(&[message]),
            long(user),
        ]
        .concat()
    };
    let public_direct = [words(&[0xdde8a54c]), long(PUBLIC), long(PUBLIC + 2000)].concat();
    assert_eq!(
        observed["requests"][REPORT],
        json!([
            report(peer(ANN), &[], &[], ""),
            report(peer(ANN), &[1], &[1], ""),
            report(peer(ANN), &[1, 2], &[2, 3], "note"),
            report(peer(BOB), &[], &[4], ""),
            report(peer(ANN), &[], &[], ""),
            report(peer(ANN), &[], &[], ""),
            report(from_message(ANN, 1, PUBLIC), &[], &[], ""),
            report(public_direct, &[], &[], ""),
            report(from_message(BOB, 6, HASHLESS), &[], &[], ""),
        ])
    );
    let story = [
        words(&[0x19d8eb45]),
        peer(ANN),
        ints(&[7, 8]),
        blob(&[5]),
        string("s"),
    ]
    .concat();
    assert_eq!(observed["requests"][STORIES], json!([story]));
}

#[test]
fn sponsored_reports_return_options_hide_ads_or_require_premium() {
    let option =
        |text: &str, value: &[u8]| [words(&[0x430d3150]), string(text), blob(value)].concat();
    let choose = [
        words(&[0x846f9e42]),
        string("Ad?"),
        vector(&[option("Bad", &[6]), option("Scam", &[7, 8])]),
    ]
    .concat();
    let ad = |option: Value| json!({"do": "ad", "id": [1, 2, 3], "option": option});
    let observed = run(
        json!({AD: [
            choose,
            words(&[0x3e3bcf2f]),
            words(&[0xad798849]),
            "PREMIUM_ACCOUNT_REQUIRED",
            "AD_EXPIRED",
        ]}),
        vec![
            ad(json!(null)),
            ad(json!([6])),
            ad(json!([7, 8])),
            ad(json!([])),
            ad(json!(null)),
        ],
    );
    assert_eq!(
        observed["trace"],
        json!([
            completed(json!(["options", "Ad?", [["Bad", [6]], ["Scam", [7, 8]]]])),
            completed(json!("adsHidden")),
            completed(json!("reported")),
            failed("premiumRequired"),
            failed("generic"),
        ])
    );
    let call = |option: &[u8]| [words(&[0x12cbf0c4]), blob(&[1, 2, 3]), blob(option)].concat();
    assert_eq!(
        observed["requests"][AD],
        json!([call(&[]), call(&[6]), call(&[7, 8]), call(&[]), call(&[])])
    );
}

#[test]
fn delivery_reports_are_grouped_per_peer_and_never_emit_a_value_when_ids_exist() {
    let delivery = |ids: Value, push: bool| json!({"do": "delivery", "ids": ids, "push": push});
    let observed = run(
        json!({DELIVERY: [words(&[0x997275b5]), "PEER_ID_INVALID", words(&[0xbc799737])]}),
        vec![
            delivery(json!([[ANN, CLOUD, 1], [ANN, CLOUD, 2]]), false),
            delivery(json!([[ANN, CLOUD, 3]]), true),
            delivery(json!([[UNKNOWN, CLOUD, 4]]), true),
            delivery(json!([[BOB, CLOUD, 5], [UNKNOWN, CLOUD, 4]]), false),
            delivery(json!([]), true),
        ],
    );
    assert_eq!(
        observed["trace"],
        json!([
            ["completed"],
            ["completed"],
            ["completed"],
            ["completed"],
            [true, "completed"],
        ])
    );
    let call = |flags: u32, id: i64, ids: &[i32]| {
        [words(&[0x5a6d7395, flags]), peer(id), ints(ids)].concat()
    };
    assert_eq!(
        observed["requests"][DELIVERY],
        json!([
            call(0, ANN, &[1, 2]),
            call(1, ANN, &[3]),
            call(0, BOB, &[5])
        ])
    );
}
