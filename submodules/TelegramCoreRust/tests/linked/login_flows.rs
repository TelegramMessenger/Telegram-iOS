use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEND: &str = "auth.sendCode";
const RESEND: &str = "auth.resendCode";
const FIREBASE: &str = "auth.requestFirebaseSms";
const PASSWORD: &str = "account.getPassword";
const PASSKEY: &str = "auth.finishPasskeyLogin";
const METHODS: [&str; 11] = [
    "users.getFullUser",
    SEND,
    RESEND,
    FIREBASE,
    PASSWORD,
    PASSKEY,
    "auth.signUp",
    "auth.signIn",
    "account.deleteAccount",
    "upload.saveFilePart",
    "photos.uploadProfilePhoto",
];

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn yes() -> Bytes {
    words(&[0x997275b5])
}

fn no() -> Bytes {
    words(&[0xbc799737])
}

fn sms() -> Bytes {
    words(&[0xc000bba2, 5])
}

fn word(start: &str) -> Bytes {
    [words(&[0xa416ac81, 1]), text(start)].concat()
}

fn phrase() -> Bytes {
    words(&[0xb37794af, 0])
}

fn firebase(receipt: Option<&str>, timeout: u32) -> Bytes {
    match receipt {
        Some(receipt) => [words(&[0x009fd736, 2]), text(receipt), words(&[timeout, 6])].concat(),
        None => words(&[0x009fd736, 0, 6]),
    }
}

fn sent(kind: Bytes, hash: &str, next: Option<u32>, timeout: Option<u32>) -> Bytes {
    let flags = next.map_or(0, |_| 2) | timeout.map_or(0, |_| 4);
    let mut data = [words(&[0x5e002502, flags]), kind, text(hash)].concat();
    data.extend(next.map(|x| words(&[x])).unwrap_or_default());
    data.extend(timeout.map(|x| words(&[x])).unwrap_or_default());
    data
}

fn payment(hash: &str) -> Bytes {
    [
        words(&[0xf8827ebf]),
        text("product"),
        text(hash),
        text("help@example.org"),
        text("subject"),
        words(&[30]),
        text("USD"),
        long(100),
    ]
    .concat()
}

fn authorization(peer: i64, phone: &str, days: Option<u32>, token: Option<&[u8]>) -> Bytes {
    let flags = days.map_or(0, |_| 2) | token.map_or(0, |_| 4);
    let mut data = words(&[0x2ea2c0d4, flags]);
    data.extend(days.map(|x| words(&[x])).unwrap_or_default());
    data.extend(token.map(blob).unwrap_or_default());
    data.extend(words(&[0xb1b8cc83, 0x410, 0]));
    data.extend(long(peer));
    data.extend(text(phone));
    data
}

fn logged(authorization: Bytes) -> Bytes {
    [words(&[0x2390fe44]), authorization].concat()
}

fn sign_up_required() -> Bytes {
    words(&[0x44747e9a, 0])
}

