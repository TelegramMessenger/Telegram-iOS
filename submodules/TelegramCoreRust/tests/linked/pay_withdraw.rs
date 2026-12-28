use serde_json::{json, Value};

type Bytes = Vec<u8>;
const URL: &str = "payments.getStarGiftWithdrawalUrl";
const WITHDRAW: &str = "payments.withdrawStarGift";
const PASSWORD: &str = "account.getPassword";
const GIFTS: &str = "payments.getStarGifts";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(s: &str) -> Bytes {
    raw(s.as_bytes())
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn call(method: u32, parts: &[Bytes]) -> Bytes {
    [words(&[method]), parts.concat()].concat()
}
fn slug(name: &str) -> Bytes {
    call(0x2085c238, &[text(name)])
}
fn url_request(gift: Bytes, token: &[u8]) -> Bytes {
    call(0xc8ca817b, &[words(&[0]), gift, raw(token)])
}
fn url(value: &str) -> Bytes {
    call(0x84aa3a9c, &[text(value)])
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_withdraw",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

const ERRORS: [(i32, &str, &str); 9] = [
    (406, "ANY_TEXT", "serverProvided ANY_TEXT"),
    (420, "FLOOD_WAIT_3", "limitExceeded"),
    (400, "PASSWORD_MISSING", "twoStepAuthMissing"),
    (400, "PASSWORD_TOO_FRESH_5", "twoStepAuthTooFresh 5"),
    (400, "PASSWORD_TOO_FRESH_x", "generic"),
    (400, "SESSION_TOO_FRESH_6", "authSessionTooFresh 6"),
    (400, "SESSION_TOO_FRESH_x", "generic"),
    (400, "PASSWORD_HASH_INVALID", "requestPassword"),
    (400, "TMP_PASSWORD_EXPIRED", "requestPassword"),
];

#[test]
fn a_cached_token_authorizes_withdrawal_and_is_dropped_when_rejected() {
    let token = [7u8, 8, 9];
    let mut replies = vec![json!(url("https://w.test"))];
    let mut actions = vec![
        json!(["url", ["slug", "a"], null]),
        json!(["token", 100, token]),
        json!(["url", ["slug", "a"], null]),
        json!(["token", i32::MAX, token]),
        json!(["url", ["slug", "a"], null]),
        json!(["url", ["peer", 999, 1], null]),
        json!(["url", ["slug", "a"], ""]),
    ];
    let mut expected = vec![
        json!("requestPassword"),
        json!("requestPassword"),
        json!("url https://w.test"),
        json!("generic"),
        json!("invalidPassword"),
    ];
    for (code, error, result) in ERRORS {
        replies.push(json!({"code":code,"error":error}));
        actions.push(json!(["token", i32::MAX, token]));
        actions.push(json!(["url", ["slug", "a"], null]));
        actions.push(json!(["cachedToken"]));
        expected.push(json!(result));
        expected.push(if result == "requestPassword" {
            json!(null)
        } else {
            json!(token)
        });
    }
    let out = run(json!({ (URL): replies }), Value::Array(actions));
    assert_eq!(out["results"], Value::Array(expected));
    let request = url_request(slug("a"), &token);
    assert_eq!(out["requests"][URL], json!(vec![request; 10]));
}

#[test]
fn withdrawing_reports_each_server_error_and_keeps_the_flag() {
    let token = [1u8];
    let mut replies = vec![json!(words(&[0x997275b5]))];
    let mut actions = vec![
        json!(["withdraw", ["slug", "a"], false, null]),
        json!(["token", i32::MAX, token]),
        json!(["withdraw", ["slug", "a"], true, null]),
        json!(["withdraw", ["slug", "a"], false, ""]),
    ];
    let mut expected = vec![
        json!("requestPassword"),
        json!("ok"),
        json!("invalidPassword"),
    ];
    for (code, error, result) in ERRORS {
        replies.push(json!({"code":code,"error":error}));
        actions.push(json!(["token", i32::MAX, token]));
        actions.push(json!(["withdraw", ["slug", "a"], false, null]));
        expected.push(json!(result));
    }
    let out = run(json!({ (WITHDRAW): replies }), Value::Array(actions));
    assert_eq!(out["results"], Value::Array(expected));
    let request = |flags: u32| call(0xec2030ae, &[words(&[flags]), slug("a"), raw(&token)]);
    let mut sent = vec![request(1)];
    sent.extend(vec![request(0); 9]);
    assert_eq!(out["requests"][WITHDRAW], json!(sent));
}

#[test]
fn a_password_is_checked_against_the_account_before_requesting_a_token() {
    let unset = call(
        0x957b50fb,
        &[
            words(&[0]),
            words(&[0xd45ab096]),
            words(&[0x004a8537]),
            raw(&[1]),
        ],
    );
    let out = run(
        json!({ (PASSWORD): [unset, "PASSWORD_HASH_INVALID", "PASSWORD_FIXTURE"] }),
        json!([
            ["url", ["slug", "a"], "secret"],
            ["url", ["slug", "a"], "secret"],
            ["url", ["slug", "a"], "secret"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!(["generic", "invalidPassword", "generic"])
    );
    assert_eq!(
        out["requests"][PASSWORD],
        json!(vec![words(&[0x548a30f5]); 3])
    );
}

#[test]
fn availability_is_probed_with_an_empty_token() {
    let errors = [
        ("PASSWORD_HASH_INVALID", "requestPassword"),
        ("TMP_PASSWORD_INVALID", "requestPassword"),
        ("PASSWORD_MISSING", "twoStepAuthMissing"),
        ("PASSWORD_TOO_FRESH_7", "twoStepAuthTooFresh 7"),
        ("PASSWORD_TOO_FRESH_x", "generic"),
        ("SESSION_TOO_FRESH_8", "authSessionTooFresh 8"),
        ("SESSION_TOO_FRESH_x", "generic"),
        ("OTHER_FIXTURE", "generic"),
    ];
    let mut replies: Vec<Value> = vec![json!(url("u"))];
    replies.extend(errors.iter().map(|x| json!(x.0)));
    let mut actions = vec![json!(["check", ["peer", 999, 1]])];
    actions.extend((0..replies.len()).map(|_| json!(["check", ["slug", "a"]])));
    let out = run(json!({ (URL): replies }), Value::Array(actions));
    let mut expected = vec![json!("generic"), json!("ok")];
    expected.extend(errors.iter().map(|x| json!(x.1)));
    assert_eq!(out["results"], Value::Array(expected));
    assert_eq!(
        out["requests"][URL],
        json!(vec![url_request(slug("a"), &[]); 9])
    );
}

fn document(id: i64) -> Bytes {
    call(
        0x8fd4c4d8,
        &[
            words(&[0]),
            long(id),
            long(id + 1),
            raw(&[1]),
            int(100),
            text("image/webp"),
            long(10),
            int(4),
            vector(vec![]),
        ],
    )
}
fn unique(attributes: Vec<Bytes>) -> Bytes {
    call(
        0xc6f3afb3,
        &[
            words(&[0]),
            long(1),
            long(2),
            text("U"),
            text("u"),
            int(1),
            vector(attributes),
            int(1),
            int(2),
        ],
    )
}

#[test]
fn the_gift_catalog_is_refreshed_with_its_hash_and_models_name_the_item_file() {
    let generic = call(
        0x313a9547,
        &[words(&[0]), long(3), document(3), long(5), long(4)],
    );
    let catalog = call(
        0x2ed82995,
        &[
            int(41),
            vector(vec![generic]),
            vector(vec![]),
            vector(vec![]),
        ],
    );
    let pattern = call(0x4e7085ea, &[text("p"), document(9), words(&[0xf08d516b])]);
    let model = call(
        0x565251e2,
        &[words(&[0]), text("m"), document(8), words(&[0xf08d516b])],
    );
    let out = run(
        json!({ (GIFTS): [catalog, words(&[0xa388a368]), words(&[0xa388a368])] }),
        json!([
            ["cachedGifts"],
            ["keepUpdated"],
            ["cachedGifts"],
            ["keepUpdated"],
            ["managed", 3],
            ["cachedGifts"],
            ["itemFile", unique(vec![pattern.clone(), model])],
            ["itemFile", unique(vec![pattern])]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([null, true, ["g3"], true, 3, ["g3"], 8, null])
    );
    let get = |hash: i32| call(0xc4563590, &[int(hash)]);
    assert_eq!(out["requests"][GIFTS], json!([get(0), get(41), get(41)]));
}
