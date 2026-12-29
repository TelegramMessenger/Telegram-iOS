use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEND: &str = "account.sendChangePhoneCode";
const RESEND: &str = "auth.resendCode";
const FIREBASE: &str = "auth.requestFirebaseSms";
const CHANGE: &str = "account.changePhone";
const REGISTER: &str = "account.registerDevice";
const UNREGISTER: &str = "account.unregisterDevice";
const ACCEPT: &str = "help.acceptTermsOfService";
const BOTS: &str = "account.getConnectedBots";
const CONFIRM: &str = "account.confirmBotConnection";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = (value.len() as u32).to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input = json!({"replies":replies,"actions":actions,"methods":methods});
    assert_eq!(
        crate::common::batch("linked-engine_account_phone", &[input])[0],
        json!({"trace":trace,"requests":requests})
    );
}
fn sent(kind: Bytes, hash: &str, next: Option<u32>, timeout: Option<u32>) -> Bytes {
    let flags = if next.is_some() { 2 } else { 0 } | if timeout.is_some() { 4 } else { 0 };
    let mut data = join(&[words(&[0x5e002502, flags]), kind, text(hash)]);
    if let Some(next) = next {
        data.extend(words(&[next]));
    }
    if let Some(timeout) = timeout {
        data.extend(words(&[timeout]));
    }
    data
}
fn app(length: u32) -> Bytes {
    words(&[0x3dbb5986, length])
}
fn sms(length: u32) -> Bytes {
    words(&[0xc000bba2, length])
}
fn firebase(receipt: Option<(&str, u32)>, length: u32) -> Bytes {
    match receipt {
        Some((receipt, timeout)) => join(&[
            words(&[0x009fd736, 2]),
            text(receipt),
            words(&[timeout, length]),
        ]),
        None => words(&[0x009fd736, 0, length]),
    }
}
fn send_request(phone: &str, push: Option<(&str, bool)>) -> Bytes {
    let mut data = join(&[words(&[0x82574ae5]), text(phone)]);
    match push {
        Some((token, sandbox)) => data.extend(join(&[
            words(&[0xf1313709, 32 | 128 | 256]),
            text(token),
            words(&[if sandbox { YES } else { NO }]),
        ])),
        None => data.extend(words(&[0xf1313709, 32])),
    }
    data
}
fn resend_request(phone: &str, hash: &str, reason: Option<&str>) -> Bytes {
    let mut data = join(&[
        words(&[0xcae47523, u32::from(reason.is_some())]),
        text(phone),
        text(hash),
    ]);
    if let Some(reason) = reason {
        data.extend(text(reason));
    }
    data
}
fn firebase_request(phone: &str, hash: &str, secret: &str) -> Bytes {
    join(&[
        words(&[0x8e39261e, 2]),
        text(phone),
        text(hash),
        text(secret),
    ])
}
fn value(kind: &str, hash: &str, timeout: Value, next: Value) -> Value {
    json!([[kind, hash, timeout, next], "done"])
}
fn failed(name: &str) -> Value {
    json!([["error", name]])
}

#[test]
fn code_requests_encode_push_settings_and_map_every_server_error() {
    let success = join(&[
        words(&[0x2390fe44, 0x2ea2c0d4, 0]),
        words(&[0xd3bc4b7a, 5, 0]),
    ]);
    run(
        json!({(SEND):[
            sent(app(5), "h1", Some(0x72a3158c), Some(60)),
            sent(sms(6), "h2", Some(0x741cd3e3), None),
            "FLOOD_WAIT_9", "PHONE_NUMBER_INVALID", "PHONE_NUMBER_OCCUPIED", "PHONE_NUMBER_BANNED", "OTHER",
            success,
        ]}),
        json!([
            ["request", "111", null, null],
            ["request", "222", ["push-token", true], null],
            ["request", "1", ["t2", false], null],
            ["request", "2", null, null],
            ["request", "3", null, null],
            ["request", "4", null, null],
            ["request", "5", null, null],
            ["request", "6", null, null, "short"],
        ]),
        json!([
            value("otherSession(length: 5)", "h1", json!(60), json!("sms")),
            value("sms(length: 6)", "h2", json!(null), json!("call")),
            failed("limitExceeded"),
            failed("invalidPhoneNumber"),
            failed("phoneNumberOccupied"),
            failed("phoneBanned"),
            failed("generic"),
            ["pending"],
        ]),
        json!({(SEND):[
            send_request("111", None),
            send_request("222", Some(("push-token", true))),
            send_request("1", Some(("t2", false))),
            send_request("2", None),
            send_request("3", None),
            send_request("4", None),
            send_request("5", None),
            send_request("6", None),
        ]}),
    );
}