fn password(hint: Option<&str>) -> Bytes {
    [
        words(&[0x957b50fb, if hint.is_some() { 8 } else { 0 }]),
        hint.map(text).unwrap_or_default(),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[]),
    ]
    .concat()
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions":actions,"replies":replies,"methods":METHODS})];
    batch("linked-login_flows", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn send(extra: Value) -> Value {
    let mut options = json!({"phone":"+100","apiId":7,"apiHash":"hash","sync":true,"push":null,"secrets":null,"notice":null});
    for (key, value) in extra.as_object().unwrap() {
        options[key] = value.clone();
    }
    json!(["send", options])
}

fn state() -> Value {
    json!(["state"])
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn done() -> Value {
    json!(["done"])
}

fn failed(value: Value) -> Value {
    json!([["error", value]])
}

fn generic(code: i32, message: &str) -> Value {
    failed(json!(["generic", [code, message]]))
}

fn sent_here() -> Value {
    gave(json!(["sent", 2, true]))
}

fn entry(kind: &str, hash: &str, next: Value, timeout: Value, previous: Value) -> Value {
    json!(["code", "+100", kind, hash, timeout, next, true, previous, false])
}

fn plain(kind: &str, hash: &str, previous: Value) -> Value {
    entry(kind, hash, json!(null), json!(null), previous)
}

fn at(contents: Value) -> Value {
    json!([2, contents])
}

const SMS: &str = "sms(length: 5)";
const WORD: &str = "word(startsWith: Optional(\"a\"))";
const PHRASE: &str = "phrase(startsWith: nil)";
const PUSHED: &str = "firebase(pushTimeout: Optional(0), length: 6)";

fn code_request(flags: u32, tail: &[u8]) -> Bytes {
    [
        words(&[0xa677244f]),
        text("+100"),
        words(&[7]),
        text("hash"),
        words(&[0xf1313709, flags, 0x1cb5c415, 0]),
        tail.to_vec(),
    ]
    .concat()
}

fn resend_request(hash: &str, reason: &str) -> Bytes {
    [
        words(&[0xcae47523, 1]),
        text("+100"),
        text(hash),
        text(reason),
    ]
    .concat()
}

fn firebase_request(hash: &str, secret: &str) -> Bytes {
    [
        words(&[0x8e39261e, 2]),
        text("+100"),
        text(hash),
        text(secret),
    ]
    .concat()
}

#[test]
fn sending_a_code_serializes_settings_and_remembers_word_entries() {
    let output = observe(
        vec![
            send(json!({})),
            state(),
            send(json!({"push":["tok", true], "disable":true})),
            state(),
            send(json!({"push":["tok", false]})),
            state(),
        ],
        json!({(SEND):[
            sent(sms(), "h1", Some(0x741cd3e3), Some(60)),
            sent(word("a"), "h2", None, None),
            sent(sms(), "h3", Some(0x72a3158c), None),
        ]}),
    );
    let first = entry(SMS, "h1", json!(1), json!(60), json!(null));
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            at(first.clone()),
            sent_here(),
            at(plain(WORD, "h2", first.clone())),
            sent_here(),
            at(entry(SMS, "h3", json!(0), json!(null), first)),
        ])
    );
    assert_eq!(
        requests(&output, SEND),
        vec![
            code_request(0x60, &[]),
            code_request(0x1e0, &[text("tok"), yes()].concat()),
            code_request(0x1e0, &[text("tok"), no()].concat()),
        ]
    );
}

#[test]
fn a_phrase_entry_stays_available_after_switching_to_sms() {
    let output = observe(
        vec![send(json!({})), send(json!({})), state()],
        json!({(SEND):[sent(phrase(), "h1", None, None), sent(sms(), "h2", None, None)]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            sent_here(),
            at(plain(SMS, "h2", plain(PHRASE, "h1", json!(null)))),
        ])
    );
}

#[test]
fn send_errors_are_classified() {
    let errors = [
        "FLOOD_WAIT_9",
        "PHONE_NUMBER_INVALID",
        "PHONE_NUMBER_FLOOD",
        "PHONE_NUMBER_BANNED",
        "UPDATE_APP_TO_LOGIN",
        "OTHER",
        "SESSION_PASSWORD_NEEDED",
        "SESSION_PASSWORD_NEEDED",
        "SESSION_PASSWORD_NEEDED",
        "SESSION_PASSWORD_NEEDED",
    ];
    let mut actions: Vec<Value> = errors.iter().map(|_| send(json!({}))).collect();
    actions.push(state());
    let output = observe(
        actions,
        json!({
            (SEND):errors,
            (PASSWORD):["FLOOD_WAIT_2", "500:BROKEN", password(Some("pet")), password(None)],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            failed(json!("limitExceeded")),
            failed(json!("invalidPhoneNumber")),
            failed(json!("phoneLimitExceeded")),
            failed(json!("phoneBanned")),
            failed(json!("appOutdated")),
            generic(400, "OTHER"),
            failed(json!("limitExceeded")),
            generic(500, "BROKEN"),
            sent_here(),
            sent_here(),
            at(json!(["password", "", null, true, false, true])),
        ])
    );
}

#[test]
fn an_unanswered_send_times_out() {
    let output = observe(vec![send(json!({"wait":30})), state()], json!({}));
    assert_eq!(output["trace"], json!([failed(json!("timeout")), null]));
    assert_eq!(requests(&output, SEND), vec![code_request(0x60, &[])]);
}

