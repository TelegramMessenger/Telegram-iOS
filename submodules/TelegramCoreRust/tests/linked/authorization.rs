use crate::common::batch;
use serde_json::{json, Value};

const PHONE: &str = "+15550100101";
const HASH: &str = "fixture-hash";
const EMAIL: &str = "fixture@example.org";
const SEND_EMAIL: &str = "account.sendVerifyEmailCode";
const VERIFY_EMAIL: &str = "account.verifyEmail";
const RESET_EMAIL: &str = "auth.resetLoginEmail";
const RESEND: &str = "auth.resendCode";
const FIREBASE: &str = "auth.requestFirebaseSms";
const SIGN_IN: &str = "auth.signIn";
const GET_PASSWORD: &str = "account.getPassword";
const SIGN_UP: &str = "auth.signUp";
const RESET_ACCOUNT: &str = "account.deleteAccount";
const CHECK_RECOVERY: &str = "auth.checkRecoveryPassword";
const REPORT_MISSING: &str = "auth.reportMissingCode";
const INVALIDATE: &str = "account.invalidateSignInCodes";
const SMS: i32 = 0;
const CALL: i32 = 1;
const SMS_TAG: u32 = 0x72a3158c;
const CALL_TAG: u32 = 0x741cd3e3;

fn observe(mode: &str, actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let inputs =
        [json!({"mode": mode, "actions": actions, "replies": replies, "methods": methods})];
    batch("linked-authorization", &inputs).pop().unwrap()
}

