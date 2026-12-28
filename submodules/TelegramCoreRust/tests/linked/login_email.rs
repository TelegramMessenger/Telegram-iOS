use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const SEND: &str = "auth.sendCode";
const RESEND: &str = "auth.resendCode";
const FIREBASE: &str = "auth.requestFirebaseSms";
const SEND_EMAIL: &str = "account.sendVerifyEmailCode";
const VERIFY_EMAIL: &str = "account.verifyEmail";
const RESET_EMAIL: &str = "auth.resetLoginEmail";
const SIGN_UP: &str = "auth.signUp";
const SIGN_IN: &str = "auth.signIn";
const DELETE: &str = "account.deleteAccount";
const SMS: &str = "sms(length: 5)";
const WORD: &str = "word(startsWith: Optional(\"a\"))";
const PUSHED: &str = "firebase(pushTimeout: Optional(0), length: 6)";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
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

fn sms() -> Bytes {
    words(&[0xc000bba2, 5])
}

fn word() -> Bytes {
    [words(&[0xa416ac81, 1]), text("a")].concat()
}

fn firebase(receipt: Option<&str>) -> Bytes {
    match receipt {
        Some(receipt) => [words(&[0x009fd736, 2]), text(receipt), words(&[0, 6])].concat(),
        None => words(&[0x009fd736, 0, 6]),
    }
}

fn sent(kind: Bytes, hash: &str) -> Bytes {
    [words(&[0x5e002502, 0]), kind, text(hash)].concat()
}

fn authorization(peer: i64, phone: &str, token: &[u8]) -> Bytes {
    [
        words(&[0x2ea2c0d4, 4]),
        blob(token),
        words(&[0xb1b8cc83, 0x410, 0]),
        long(peer),
        text(phone),
    ]
    .concat()
}