#[test]
fn phone_migration_resends_on_the_new_datacenter() {
    let output = observe(
        vec![send(json!({})), state()],
        json!({(SEND):["PHONE_MIGRATE_4", sent(sms(), "h4", None, None)]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["sent", 4, false])),
            [4, plain(SMS, "h4", json!(null))],
        ])
    );
    assert_eq!(requests(&output, SEND), vec![code_request(0x60, &[]); 2]);
    let output = observe(
        vec![send(json!({})), state()],
        json!({
            (SEND):["NETWORK_MIGRATE_5", "SESSION_PASSWORD_NEEDED"],
            (PASSWORD):[password(Some("h"))],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["sent", 5, false])),
            [5, ["password", "h", null, true, false, true]],
        ])
    );
    let output = observe(
        vec![send(json!({})), state()],
        json!({(SEND):["USER_MIGRATE_4", "PHONE_NUMBER_BANNED"]}),
    );
    assert_eq!(output["trace"], json!([failed(json!("phoneBanned")), null]));
}

#[test]
fn an_already_accepted_code_logs_in_and_marks_support_accounts() {
    let notice = json!(["n", "k", [1, 2]]);
    let case = |phone: &str| {
        observe(
            vec![
                send(json!({ "notice": notice })),
                state(),
                json!(["records"]),
                json!(["notice", "n", "k"]),
            ],
            json!({(SEND):[logged(authorization(77, phone, Some(3), Some(&[9])))]}),
        )
    };
    for (phone, support) in [("4240", true), ("424242", false), ("100", false)] {
        assert_eq!(
            case(phone)["trace"],
            json!([
                ["noticeDays", 3],
                gave(json!(["loggedIn"])),
                ["authorized", 77, 2, true],
                [true, false, support],
                [1, 2],
            ])
        );
    }
}

#[test]
fn payment_and_sign_up_answers_to_the_first_request_never_finish() {
    for reply in [payment("h"), logged(sign_up_required())] {
        let output = observe(
            vec![send(json!({"wait":1})), state()],
            json!({ (SEND):[reply] }),
        );
        assert_eq!(output["trace"], json!([["pending"], null]));
    }
}

#[test]
fn a_matching_push_secret_confirms_a_firebase_code() {
    let output = observe(
        vec![
            send(json!({"secrets":{"r":"s1","other":"x"}})),
            state(),
            send(json!({})),
            send(json!({"secrets":{"r":"s2"}})),
            state(),
            send(json!({"secrets":{"any":"s3"}})),
            state(),
        ],
        json!({
            (SEND):[
                sent(firebase(Some("r"), 0), "f1", None, Some(60)),
                sent(word("a"), "w", None, None),
                sent(firebase(Some("r"), 0), "f2", Some(0x72a3158c), None),
                sent(firebase(Some(""), 0), "f3", None, None),
            ],
            (FIREBASE):[yes(), yes(), no()],
        }),
    );
    let first = entry(PUSHED, "f1", json!(null), json!(60), json!(null));
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            at(first.clone()),
            sent_here(),
            sent_here(),
            at(entry(PUSHED, "f2", json!(0), json!(null), first.clone())),
            sent_here(),
            at(plain(PUSHED, "f3", first)),
        ])
    );
    assert_eq!(
        requests(&output, FIREBASE),
        vec![
            firebase_request("f1", "s1"),
            firebase_request("f2", "s2"),
            firebase_request("f3", "s3")
        ]
    );
}

#[test]
fn a_confirmed_firebase_code_keeps_only_a_preceding_word_entry() {
    for (kind, label, keeps) in [(word("a"), WORD, true), (sms(), SMS, false)] {
        let output = observe(
            vec![send(json!({})), send(json!({"secrets":{"r":"s"}})), state()],
            json!({
                (SEND):[sent(kind, "h", None, None), sent(firebase(Some("r"), 0), "f", None, None)],
                (FIREBASE):[yes()],
            }),
        );
        let previous = if keeps {
            plain(label, "h", json!(null))
        } else {
            json!(null)
        };
        assert_eq!(output["trace"][2], at(plain(PUSHED, "f", previous)));
    }
}