fn expected(trace: Value, requests: Value) -> Value {
    json!({"trace": trace, "requests": requests})
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn tl(value: &str) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(entries: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn sent_code(kind: Vec<u8>, hash: &str, next: u32, timeout: u32) -> Vec<u8> {
    [
        words(&[0x5e002502, 6]),
        kind,
        tl(hash),
        words(&[next, timeout]),
    ]
    .concat()
}

fn payment(hash: &str) -> Vec<u8> {
    [
        words(&[0xf8827ebf]),
        tl("fixture.premium"),
        tl(hash),
        tl("support@example.org"),
        tl("Fixture support"),
        words(&[30]),
        tl("USD"),
        long(149),
    ]
    .concat()
}

fn authorized(peer: i64, phone: &str, days: u32) -> Vec<u8> {
    [
        words(&[0x2ea2c0d4, 2, days, 0xb1b8cc83, 0x410, 0]),
        long(peer),
        tl(phone),
    ]
    .concat()
}

fn verification(kind: &str, value: &str) -> Vec<u8> {
    let tag = match kind {
        "email" => 0x922e55a9,
        "apple" => 0x96d074fd,
        "google" => 0xdb909ec2,
        _ => unreachable!(),
    };
    [words(&[tag]), tl(value)].concat()
}

fn resend_request(hash: &str, reason: Option<&str>) -> Vec<u8> {
    [
        words(&[0xcae47523, if reason.is_some() { 1 } else { 0 }]),
        tl(PHONE),
        tl(hash),
        reason.map(tl).unwrap_or_default(),
    ]
    .concat()
}

fn sign_in_request(kind: &str, value: &str) -> Vec<u8> {
    let (flags, code) = if kind == "phone" {
        (1, tl(value))
    } else {
        (2, verification(kind, value))
    };
    [words(&[0x8d52a951, flags]), tl(PHONE), tl(HASH), code].concat()
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn seed(contents: &Value) -> Value {
    json!({"op": "seed", "testing": true, "dc": 2, "contents": contents})
}

fn state(contents: Value) -> Value {
    json!({"testing": true, "dc": 2, "contents": contents})
}

fn finish(values: &[Value]) -> Value {
    json!({"completed": true, "values": values, "error": null})
}

fn done() -> Value {
    finish(&[])
}

fn error(name: &str) -> Value {
    failure(json!(name))
}

fn failure(value: Value) -> Value {
    json!({"completed": false, "values": [], "error": value})
}

fn notices(mut outcome: Value, days: &[i32]) -> Value {
    outcome["noticeDays"] = json!(days);
    outcome
}

fn sent_type(kind: &str, length: i32) -> Value {
    json!({"kind": kind, "length": length})
}

fn confirmation(
    sent_type: Value,
    hash: &str,
    timeout: Option<i32>,
    next: Option<i32>,
    previous: Value,
    use_previous: bool,
) -> Value {
    json!({"kind": "confirmation", "number": PHONE, "type": sent_type, "hash": hash, "timeout": timeout,
           "next": next, "sync": false, "previous": previous, "usePrevious": use_previous})
}

fn challenge() -> Value {
    confirmation(
        sent_type("sms", 5),
        HASH,
        Some(12),
        Some(CALL),
        Value::Null,
        false,
    )
}

fn payment_state(hash: &str) -> Value {
    state(
        json!({"kind": "payment", "number": PHONE, "hash": hash, "product": "fixture.premium",
                 "days": 30, "email": "support@example.org", "subject": "Fixture support", "sync": false}),
    )
}

fn code(kind: &str, value: &str) -> Value {
    json!({"kind": kind, "value": value})
}

fn verify(operation: &str, kind: &str, value: &str) -> Value {
    json!({"op": operation, "code": code(kind, value)})
}

fn resend(secrets: Value) -> Value {
    json!({"op": "resend", "apiId": 1, "apiHash": "fixture", "secrets": secrets})
}

fn email_response(pattern: &str, length: u32) -> Vec<u8> {
    [words(&[0x811f854f]), tl(pattern), words(&[length])].concat()
}

#[test]
fn email_change_preserves_the_supplied_address_and_maps_six_errors() {
    let cases = [
        ("FLOOD_WAIT_3", "limitExceeded"),
        ("CODE_HASH_EXPIRED", "codeExpired"),
        ("PHONE_CODE_EXPIRED", "codeExpired"),
        ("EMAIL_INVALID", "invalidEmail"),
        ("EMAIL_NOT_ALLOWED", "emailNotAllowed"),
        ("OTHER", "generic"),
    ];
    let mut replies = vec![json!(email_response("f***@example.org", 6))];
    let mut trace = vec![finish(&[json!({"email": EMAIL, "length": 6})])];
    for (reply, name) in cases {
        replies.push(json!(reply));
        trace.push(error(name));
    }
    let action = json!({"op": "sendEmailChange", "email": EMAIL});
    let request = [words(&[0x98e037bb, 0x527d22eb]), tl(EMAIL)].concat();
    let actual = observe(
        "authorized",
        vec![action; trace.len()],
        json!({(SEND_EMAIL): replies}),
        &[SEND_EMAIL],
    );
    assert_eq!(
        actual,
        expected(
            json!(trace),
            json!({(SEND_EMAIL): vec![request; trace.len()]})
        )
    );
}

#[test]
fn verify_email_change_serializes_each_credential_kind() {
    let examples = [
        ("email", "004219"),
        ("apple", "fixture-apple"),
        ("google", "fixture-google"),
    ];
    let action = |kind, value| verify("verifyEmailChange", kind, value);
    let prefix = words(&[0x032da4cf, 0x527d22eb]);
    let mut actions: Vec<_> = examples
        .into_iter()
        .map(|(kind, value)| action(kind, value))
        .collect();
    actions.extend(vec![action("email", "004219"); 4]);
    let mut requests: Vec<_> = examples
        .into_iter()
        .map(|(kind, value)| [prefix.clone(), verification(kind, value)].concat())
        .collect();
    requests.extend(vec![requests[0].clone(); 4]);
    let verified = [words(&[0x2b96cd1b]), tl(EMAIL)].concat();
    let actual = observe(
        "authorized",
        actions,
        json!({(VERIFY_EMAIL): [
            verified, "EMAIL_TOKEN_INVALID", "CODE_INVALID", "FLOOD_WAIT_4", "EMAIL_VERIFY_EXPIRED", "EMAIL_NOT_ALLOWED", "OTHER"
        ]}),
        &[VERIFY_EMAIL],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                done(),
                error("invalidEmailToken"),
                error("invalidCode"),
                error("limitExceeded"),
                error("codeExpired"),
                error("emailNotAllowed"),
                error("generic")
            ]),
            json!({(VERIFY_EMAIL): requests})
        )
    );
}