fn success(authorization: Bytes) -> Bytes {
    [words(&[0x2390fe44]), authorization].concat()
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let methods = [
        SEND,
        RESEND,
        FIREBASE,
        SEND_EMAIL,
        VERIFY_EMAIL,
        RESET_EMAIL,
        SIGN_UP,
        SIGN_IN,
        DELETE,
    ];
    let inputs = [json!({"actions": actions, "replies": replies, "methods": methods})];
    batch("linked-login_email", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn done() -> Value {
    json!(["done"])
}

fn completed() -> Value {
    json!(["value", "done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

fn unsendable() -> Value {
    json!([["error", ["generic", null]]])
}

fn entry(kind: &str, hash: &str, next: Value, previous: Value) -> Value {
    json!(["code", "+100", kind, hash, null, next, true, previous, false])
}

fn old(kind: &str) -> Value {
    entry(kind, "old", json!(null), json!(null))
}

fn seed(kind: &str, next: bool, previous: Value) -> Value {
    json!(["seed", [kind, "h", next, previous]])
}

fn state() -> Value {
    json!(["state"])
}

#[test]
fn login_steps_need_a_matching_state() {
    let steps = || {
        vec![
            json!(["sendEmail", "a@b"]),
            json!(["verifyEmail", "code", "1"]),
            json!(["resetEmail"]),
            json!(["signIn", "1"]),
            json!(["resend", null, 10]),
            json!(["signUp", false]),
        ]
    };
    let mut actions = steps();
    actions.push(json!(["accountReset"]));
    actions.push(state());
    actions.push(json!(["seed", "empty"]));
    actions.extend(steps());
    actions.push(state());
    let output = observe(actions, json!({(DELETE): [yes()]}));
    let generic = failed("generic");
    assert_eq!(
        output["trace"],
        json!([
            generic,
            generic,
            generic,
            generic,
            unsendable(),
            generic,
            completed(),
            null,
            generic,
            generic,
            generic,
            generic,
            done(),
            generic,
            ["empty"],
        ])
    );
    assert_eq!(
        requests(&output, DELETE),
        vec![[words(&[0xa2c0cf74, 0]), text("")].concat()]
    );
    for method in [
        SEND_EMAIL,
        VERIFY_EMAIL,
        RESET_EMAIL,
        SIGN_IN,
        RESEND,
        SIGN_UP,
    ] {
        assert_eq!(requests(&output, method), Vec::<Bytes>::new());
    }
}

#[test]
fn a_login_email_code_is_requested_and_errors_are_classified() {
    let errors = [
        ("FLOOD_WAIT_1", "limitExceeded"),
        ("CODE_HASH_EXPIRED", "codeExpired"),
        ("PHONE_CODE_EXPIRED", "codeExpired"),
        ("EMAIL_INVALID", "invalidEmail"),
        ("EMAIL_NOT_ALLOWED", "emailNotAllowed"),
        ("OTHER", "generic"),
    ];
    let mut actions = vec![seed("sms", false, json!(null))];
    actions.extend(errors.iter().map(|_| json!(["sendEmail", "a@b"])));
    actions.push(json!(["sendEmail", "a@b"]));
    actions.push(state());
    let mut replies: Vec<Value> = errors.iter().map(|x| json!(x.0)).collect();
    replies.push(json!(
        [words(&[0x811f854f]), text("a*@b"), words(&[6])].concat()
    ));
    let output = observe(actions, json!({(SEND_EMAIL): replies}));
    let mut expected: Vec<Value> = errors.iter().map(|x| failed(x.1)).collect();
    expected.push(done());
    expected.push(entry(
        "email(emailPattern: \"a*@b\", length: 6, resetAvailablePeriod: nil, resetPendingDate: nil, appleSignInAllowed: false, setup: true)",
        "h",
        json!(null),
        json!(null),
    ));
    assert_eq!(output["trace"], json!(expected));
    assert_eq!(
        requests(&output, SEND_EMAIL)[0],
        [
            words(&[0x98e037bb, 0x4345be73]),
            text("+100"),
            text("h"),
            text("a@b"),
        ]
        .concat()
    );
}

#[test]
fn a_login_email_is_verified_and_errors_are_classified() {
    let errors = [
        ("FLOOD_WAIT_1", "limitExceeded"),
        ("CODE_HASH_EXPIRED", "codeExpired"),
        ("PHONE_CODE_EXPIRED", "codeExpired"),
        ("EMAIL_VERIFY_EXPIRED", "codeExpired"),
        ("CODE_INVALID", "invalidCode"),
        ("EMAIL_TOKEN_INVALID", "invalidEmailToken"),
        ("EMAIL_NOT_ALLOWED", "emailNotAllowed"),
        ("OTHER", "generic"),
    ];
    let mut actions = vec![seed("sms", false, json!(null))];
    actions.extend(errors.iter().map(|_| json!(["verifyEmail", "code", "1"])));
    actions.push(json!(["verifyEmail", "apple", "t"]));
    actions.push(json!(["verifyEmail", "google", "g"]));
    actions.push(state());
    let mut replies: Vec<Value> = errors.iter().map(|x| json!(x.0)).collect();
    replies.push(json!([words(&[0x2b96cd1b]), text("a@b")].concat()));
    replies.push(json!([
        words(&[0xe1bb0d61]),
        text("a@b"),
        success(authorization(7, "1", &[9])),
    ]
    .concat()));
    let output = observe(actions, json!({(VERIFY_EMAIL): replies}));
    let mut expected: Vec<Value> = errors.iter().map(|x| failed(x.1)).collect();
    expected.extend([done(), done(), entry(SMS, "h", json!(null), json!(null))]);
    assert_eq!(output["trace"], json!(expected));
    let sent = requests(&output, VERIFY_EMAIL);
    let request = |kind: u32, value: &str| {
        [
            words(&[0x032da4cf, 0x4345be73]),
            text("+100"),
            text("h"),
            words(&[kind]),
            text(value),
        ]
        .concat()
    };
    assert_eq!(sent[0], request(0x922e55a9, "1"));
    assert_eq!(sent[8], request(0x96d074fd, "t"));
    assert_eq!(sent[9], request(0xdb909ec2, "g"));
}

#[test]
fn resetting_the_login_email_uses_the_stored_number_and_classifies_errors() {
    let errors = [
        ("FLOOD_WAIT_1", "limitExceeded"),
        ("CODE_HASH_EXPIRED", "codeExpired"),
        ("TASK_ALREADY_EXISTS", "alreadyInProgress"),
        ("OTHER", "generic"),
    ];
    let mut actions = vec![seed("sms", false, json!(null))];
    actions.extend(errors.iter().map(|_| json!(["resetEmail"])));
    actions.push(json!(["resetEmail"]));
    actions.push(state());
    let mut replies: Vec<Value> = errors.iter().map(|x| json!(x.0)).collect();
    replies.push(json!(success(authorization(7, "1", &[9]))));
    let output = observe(actions, json!({(RESET_EMAIL): replies}));
    let mut expected: Vec<Value> = errors.iter().map(|x| failed(x.1)).collect();
    expected.extend([done(), entry(SMS, "h", json!(null), json!(null))]);
    assert_eq!(output["trace"], json!(expected));
    assert_eq!(
        requests(&output, RESET_EMAIL)[0],
        [words(&[0x7e960193]), text("+100"), text("h")].concat()
    );
}

#[test]
fn sign_up_errors_are_classified() {
    let errors = [
        ("FLOOD_WAIT_1", "limitExceeded"),
        ("PHONE_CODE_EXPIRED", "codeExpired"),
        ("FIRSTNAME_INVALID", "invalidFirstName"),
        ("LASTNAME_INVALID", "invalidLastName"),
        ("OTHER", "generic"),
    ];
    let mut actions = vec![json!(["seed", "signup"])];
    actions.extend(errors.iter().map(|_| json!(["signUp", true])));
    actions.push(state());
    let replies: Vec<&str> = errors.iter().map(|x| x.0).collect();
    let output = observe(actions, json!({(SIGN_UP): replies}));
    let mut expected: Vec<Value> = errors.iter().map(|x| failed(x.1)).collect();
    expected.push(json!(["signup"]));
    assert_eq!(output["trace"], json!(expected));
    assert_eq!(
        requests(&output, SIGN_UP)[0],
        [
            words(&[0xaac7b717, 1]),
            text("+100"),
            text("h"),
            text("A"),
            text("B"),
        ]
        .concat()
    );
}

#[test]
fn a_support_account_signing_in_with_a_future_token_is_marked() {
    let output = observe(
        vec![
            seed("sms", false, json!(null)),
            json!(["seedRecords", [5, null, 2]]),
            json!(["signIn", "12345"]),
            state(),
            json!(["records"]),
        ],
        json!({(SIGN_IN): [authorization(93, "4200", &[1, 2, 3])]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            3,
            ["loggedIn", "done"],
            ["authorized", 93, 2],
            [true, true, 6]
        ])
    );
}

#[test]
fn resending_keeps_the_word_entry_the_user_can_return_to() {
    let output = observe(
        vec![
            seed("sms", false, json!(null)),
            json!(["resend", null, 10]),
            seed("sms", true, json!(null)),
            json!(["resend", null, 10]),
            state(),
            seed("word", true, json!(null)),
            json!(["resend", null, 10]),
            state(),
            seed("sms", true, json!("word")),
            json!(["resend", null, 10]),
            state(),
            seed("sms", true, json!(null)),
            json!(["resend", null, 10]),
            state(),
            seed("sms", true, json!(null)),
            json!(["resend", null, 10]),
            state(),
            seed("sms", true, json!(null)),
            json!(["send", null]),
            state(),
        ],
        json!({
            (RESEND): [
                success(authorization(7, "1", &[9])),
                sent(sms(), "a"),
                sent(sms(), "b"),
                sent(word(), "c"),
                sent(sms(), "d"),
            ],
            (SEND): [sent(sms(), "e")],
        }),
    );
    let next = json!(0);
    let before = |kind: &str| entry(kind, "h", next.clone(), json!(null));
    assert_eq!(
        output["trace"],
        json!([
            unsendable(),
            completed(),
            before(SMS),
            completed(),
            entry(SMS, "a", json!(null), before(WORD)),
            completed(),
            entry(SMS, "b", json!(null), old(WORD)),
            completed(),
            entry(WORD, "c", json!(null), before(SMS)),
            completed(),
            entry(SMS, "d", json!(null), json!(null)),
            ["value", "done"],
            entry(SMS, "e", json!(null), json!(null)),
        ])
    );
    assert_eq!(
        requests(&output, RESEND)[0],
        [words(&[0xcae47523, 0]), text("+100"), text("h")].concat()
    );
}

#[test]
fn resending_to_a_firebase_challenge_follows_the_push_secret() {
    let one = json!({"r": "s"});
    let two = json!({"r": "s", "x": "y"});
    let start = || seed("sms", true, json!(null));
    let output = observe(
        vec![
            start(),
            json!(["resend", one, 1]),
            state(),
            json!(["resend", one, 10]),
            state(),
            start(),
            json!(["resend", two, 10]),
            state(),
            start(),
            json!(["resend", one, 10]),
            state(),
            start(),
            json!(["resend", one, 1]),
            state(),
        ],
        json!({
            (RESEND): [
                sent(firebase(None), "n"),
                sent(firebase(Some("")), "f1"),
                sent(firebase(Some("")), "f2"),
                sent(sms(), "t"),
                sent(firebase(Some("r")), "f3"),
                sent(firebase(Some("")), "f4"),
                sent(firebase(Some("r")), "f5"),
                sent(firebase(None), "n2"),
            ],
            (FIREBASE): [yes(), "OTHER", yes(), "OTHER"],
        }),
    );
    let next = json!(0);
    let before = entry(SMS, "h", next, json!(null));
    assert_eq!(
        output["trace"],
        json!([
            ["pending"],
            before,
            completed(),
            entry(PUSHED, "f1", json!(null), json!(null)),
            completed(),
            entry(SMS, "t", json!(null), json!(null)),
            completed(),
            entry(PUSHED, "f4", json!(null), json!(null)),
            ["pending"],
            before,
        ])
    );
    let request = |hash: &str, reason: &str| {
        [
            words(&[0xcae47523, 1]),
            text("+100"),
            text(hash),
            text(reason),
        ]
        .concat()
    };
    let sent_requests = requests(&output, RESEND);
    assert_eq!(sent_requests.len(), 8);
    assert_eq!(sent_requests[3], request("f2", "FIREBASE_PUSH_TIMEOUT"));
    assert_eq!(sent_requests[5], request("f3", "FIREBASE_SEND_CODE_ERROR"));
    assert_eq!(sent_requests[7], request("f5", "FIREBASE_SEND_CODE_ERROR"));
    let secret =
        |hash: &str| [words(&[0x8e39261e, 2]), text("+100"), text(hash), text("s")].concat();
    assert_eq!(
        requests(&output, FIREBASE),
        vec![secret("f1"), secret("f3"), secret("f4"), secret("f5")]
    );
}