#[test]
fn a_missing_or_rejected_push_secret_asks_the_server_to_resend() {
    let output = observe(
        vec![
            send(json!({"secrets":{"a":"1","b":"2"}})),
            state(),
            send(json!({"secrets":{"r":"s"}})),
            state(),
        ],
        json!({
            (SEND):[
                sent(firebase(Some(""), 0), "f1", None, None),
                sent(firebase(Some("r"), 0), "f2", None, None),
            ],
            (FIREBASE):["OTHER"],
            (RESEND):[sent(sms(), "s1", None, None), payment("p")],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            at(plain(SMS, "s1", json!(null))),
            sent_here(),
            at(json!([
                "payment",
                "+100",
                "p",
                "product",
                30,
                "help@example.org",
                "subject",
                true
            ])),
        ])
    );
    assert_eq!(
        requests(&output, RESEND),
        vec![
            resend_request("f1", "FIREBASE_PUSH_TIMEOUT"),
            resend_request("f2", "FIREBASE_SEND_CODE_ERROR"),
        ]
    );
}

#[test]
fn a_secret_stream_that_ends_without_a_match_ends_the_login_silently() {
    let output = observe(
        vec![
            send(json!({"secrets":{}, "complete":true})),
            state(),
            send(json!({"secrets":{"a":"1"}, "complete":true})),
            state(),
        ],
        json!({(SEND):[
            sent(firebase(Some("r"), 60), "f1", None, None),
            sent(firebase(None, 0), "f2", None, None),
        ]}),
    );
    assert_eq!(output["trace"], json!([done(), null, done(), null]));
}

#[test]
fn fallback_resends_keep_word_entries_and_follow_new_firebase_challenges() {
    let output = observe(
        vec![
            send(json!({})),
            send(json!({"secrets":{}})),
            state(),
            send(json!({"secrets":{}})),
            state(),
        ],
        json!({
            (SEND):[
                sent(word("a"), "w", None, None),
                sent(firebase(Some("z"), 0), "f1", None, None),
                sent(firebase(Some("z"), 0), "f2", None, None),
            ],
            (RESEND):[sent(sms(), "s1", None, None), sent(sms(), "s2", Some(0x741cd3e3), Some(5))],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            sent_here(),
            at(plain(SMS, "s1", plain(WORD, "w", json!(null)))),
            sent_here(),
            at(entry(
                SMS,
                "s2",
                json!(1),
                json!(5),
                plain(WORD, "w", json!(null))
            )),
        ])
    );
    let output = observe(
        vec![send(json!({})), send(json!({"secrets":{"q":"s"}})), state()],
        json!({
            (SEND):[sent(sms(), "a", None, None), sent(firebase(Some("x"), 0), "f1", None, None)],
            (RESEND):[sent(word("a"), "w", None, None)],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            sent_here(),
            at(plain(WORD, "w", plain(SMS, "a", json!(null)))),
        ])
    );
}

#[test]
fn a_fallback_resend_can_complete_a_second_firebase_challenge() {
    let output = observe(
        vec![
            send(json!({})),
            send(json!({"secrets":{"r":"s"}})),
            state(),
            send(json!({"secrets":{"r":"s"}})),
            state(),
        ],
        json!({
            (SEND):[
                sent(word("a"), "w", None, None),
                sent(firebase(Some("x"), 0), "f1", None, None),
                sent(firebase(Some("x"), 0), "f3", None, None),
            ],
            (RESEND):[
                sent(firebase(Some("r"), 0), "f2", Some(0x72a3158c), None),
                sent(firebase(Some("x"), 0), "f4", None, None),
                sent(firebase(Some("r"), 0), "f5", None, None),
            ],
            (FIREBASE):[yes(), yes()],
        }),
    );
    let previous = plain(WORD, "w", json!(null));
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            sent_here(),
            at(entry(PUSHED, "f2", json!(0), json!(null), previous.clone())),
            sent_here(),
            at(plain(PUSHED, "f5", previous)),
        ])
    );
    assert_eq!(
        requests(&output, RESEND),
        vec![
            resend_request("f1", "FIREBASE_PUSH_TIMEOUT"),
            resend_request("f3", "FIREBASE_PUSH_TIMEOUT"),
            resend_request("f4", "FIREBASE_PUSH_TIMEOUT"),
        ]
    );
    assert_eq!(
        requests(&output, FIREBASE),
        vec![firebase_request("f2", "s"), firebase_request("f5", "s")]
    );
}