#[test]
fn email_setup_replaces_a_challenge_only_after_success_and_stores_payment_details() {
    let original = confirmation(
        sent_type("sms", 5),
        HASH,
        Some(12),
        Some(CALL),
        json!({"kind": "phone", "country": 1, "number": "555"}),
        true,
    );
    let setup = confirmation(
        json!({"kind": "email", "pattern": "f***@example.org", "length": 8,
        "resetPeriod": null, "resetDate": null, "apple": false, "setup": true}),
        HASH,
        None,
        None,
        Value::Null,
        false,
    );
    let fresh = confirmation(
        sent_type("sms", 4),
        "fresh",
        Some(21),
        Some(CALL),
        Value::Null,
        false,
    );
    let send = json!({"op": "sendEmailSetup", "email": EMAIL});
    let verified = [words(&[0xe1bb0d61]), tl(EMAIL)].concat();
    let fresh_reply = [
        verified.clone(),
        sent_code(words(&[0xc000bba2, 4]), "fresh", CALL_TAG, 21),
    ]
    .concat();
    let payment_reply = [verified, payment("paid")].concat();
    let verify_prefix = [words(&[0x032da4cf, 0x4345be73]), tl(PHONE)].concat();
    let requests = [
        ("email", "0001", HASH),
        ("apple", "fixture-apple", HASH),
        ("google", "fixture-google", "fresh"),
    ]
    .map(|(kind, code, hash)| [verify_prefix.clone(), tl(hash), verification(kind, code)].concat());
    let send_request = [
        words(&[0x98e037bb, 0x4345be73]),
        tl(PHONE),
        tl(HASH),
        tl(EMAIL),
    ]
    .concat();
    let actual = observe(
        "unauthorized",
        vec![
            seed(&original),
            send.clone(),
            op("state"),
            send,
            op("state"),
            verify("verifyEmailSetup", "email", "0001"),
            op("state"),
            verify("verifyEmailSetup", "apple", "fixture-apple"),
            op("state"),
            verify("verifyEmailSetup", "google", "fixture-google"),
            op("state"),
        ],
        json!({(SEND_EMAIL): ["EMAIL_INVALID", email_response("f***@example.org", 8)],
               (VERIFY_EMAIL): ["PHONE_CODE_EXPIRED", fresh_reply, payment_reply]}),
        &[SEND_EMAIL, VERIFY_EMAIL],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                error("invalidEmail"),
                state(original),
                done(),
                state(setup.clone()),
                error("codeExpired"),
                state(setup),
                done(),
                state(fresh),
                done(),
                payment_state("paid"),
            ]),
            json!({(SEND_EMAIL): vec![send_request; 2], (VERIFY_EMAIL): requests})
        )
    );
}

#[test]
fn email_reset_uses_stored_challenge_fields_and_preserves_the_state_on_error() {
    let original = challenge();
    let reset = json!({"op": "resetEmail", "number": "unused-number", "hash": "unused-hash"});
    let mut actions = vec![seed(&original)];
    let mut trace = vec![json!(true)];
    for name in [
        "alreadyInProgress",
        "limitExceeded",
        "codeExpired",
        "generic",
    ] {
        actions.extend([reset.clone(), op("state")]);
        trace.extend([error(name), state(original.clone())]);
    }
    actions.extend([reset.clone(), op("state"), reset, op("state")]);
    let fresh = confirmation(
        sent_type("otherSession", 6),
        "fresh",
        Some(42),
        Some(SMS),
        Value::Null,
        false,
    );
    trace.extend([done(), state(fresh), done(), payment_state("paid")]);
    let reply = sent_code(words(&[0x3dbb5986, 6]), "fresh", SMS_TAG, 42);
    let actual = observe(
        "unauthorized",
        actions,
        json!({(RESET_EMAIL): [
            "TASK_ALREADY_EXISTS", "FLOOD_WAIT_9", "CODE_HASH_EXPIRED", "OTHER", reply, payment("paid")
        ]}),
        &[RESET_EMAIL],
    );
    let prefix = [words(&[0x7e960193]), tl(PHONE)].concat();
    let mut requests = vec![[prefix.clone(), tl(HASH)].concat(); 5];
    requests.push([prefix, tl("fresh")].concat());
    assert_eq!(
        actual,
        expected(json!(trace), json!({(RESET_EMAIL): requests}))
    );
}

