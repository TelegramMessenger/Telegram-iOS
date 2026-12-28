use serde_json::{json, Value};

type Bytes = Vec<u8>;
const URL: &str = "payments.getStarGiftWithdrawalUrl";
const WITHDRAW: &str = "payments.withdrawStarGift";
const PASSWORD: &str = "account.getPassword";
const TOKEN: &str = "account.getTmpPassword";
const PRIME: &str = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const SERVER: &str = "61ee2df340f38320cab1847bd9aa5090491438fda628ccc02e132dbfe3017672d507b6471190a3ac7117187ec62cc36138b60b37cc6ba5cd4485cd4926c97e8ba1f958c04a00343f0295075d2396fe18bbbec98e59b7e95c34aff2dc340a197752baf77a2ce0a61ecacae258ff58f9c4893d4e6dd1afbc49db1138781f20da0adabffee6f7ba86940de6d015a4d4c55ddbb1259408ab855ff36f19c1b92ca8a54a39cd9fef6d0c496ed0b04c9b013c9182393a65248365fc2d429445db45d2628fafeb572eb4f6724715296e3f84becb9c9f7cc9d95bdc4ed38abf96b91c41132a928f790ffa23cf994b02830c7437d30af9d428c5205db6ebf8a5bd206bb062";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn blob(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        words(&[254 | (data.len() as u32) << 8])
    };
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn hex(value: &str) -> Bytes {
    (0..value.len() / 2)
        .map(|index| u8::from_str_radix(&value[index * 2..index * 2 + 2], 16).unwrap())
        .collect()
}
fn call(method: u32, parts: &[Bytes]) -> Bytes {
    [words(&[method]), parts.concat()].concat()
}
fn account_password() -> Bytes {
    call(
        0x957b50fb,
        &[
            words(&[4]),
            words(&[0x3a912d4a]),
            blob(&[1; 8]),
            blob(&[2; 8]),
            words(&[3]),
            blob(&hex(PRIME)),
            blob(&hex(SERVER)),
            5150i64.to_le_bytes().to_vec(),
            words(&[0xd45ab096]),
            words(&[0x004a8537]),
            blob(&[4; 16]),
        ],
    )
}
fn temporary(token: &[u8], until: i32) -> Bytes {
    call(0xdb64fd34, &[blob(token), until.to_le_bytes().to_vec()])
}
fn slug(name: &str) -> Bytes {
    call(0x2085c238, &[blob(name.as_bytes())])
}
fn url(value: &str) -> Bytes {
    call(0x84aa3a9c, &[blob(value.as_bytes())])
}
fn url_request(name: &str, token: &[u8]) -> Bytes {
    call(0xc8ca817b, &[words(&[0]), slug(name), blob(token)])
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_password",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

fn assert_proofs(requests: &Value, count: usize) {
    let requests: Vec<Bytes> = serde_json::from_value(requests.clone()).unwrap();
    assert_eq!(requests.len(), count);
    for request in requests {
        let prefix = call(
            0x449e0b51,
            &[words(&[0xd27ff082]), 5150i64.to_le_bytes().to_vec()],
        );
        assert_eq!(request[..16], prefix[..]);
        assert_eq!(request.len(), 16 + 260 + 36 + 4);
        assert_eq!(request[16..20], words(&[254 | 256 << 8])[..]);
        assert_eq!(request[276], 32);
        assert_eq!(request[312..], words(&[600])[..]);
    }
}

#[test]
fn a_password_buys_a_ten_minute_token_that_is_cached_for_later_requests() {
    let out = run(
        json!({
            (PASSWORD): [account_password()],
            (TOKEN): [temporary(&[9, 8], i32::MAX)],
            (URL): [url("https://a.test"), url("https://b.test")]
        }),
        json!([
            ["url", "a", null],
            ["url", "a", "secret"],
            ["cachedToken"],
            ["url", "b", null]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            "requestPassword",
            "url https://a.test",
            [[9, 8], i32::MAX, false],
            "url https://b.test"
        ])
    );
    assert_eq!(out["requests"][PASSWORD], json!([words(&[0x548a30f5])]));
    assert_proofs(&out["requests"][TOKEN], 1);
    assert_eq!(
        out["requests"][URL],
        json!([url_request("a", &[9, 8]), url_request("b", &[9, 8])])
    );
}

#[test]
fn a_token_request_that_fails_caches_nothing_and_sends_no_withdrawal() {
    let out = run(
        json!({
            (PASSWORD): [account_password(), account_password(), account_password(), account_password()],
            (TOKEN): ["FLOOD_WAIT_3", "PASSWORD_HASH_INVALID", "TOKEN_FIXTURE", "FLOOD_WAIT_3"],
            (URL): []
        }),
        json!([
            ["url", "a", "secret"],
            ["url", "a", "secret"],
            ["url", "a", "secret"],
            ["withdraw", "a", "secret"],
            ["cachedToken"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            "limitExceeded",
            "invalidPassword",
            "generic",
            "limitExceeded",
            null
        ])
    );
    assert_proofs(&out["requests"][TOKEN], 4);
    assert_eq!(out["requests"][URL], json!([]));
}

#[test]
fn an_expired_token_is_stored_but_not_reused() {
    let out = run(
        json!({
            (PASSWORD): [account_password()],
            (TOKEN): [temporary(&[5], 100)],
            (WITHDRAW): [words(&[0x997275b5])]
        }),
        json!([
            ["withdraw", "a", "secret"],
            ["cachedToken"],
            ["withdraw", "a", null]
        ]),
    );
    assert_eq!(
        out["results"],
        json!(["ok", [[5], 100, false], "requestPassword"])
    );
    assert_eq!(
        out["requests"][WITHDRAW],
        json!([call(0xec2030ae, &[words(&[0]), slug("a"), blob(&[5])])])
    );
}