#[test]
fn a_fallback_resend_remembers_entries_around_a_second_challenge() {
    let output = observe(
        vec![
            send(json!({})),
            send(json!({"secrets":{"r":"s"}})),
            state(),
            send(json!({"secrets":{"r":"s"}})),
            state(),
        ],
        json!({
            (SEND):[
                sent(phrase(), "p", None, None),
                sent(firebase(Some("r"), 0), "f1", None, None),
                sent(firebase(Some("r"), 0), "f3", None, None),
            ],
            (FIREBASE):["OTHER", yes(), "OTHER", "OTHER", yes()],
            (RESEND):[
                sent(firebase(Some("r"), 0), "f2", None, None),
                sent(firebase(Some("r"), 0), "f4", None, None),
                sent(firebase(Some("r"), 0), "f5", None, None),
            ],
        }),
    );
    let previous = plain(PHRASE, "p", json!(null));
    assert_eq!(
        output["trace"],
        json!([
            sent_here(),
            sent_here(),
            at(plain(PUSHED, "f2", previous.clone())),
            sent_here(),
            at(plain(PUSHED, "f5", previous)),
        ])
    );
    assert_eq!(
        requests(&output, RESEND),
        vec![
            resend_request("f1", "FIREBASE_SEND_CODE_ERROR"),
            resend_request("f3", "FIREBASE_SEND_CODE_ERROR"),
            resend_request("f4", "FIREBASE_SEND_CODE_ERROR"),
        ]
    );
}

#[test]
fn fallback_resend_failures_and_logins() {
    let errors = [
        "FLOOD_WAIT_1",
        "PHONE_NUMBER_INVALID",
        "PHONE_NUMBER_FLOOD",
        "PHONE_NUMBER_BANNED",
        "UPDATE_APP_TO_LOGIN",
        "OTHER",
    ];
    let mut actions: Vec<Value> = errors.iter().map(|_| send(json!({"secrets":{}}))).collect();
    actions.push(send(json!({"secrets":{}})));
    actions.push(state());
    let challenges = vec![sent(firebase(Some("z"), 0), "f", None, None); 7];
    let mut resends: Vec<Value> = errors.iter().map(|x| json!(x)).collect();
    resends.push(json!(logged(authorization(5, "1", None, None))));
    let output = observe(actions, json!({(SEND):challenges,(RESEND):resends}));
    assert_eq!(
        output["trace"],
        json!([
            failed(json!("limitExceeded")),
            failed(json!("invalidPhoneNumber")),
            failed(json!("phoneLimitExceeded")),
            failed(json!("phoneBanned")),
            failed(json!("appOutdated")),
            generic(400, "OTHER"),
            gave(json!(["loggedIn"])),
            null,
        ])
    );
}

fn passkey(extra: Value) -> Value {
    let mut options = json!({"id":"key","client":"{}","authenticator":[1],"signature":[2],"handle":"user","foreign":null,"sync":false,"notice":null});
    for (key, value) in extra.as_object().unwrap() {
        options[key] = value.clone();
    }
    json!(["passkey", options])
}

fn passkey_request(handle: &str, foreign: Option<(u32, i64)>) -> Bytes {
    let mut data = [
        words(&[0x9857ad07, u32::from(foreign.is_some()), 0x3c27b78f]),
        text("key"),
        text("key"),
        words(&[0xc31fc14a, 0x7d748d04]),
        text("{}"),
        blob(&[1]),
        blob(&[2]),
        text(handle),
    ]
    .concat();
    if let Some((dc, key)) = foreign {
        data.extend(words(&[dc]));
        data.extend(long(key));
    }
    data
}