#[test]
fn unrelated_state_rejects_login_operations_before_transport() {
    let original = json!({"kind": "phone", "country": 44, "number": "5550100"});
    let actual = observe(
        "unauthorized",
        vec![
            seed(&original),
            json!({"op": "sendEmailSetup", "email": EMAIL}),
            verify("verifyEmailSetup", "email", "00115"),
            json!({"op": "resetEmail", "number": PHONE, "hash": HASH}),
            verify("signIn", "phone", "00115"),
            resend(json!({})),
            op("toggle"),
            op("state"),
        ],
        json!({}),
        &[SEND_EMAIL, VERIFY_EMAIL, RESET_EMAIL, SIGN_IN, RESEND],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                error("generic"),
                error("generic"),
                error("generic"),
                notices(error("generic"), &[]),
                done(),
                done(),
                state(original)
            ]),
            json!({(SEND_EMAIL): [], (VERIFY_EMAIL): [], (RESET_EMAIL): [], (SIGN_IN): [], (RESEND): []})
        )
    );
}

#[test]
fn resend_preserves_the_prior_phrase_and_toggles_its_selection_until_payment() {
    let original = confirmation(
        json!({"kind": "phrase", "startsWith": "first"}),
        HASH,
        Some(12),
        Some(CALL),
        Value::Null,
        true,
    );
    let fresh = confirmation(
        sent_type("sms", 6),
        "next",
        Some(18),
        Some(SMS),
        original.clone(),
        false,
    );
    let mut selected = fresh.clone();
    selected["usePrevious"] = json!(true);
    let send = resend(json!({}));
    let actual = observe(
        "unauthorized",
        vec![
            seed(&original),
            send.clone(),
            op("state"),
            op("toggle"),
            op("state"),
            op("toggle"),
            op("state"),
            send,
            op("state"),
        ],
        json!({(RESEND): [sent_code(words(&[0xc000bba2, 6]), "next", SMS_TAG, 18), payment("paid")]}),
        &[RESEND],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                finish(&[Value::Null]),
                state(fresh.clone()),
                done(),
                state(selected),
                done(),
                state(fresh),
                finish(&[Value::Null]),
                payment_state("paid")
            ]),
            json!({(RESEND): [resend_request(HASH, None), resend_request("next", None)]})
        )
    );
}

#[test]
fn resend_requests_firebase_and_sends_an_explicit_fallback_reason_on_failure() {
    let firebase_type = [
        words(&[0x009fd736, 2]),
        tl("fixture-receipt"),
        words(&[5, 6]),
    ]
    .concat();
    let firebase = confirmation(
        json!({"kind": "firebase", "pushTimeout": 5, "length": 6}),
        "firebase-a",
        Some(40),
        Some(CALL),
        Value::Null,
        false,
    );
    let call = confirmation(
        sent_type("call", 4),
        "call",
        Some(45),
        Some(SMS),
        Value::Null,
        false,
    );
    let send = resend(json!({"fixture-receipt": "synthetic-push-value"}));
    let requests = ["firebase-a", "firebase-b"].map(|hash| {
        [
            words(&[0x8e39261e, 2]),
            tl(PHONE),
            tl(hash),
            tl("synthetic-push-value"),
        ]
        .concat()
    });
    let actual = observe(
        "unauthorized",
        vec![
            seed(&challenge()),
            send.clone(),
            op("state"),
            send,
            op("state"),
        ],
        json!({(RESEND): [sent_code(firebase_type.clone(), "firebase-a", CALL_TAG, 40),
                           sent_code(firebase_type, "firebase-b", CALL_TAG, 42),
                           sent_code(words(&[0x5353e5a7, 4]), "call", SMS_TAG, 45)],
               (FIREBASE): [words(&[0x997275b5]), "FIREBASE_UNAVAILABLE"]}),
        &[RESEND, FIREBASE],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                finish(&[Value::Null]),
                state(firebase),
                finish(&[Value::Null]),
                state(call)
            ]),
            json!({(RESEND): [resend_request(HASH, None), resend_request("firebase-a", None),
                          resend_request("firebase-b", Some("FIREBASE_SEND_CODE_ERROR"))], (FIREBASE): requests})
        )
    );
}