#[test]
fn firebase_receipts_send_the_secret_or_fall_back_to_resend_with_a_reason() {
    run(
        json!({
            (SEND):[
                sent(firebase(Some(("r1", 5)), 6), "f1", None, Some(30)),
                sent(firebase(Some(("", 5)), 7), "f2", None, None),
                sent(firebase(Some(("absent", 0)), 6), "f3", None, None),
                sent(firebase(None, 6), "f4", None, None),
                sent(firebase(Some(("many", 1)), 6), "f5", None, None),
            ],
            (FIREBASE):[words(&[YES]), "REJECTED"],
            (RESEND):[sent(sms(4), "r2", None, None), "PHONE_NUMBER_OCCUPIED"],
        }),
        json!([
            ["request", "111", null, {"r1":"s1"}],
            ["request", "222", null, {"other":"s2"}],
            ["request", "333", null, null],
            ["request", "444", null, {"x":"y"}],
            ["request", "555", null, {"a":"1","b":"2"}],
        ]),
        json!([
            value(
                "firebase(pushTimeout: Optional(5), length: 6)",
                "f1",
                json!(30),
                json!(null)
            ),
            value("sms(length: 4)", "r2", json!(null), json!(null)),
            failed("phoneNumberOccupied"),
            ["done"],
            ["done"],
        ]),
        json!({
            (SEND):[send_request("111", None), send_request("222", None), send_request("333", None), send_request("444", None), send_request("555", None)],
            (FIREBASE):[firebase_request("111", "f1", "s1"), firebase_request("222", "f2", "s2")],
            (RESEND):[
                resend_request("222", "f2", Some("FIREBASE_SEND_CODE_ERROR")),
                resend_request("333", "f3", Some("FIREBASE_PUSH_TIMEOUT")),
            ],
        }),
    );
}

#[test]
fn next_code_requests_have_no_reason_and_repeat_the_firebase_rules() {
    let success = join(&[
        words(&[0x2390fe44, 0x2ea2c0d4, 0]),
        words(&[0xd3bc4b7a, 5, 0]),
    ]);
    run(
        json!({
            (RESEND):[
                sent(app(5), "a", Some(0x741cd3e3), Some(9)),
                "FLOOD_WAIT_1", "PHONE_NUMBER_INVALID", "PHONE_NUMBER_OCCUPIED", "PHONE_NUMBER_BANNED",
                sent(firebase(Some(("r1", 5)), 6), "b", None, None),
                sent(firebase(Some(("", 5)), 6), "c", None, None),
                sent(sms(3), "d", None, None),
                sent(firebase(Some(("absent", 0)), 6), "e", None, None),
                sent(sms(2), "g", Some(0x72a3158c), None),
                sent(firebase(None, 6), "i", None, None),
                sent(firebase(Some(("many", 1)), 6), "j", None, None),
                success,
            ],
            (FIREBASE):[words(&[NO]), "REJECTED"],
        }),
        json!([
            ["next", "1", "h", null],
            ["next", "2", "h", null],
            ["next", "3", "h", null],
            ["next", "4", "h", null],
            ["next", "5", "h", null],
            ["next", "6", "h", {"r1":"s1"}],
            ["next", "7", "h", {"only":"s2"}],
            ["next", "8", "h", null],
            ["next", "9", "h", {"x":"y"}],
            ["next", "10", "h", {"a":"1","b":"2"}],
            ["next", "11", "h", null, "short"],
        ]),
        json!([
            value("otherSession(length: 5)", "a", json!(9), json!("call")),
            failed("limitExceeded"),
            failed("invalidPhoneNumber"),
            failed("phoneNumberOccupied"),
            failed("generic"),
            value(
                "firebase(pushTimeout: Optional(5), length: 6)",
                "b",
                json!(null),
                json!(null)
            ),
            value("sms(length: 3)", "d", json!(null), json!(null)),
            value("sms(length: 2)", "g", json!(null), json!("sms")),
            ["done"],
            ["done"],
            ["pending"],
        ]),
        json!({
            (RESEND):[
                resend_request("1", "h", None),
                resend_request("2", "h", None),
                resend_request("3", "h", None),
                resend_request("4", "h", None),
                resend_request("5", "h", None),
                resend_request("6", "h", None),
                resend_request("7", "h", None),
                resend_request("7", "c", Some("FIREBASE_SEND_CODE_ERROR")),
                resend_request("8", "h", None),
                resend_request("8", "e", Some("FIREBASE_PUSH_TIMEOUT")),
                resend_request("9", "h", None),
                resend_request("10", "h", None),
                resend_request("11", "h", None),
            ],
            (FIREBASE):[firebase_request("6", "b", "s1"), firebase_request("7", "c", "s2")],
        }),
    );
}