#[test]
fn passkey_errors_are_classified() {
    let errors = [
        "FLOOD_WAIT_1",
        "PHONE_CODE_INVALID",
        "EMAIL_CODE_INVALID",
        "CODE_HASH_EXPIRED",
        "PHONE_CODE_EXPIRED",
        "PHONE_NUMBER_UNOCCUPIED",
        "EMAIL_TOKEN_INVALID",
        "EMAIL_ADDRESS_INVALID",
        "SESSION_PASSWORD_NEEDED",
        "401:SESSION_PASSWORD_NEEDED",
        "401:SESSION_PASSWORD_NEEDED",
    ];
    let mut actions: Vec<Value> = errors.iter().map(|_| passkey(json!({}))).collect();
    actions.push(state());
    let output = observe(
        actions,
        json!({(PASSKEY):errors,(PASSWORD):["FLOOD_WAIT_3", "OTHER"]}),
    );
    let expected = [
        "limitExceeded",
        "invalidCode",
        "invalidCode",
        "codeExpired",
        "codeExpired",
        "generic",
        "invalidEmailToken",
        "invalidEmailAddress",
        "generic",
        "limitExceeded",
        "generic",
    ];
    let mut trace: Vec<Value> = expected.iter().map(|x| failed(json!(x))).collect();
    trace.push(json!(null));
    assert_eq!(output["trace"], json!(trace));
    assert_eq!(requests(&output, PASSKEY)[0], passkey_request("user", None));
}

#[test]
fn a_protected_passkey_login_moves_to_password_entry() {
    for (hint, stored) in [(Some("h"), "h"), (None, "")] {
        let output = observe(
            vec![passkey(json!({"sync":true})), state()],
            json!({(PASSKEY):["401:SESSION_PASSWORD_NEEDED"],(PASSWORD):[password(hint)]}),
        );
        assert_eq!(
            output["trace"],
            json!([
                gave(json!([2, true])),
                at(json!(["password", stored, null, true, false, true])),
            ])
        );
    }
}

#[test]
fn an_accepted_passkey_logs_in() {
    let output = observe(
        vec![
            passkey(json!({"handle":"2:99","notice":["n","k",[5]]})),
            state(),
            json!(["records"]),
            json!(["notice", "n", "k"]),
        ],
        json!({(PASSKEY):[authorization(88, "4200", Some(1), Some(&[3]))]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            ["noticeDays", 1],
            gave(json!([2, true])),
            ["authorized", 88, 2, true],
            [true, false, true],
            [5],
        ])
    );
    assert_eq!(
        requests(&output, PASSKEY),
        vec![passkey_request("2:99", None)]
    );
    let output = observe(
        vec![passkey(json!({})), state()],
        json!({(PASSKEY):[sign_up_required()]}),
    );
    assert_eq!(output["trace"], json!([failed(json!("generic")), null]));
}

#[test]
fn a_passkey_for_another_datacenter_migrates_first() {
    let output = observe(
        vec![passkey(json!({"handle":"4:99"})), state()],
        json!({(PASSKEY):[authorization(89, "100", None, None)]}),
    );
    assert_eq!(
        output["trace"],
        json!([[[4, false], "pending"], ["authorized", 89, 4, false]])
    );
    assert_eq!(
        requests(&output, PASSKEY),
        vec![passkey_request("4:99", Some((2, 0)))]
    );
    let output = observe(
        vec![passkey(json!({"handle":"4:99","foreign":[3, 1234]}))],
        json!({(PASSKEY):["OTHER"]}),
    );
    assert_eq!(output["trace"], json!([failed(json!("generic"))]));
    assert_eq!(
        requests(&output, PASSKEY),
        vec![passkey_request("4:99", Some((3, 1234)))]
    );
}