#[test]
fn resend_skips_missing_next_type_and_keeps_the_rpc_code_for_generic_failures() {
    let mut no_next = challenge();
    no_next["next"] = Value::Null;
    let original = challenge();
    let send = resend(json!({}));
    let mut actions = vec![seed(&no_next), send.clone(), op("state"), seed(&original)];
    let mut trace = vec![
        json!(true),
        failure(json!({"kind": "generic", "info": null})),
        state(no_next),
        json!(true),
    ];
    let cases = [
        ("FLOOD_WAIT_4", "limitExceeded"),
        ("PHONE_NUMBER_INVALID", "invalidPhoneNumber"),
        ("PHONE_NUMBER_FLOOD", "phoneLimitExceeded"),
        ("PHONE_NUMBER_BANNED", "phoneBanned"),
        ("UPDATE_APP_TO_LOGIN", "appOutdated"),
    ];
    let mut replies = Vec::new();
    for (reply, name) in cases {
        replies.push(reply);
        actions.extend([send.clone(), op("state")]);
        trace.extend([error(name), state(original.clone())]);
    }
    replies.push("424:FIXTURE_FAILURE");
    actions.extend([send, op("state")]);
    trace.extend([
        failure(json!({"kind": "generic", "info": [424, "FIXTURE_FAILURE"]})),
        state(original),
    ]);
    let actual = observe(
        "unauthorized",
        actions,
        json!({(RESEND): replies}),
        &[RESEND],
    );
    assert_eq!(
        actual,
        expected(
            json!(trace),
            json!({(RESEND): vec![resend_request(HASH, None); 6]})
        )
    );
}

#[test]
fn sign_in_maps_credential_errors_and_preserves_the_email_code_for_password_entry() {
    let original = challenge();
    let examples = [
        ("phone", "00251", "PHONE_CODE_INVALID", "invalidCode"),
        ("email", "00052", "EMAIL_CODE_INVALID", "invalidCode"),
        (
            "apple",
            "fixture-apple",
            "EMAIL_TOKEN_INVALID",
            "invalidEmailToken",
        ),
        (
            "google",
            "fixture-google",
            "EMAIL_ADDRESS_INVALID",
            "invalidEmailAddress",
        ),
    ];
    let mut actions = vec![seed(&original)];
    let mut trace = vec![json!(true)];
    let mut replies = Vec::new();
    let mut requests = Vec::new();
    for (kind, value, reply, name) in examples {
        actions.extend([verify("signIn", kind, value), op("state")]);
        trace.extend([notices(error(name), &[]), state(original.clone())]);
        replies.push(reply);
        requests.push(sign_in_request(kind, value));
    }
    let google = verify("signIn", "google", "fixture-google");
    for (reply, name) in [
        ("CODE_HASH_EXPIRED", "codeExpired"),
        ("FLOOD_WAIT_4", "limitExceeded"),
        ("OTHER", "generic"),
        ("401:SESSION_PASSWORD_NEEDED", "limitExceeded"),
        ("401:SESSION_PASSWORD_NEEDED", "generic"),
    ] {
        actions.extend([google.clone(), op("state")]);
        trace.extend([notices(error(name), &[]), state(original.clone())]);
        replies.push(reply);
    }
    actions.extend([google, op("state")]);
    replies.push("401:SESSION_PASSWORD_NEEDED");
    requests.extend(vec![sign_in_request("google", "fixture-google"); 6]);
    trace.extend([notices(finish(&[json!({"kind": "loggedIn"})]), &[]),
        state(json!({"kind": "password", "hint": "Fixture hint", "number": PHONE,
                     "code": code("google", "fixture-google"), "suggestReset": false, "sync": false}))]);
    let password = [
        words(&[0x957b50fb, 8]),
        tl("Fixture hint"),
        words(&[0xd45ab096, 0x4a8537]),
        tl(""),
    ]
    .concat();
    let actual = observe(
        "unauthorized",
        actions,
        json!({(SIGN_IN): replies,
        (GET_PASSWORD): ["FLOOD_WAIT_7", "OTHER", password]}),
        &[SIGN_IN, GET_PASSWORD],
    );
    assert_eq!(
        actual,
        expected(
            json!(trace),
            json!({(SIGN_IN): requests, (GET_PASSWORD): vec![words(&[0x548a30f5]); 3]})
        )
    );
}

fn terms(id: &str, text: &str, age: Option<i32>) -> Value {
    json!({"id": id, "text": text, "age": age, "entities": []})
}

fn notice(key: &str, values: &[u8]) -> Value {
    json!({"namespace": "contract", "key": key, "bytes": values})
}

fn record(id: i64, attributes: &[Value]) -> Value {
    json!({"id": id, "attributes": attributes})
}

fn authorized_state(peer: i64) -> Value {
    json!({"testing": true, "dc": 2, "peer": peer})
}

fn account_records(login: i64, mut records: Vec<Value>) -> Value {
    records.sort_by_key(|record| record["id"].as_i64().unwrap());
    json!({"login": login, "current": login, "auth": null, "records": records})
}