#[test]
fn changing_the_number_stores_the_returned_user_only_on_success() {
    let user = join(&[
        words(&[0xb1b8cc83, 1 | 2 | 16 | 1024, 0, 1000, 0, 77, 0]),
        text("Renamed"),
        text("888"),
    ]);
    let request = |phone: &str, hash: &str, code: &str| {
        join(&[words(&[0x70c32edb]), text(phone), text(hash), text(code)])
    };
    run(
        json!({(CHANGE):["FLOOD_WAIT_2", "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "OTHER", user]}),
        json!([
            ["change", "888", "h", "1"],
            ["change", "888", "h", "2"],
            ["change", "888", "h", "3"],
            ["change", "888", "h", "4"],
            ["user", 1000],
            ["change", "888", "h", "5"],
            ["user", 1000],
        ]),
        json!([
            failed("limitExceeded"),
            failed("invalidCode"),
            failed("codeExpired"),
            failed("generic"),
            null,
            ["value", "done"],
            ["Renamed", "888"],
        ]),
        json!({(CHANGE):[
            request("888", "h", "1"), request("888", "h", "2"), request("888", "h", "3"),
            request("888", "h", "4"), request("888", "h", "5"),
        ]}),
    );
}

#[test]
fn device_registration_picks_the_token_kind_secret_and_invalidation_result() {
    let token = [0xab_u8, 0x01, 0xff];
    let secret = [0xaa_u8; 256];
    let register = |flags: u32, kind: u32, sandbox: u32, key: &[u8], others: &[u32]| {
        let mut data = join(&[
            words(&[0xec86017a, flags, kind]),
            text("ab01ff"),
            words(&[sandbox]),
            blob(key),
            words(&[VECTOR, others.len() as u32]),
        ]);
        for other in others {
            data.extend(words(&[*other, 0]));
        }
        data
    };
    let unregister = |kind: u32, others: &[u32]| {
        let mut data = join(&[
            words(&[0x6a0d3206, kind]),
            text("ab01ff"),
            words(&[VECTOR, others.len() as u32]),
        ]);
        for other in others {
            data.extend(words(&[*other, 0]));
        }
        data
    };
    run(
        json!({
            (REGISTER):[words(&[YES]), "TOKEN_WAS_INVALIDATED", "SOMETHING_ELSE", words(&[NO])],
            (UNREGISTER):[words(&[YES]), words(&[NO])],
        }),
        json!([
            ["register", token, "aps", true, [5, 6], true],
            ["register", token, "apsEncrypted", false, [], false],
            ["register", token, "voip", false, [7], false],
            ["register", token, "aps", false, [], false],
            ["unregister", token, "aps", [9]],
            ["unregister", token, "voip", []],
        ]),
        json!([
            [true, "done"],
            [false, "done"],
            [true, "done"],
            [true, "done"],
            ["done"],
            ["done"],
        ]),
        json!({
            (REGISTER):[
                register(1, 1, YES, &[], &[5, 6]),
                register(0, 1, NO, &secret, &[]),
                register(0, 9, NO, &secret, &[7]),
                register(0, 1, NO, &[], &[]),
            ],
            (UNREGISTER):[unregister(1, &[9]), unregister(9, &[])],
        }),
    );
}

#[test]
fn accepting_terms_clears_the_pending_update_only_when_the_server_answers() {
    let accept = |id: &str| join(&[words(&[0xee72f79a, 0x7d748d04]), text(id)]);
    run(
        json!({(ACCEPT):["DECLINED", words(&[NO])]}),
        json!([
            ["terms"],
            ["pendingTerms", "v7"],
            ["terms"],
            ["accept", "v7"],
            ["terms"],
            ["accept", "v7"],
            ["terms"],
        ]),
        json!([null, "v7", ["done"], "v7", ["done"], null]),
        json!({(ACCEPT):[accept("v7"), accept("v7")]}),
    );
}

#[test]
fn bot_connection_review_confirms_only_a_bot_known_after_the_refresh() {
    let bot = words(&[0xb1b8cc83, 1, 0, 61, 0, 4061, 0]);
    let listed = |users: &[Bytes]| {
        let mut data = words(&[0x17d7f87b, VECTOR, 0, VECTOR, users.len() as u32]);
        for user in users {
            data.extend(user);
        }
        data
    };
    let confirm = words(&[0x67ed1f68, 0xf21158c6, 61, 0, 4061, 0]);
    run(
        json!({
            (BOTS):["UNAVAILABLE", listed(&[]), listed(&[bot]), listed(&[])],
            (CONFIRM):["REFUSED", words(&[YES])],
        }),
        json!([
            ["review", 61],
            ["review", 61],
            ["review", 61],
            ["review", 61],
        ]),
        json!([["done"], ["done"], ["done"], ["done"]]),
        json!({
            (BOTS):[words(&[0x4ea4c80f]), words(&[0x4ea4c80f]), words(&[0x4ea4c80f]), words(&[0x4ea4c80f])],
            (CONFIRM):[confirm.clone(), confirm],
        }),
    );
}