#[test]
fn signing_up_with_a_photo_authorizes_after_the_upload_and_stalls_when_it_is_rejected() {
    let photo = [
        words(&[0x20212ca8, 0x2331b22d]),
        long(1),
        words(&[0x1cb5c415, 0]),
    ]
    .concat();
    let full = [
        words(&[0x3b6d152e, 0x12c774ad, 0, 0]),
        long(90),
        words(&[0x2441c84b, 0, 0x99622c0c, 0, 0]),
        words(&[0x1cb5c415, 0, 0x1cb5c415, 0]),
    ]
    .concat();
    let authorized = [
        json!(["value", "value", "done"]),
        json!(["authorized", 90, 2, true]),
        json!([true, false, true]),
    ];
    let stalled = [
        json!(["pending"]),
        json!([2, ["signup"]]),
        json!([false, true, false]),
    ];
    for (reply, lookups, after) in [
        (json!(photo), 1, authorized),
        (json!("PHOTO_CROP_SIZE_SMALL"), 0, stalled),
    ] {
        let output = observe(
            vec![
                json!(["seedSignUp", "+100", "hh"]),
                json!(["signUp", "A", "B", [4, 5, 6]]),
                state(),
                json!(["records"]),
            ],
            json!({
                "auth.signUp":[authorization(90, "4201", None, Some(&[1]))],
                "upload.saveFilePart":[yes()],
                "photos.uploadProfilePhoto":[reply],
                "users.getFullUser":[full],
                "account.getConnectedBots":["OTHER"],
            }),
        );
        let [signed_up, state, records] = after;
        assert_eq!(
            output["trace"],
            json!([gave(json!("value")), signed_up, state, records])
        );
        assert_eq!(
            requests(&output, "auth.signUp"),
            vec![[
                words(&[0xaac7b717, 0]),
                text("+100"),
                text("hh"),
                text("A"),
                text("B"),
            ]
            .concat()]
        );
        assert_eq!(
            requests(&output, "users.getFullUser"),
            vec![words(&[0xb60f5918, 0xf7c1b13f]); lookups]
        );
        let part = requests(&output, "upload.saveFilePart")[0].clone();
        let file = part[4..12].to_vec();
        assert_eq!(
            part,
            [
                words(&[0xb304a621]),
                file.clone(),
                words(&[0]),
                blob(&[4, 5, 6])
            ]
            .concat()
        );
        assert_eq!(
            requests(&output, "photos.uploadProfilePhoto"),
            vec![[
                words(&[0x0388a3b5, 1, 0xf52ff27f]),
                file,
                words(&[1]),
                text("file.jpg"),
                text(""),
            ]
            .concat()]
        );
    }
}

#[test]
fn authorization_codes_keep_their_stored_form() {
    let output = observe(vec![json!(["codable", "c1"])], json!({}));
    let stored = |kind: u32| {
        [
            vec![1, b't', 0],
            words(&[kind]),
            vec![1, b'c', 4],
            words(&[2]),
            b"c1".to_vec(),
        ]
        .concat()
    };
    assert_eq!(
        output["trace"],
        json!([[
            [stored(0), true],
            [stored(1), true],
            [stored(2), true],
            [stored(3), true],
        ]])
    );
}

#[test]
fn the_test_account_helper_logs_in_and_deletes_the_account() {
    let run = |replies: Value| observe(vec![json!(["testDelete", "+100", "22222"])], replies);
    let code = sent(sms(), "th", None, None);
    let login = authorization(91, "100", None, None);
    let output = run(json!({
        (SEND):[code],
        "auth.signIn":[login],
        "account.deleteAccount":[yes()],
    }));
    assert_eq!(output["trace"], json!([done()]));
    assert_eq!(
        requests(&output, "auth.signIn"),
        vec![[
            words(&[0x8d52a951, 1]),
            text("+100"),
            text("th"),
            text("22222")
        ]
        .concat()]
    );
    assert_eq!(
        requests(&output, "account.deleteAccount"),
        vec![[words(&[0xa2c0cf74, 0]), text("")].concat()]
    );
    let output = run(json!({(SEND):[code],"auth.signIn":[sign_up_required()]}));
    assert_eq!(output["trace"], json!([done()]));
    assert!(requests(&output, "account.deleteAccount").is_empty());
    for replies in [
        json!({(SEND):["OTHER"]}),
        json!({(SEND):[code],"auth.signIn":["OTHER"]}),
        json!({(SEND):[code],"auth.signIn":[login],"account.deleteAccount":["OTHER"]}),
    ] {
        assert_eq!(run(replies)["trace"], json!([failed(json!("generic"))]));
    }
}