#[test]
fn sign_up_stores_server_terms_and_notices_and_selects_the_new_account() {
    let original = challenge();
    let local = terms("local", "Local terms", None);
    let server = terms("fixture-tos", "Server terms", Some(16));
    let sign_in =
        json!({"op": "signIn", "code": code("phone", "00061"), "terms": local, "save": "signup"});
    let result = |terms: &Value, sim| {
        notices(
            finish(&[json!({"kind": "signup", "number": PHONE, "hash": HASH,
        "code": code("phone", "00061"), "terms": terms, "sync": false, "sim": sim})]),
            &[],
        )
    };
    let pending = state(
        json!({"kind": "signup", "number": PHONE, "hash": HASH, "first": "", "last": "",
                               "terms": server, "sync": false, "sim": true}),
    );
    let wire_terms = [
        words(&[0x44747e9a, 3, 0x780a0310, 2, 0x7d748d04]),
        tl("fixture-tos"),
        tl("Server terms"),
        vector(&[]),
        words(&[16]),
    ]
    .concat();
    let submit = json!({"op": "signUp", "first": "Fixture", "last": "Person", "silent": true,
                        "forced": notice("forced", &[7]), "sim": notice("sim", &[1])});
    let mut actions = vec![
        json!({"op": "otherRecord", "sort": 9}),
        seed(&original),
        sign_in.clone(),
        sign_in,
        op("state"),
        json!({"op": "begin", "save": "signup"}),
        op("state"),
    ];
    for _ in 0..4 {
        actions.extend([submit.clone(), op("state")]);
    }
    actions.extend([submit, op("state"), op("contacts"),
        json!({"op": "notices", "keys": [{"namespace": "contract", "key": "forced"}, {"namespace": "contract", "key": "sim"}]}),
        op("records")]);
    let actual = observe(
        "unauthorized",
        actions,
        json!({
            (SIGN_IN): ["PHONE_NUMBER_UNOCCUPIED", wire_terms],
            (SIGN_UP): ["FIRSTNAME_INVALID", "LASTNAME_INVALID", "PHONE_CODE_EXPIRED", words(&[0x44747e9a, 0]),
                        authorized(77, "42001", 7)],
        }),
        &[SIGN_IN, SIGN_UP],
    );
    let old = actual["trace"][0].as_i64().unwrap();
    let login = actual["trace"][19]["login"].as_i64().unwrap();
    assert_ne!(old, login);
    let records = account_records(
        login,
        vec![
            record(old, &[json!({"kind": "sortOrder", "value": 9})]),
            record(
                login,
                &[
                    json!({"kind": "environment", "value": 1}),
                    json!({"kind": "sortOrder", "value": 10}),
                    json!({"kind": "support"}),
                ],
            ),
        ],
    );
    let request = [
        words(&[0xaac7b717, 1]),
        tl(PHONE),
        tl(HASH),
        tl("Fixture"),
        tl("Person"),
    ]
    .concat();
    assert_eq!(
        actual,
        expected(
            json!([
                old,
                true,
                result(&local, false),
                result(&server, true),
                state(original),
                done(),
                pending,
                notices(error("invalidFirstName"), &[]),
                pending,
                notices(error("invalidLastName"), &[]),
                pending,
                notices(error("codeExpired"), &[]),
                pending,
                notices(error("generic"), &[]),
                pending,
                notices(finish(&[Value::Null, Value::Null]), &[7]),
                authorized_state(77),
                false,
                [[7], [1]],
                records,
            ]),
            json!({(SIGN_IN): vec![sign_in_request("phone", "00061"); 2], (SIGN_UP): vec![request; 5]})
        )
    );
}

#[test]
fn sign_in_persists_the_authorized_peer_contact_preference_and_password_notice() {
    let actual = observe(
        "unauthorized",
        vec![
            seed(&challenge()),
            json!({"op": "signIn", "code": code("phone", "00181"), "forced": notice("sign-in", &[12])}),
            op("state"),
            op("contacts"),
            json!({"op": "notices", "keys": [{"namespace": "contract", "key": "sign-in"}]}),
            op("records"),
        ],
        json!({(SIGN_IN): [authorized(81, "15550123", 12)]}),
        &[SIGN_IN],
    );
    let login = actual["trace"][5]["login"].as_i64().unwrap();
    let records = account_records(
        login,
        vec![record(
            login,
            &[
                json!({"kind": "environment", "value": 1}),
                json!({"kind": "sortOrder", "value": 1}),
            ],
        )],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                notices(finish(&[json!({"kind": "loggedIn"})]), &[12]),
                authorized_state(81),
                false,
                [[12]],
                records,
            ]),
            json!({(SIGN_IN): [sign_in_request("phone", "00181")]})
        )
    );
}

#[test]
fn account_reset_keeps_failures_intact_updates_waits_and_clears_only_eligible_states() {
    let password = json!({"kind": "password", "hint": "Fixture hint", "number": PHONE,
                          "code": code("phone", "11111"), "suggestReset": true, "sync": false});
    let unrelated = challenge();
    let mut actions = vec![seed(&password)];
    let mut trace = vec![json!(true)];
    for error_name in ["limitExceeded", "generic", "generic"] {
        actions.extend([op("resetAccount"), op("state")]);
        trace.extend([error(error_name), state(password.clone())]);
    }
    for _ in 0..2 {
        actions.extend([op("clock"), op("resetAccount"), op("clock"), op("state")]);
    }
    actions.extend([
        op("resetAccount"),
        op("state"),
        seed(&unrelated),
        op("resetAccount"),
        op("state"),
    ]);
    let actual = observe(
        "unauthorized",
        actions,
        json!({(RESET_ACCOUNT): [
            "2FA_RECENT_CONFIRM", "2FA_CONFIRM_WAIT_invalid", "OTHER", "2FA_CONFIRM_WAIT_120", "2FA_CONFIRM_WAIT_180",
            words(&[0x997275b5]), words(&[0x997275b5]),
        ]}),
        &[RESET_ACCOUNT],
    );
    for (index, delay) in [(7, 120), (11, 180)] {
        let before = actual["trace"][index].as_i64().unwrap();
        let after = actual["trace"][index + 2].as_i64().unwrap();
        let wait = actual["trace"][index + 3]["contents"]["until"]
            .as_i64()
            .unwrap();
        assert!((before + delay..=after + delay).contains(&wait));
        trace.extend([
            json!(before),
            finish(&[Value::Null]),
            json!(after),
            state(json!({"kind": "resetWait", "until": wait, "number": PHONE, "sync": false})),
        ]);
    }
    trace.extend([
        finish(&[Value::Null]),
        state(json!({"kind": "empty"})),
        json!(true),
        finish(&[Value::Null]),
        state(unrelated),
    ]);
    assert_eq!(
        actual,
        expected(
            json!(trace),
            json!({(RESET_ACCOUNT): vec![words(&[0xa2c0cf74, 0, 0]); 7]})
        )
    );
}

#[test]
fn recovery_code_checks_missing_code_reports_and_invalidation_preserve_opaque_inputs() {
    let check = json!({"op": "checkRecovery", "code": "00027"});
    let report = json!({"op": "reportMissing", "number": PHONE, "hash": HASH, "mnc": "001"});
    let invalidate = json!({"op": "invalidate", "codes": ["00111", "00222"]});
    let actual = observe(
        "authorized",
        vec![
            check.clone(),
            check.clone(),
            check.clone(),
            check,
            report.clone(),
            report,
            invalidate,
        ],
        json!({(CHECK_RECOVERY): [words(&[0x997275b5]), "FLOOD_WAIT_8", "PASSWORD_RECOVERY_EXPIRED", "CODE_INVALID"],
               (REPORT_MISSING): [words(&[0xbc799737]), "OTHER"], (INVALIDATE): [words(&[0x997275b5])]}),
        &[CHECK_RECOVERY, REPORT_MISSING, INVALIDATE],
    );
    let check = [words(&[0x0d36bf79]), tl("00027")].concat();
    let report = [words(&[0xcb9deff6]), tl(PHONE), tl(HASH), tl("001")].concat();
    let invalidate = [words(&[0xca8ae8ba]), vector(&[tl("00111"), tl("00222")])].concat();
    assert_eq!(
        actual,
        expected(
            json!([
                done(),
                error("limitExceeded"),
                error("expired"),
                error("invalidCode"),
                done(),
                error("generic"),
                done()
            ]),
            json!({(CHECK_RECOVERY): vec![check; 4], (REPORT_MISSING): [report, report], (INVALIDATE): [invalidate]})
        )
    );
}
