use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "account.getPassword";
const URL: &str = "payments.getStarsRevenueWithdrawalUrl";
const TMP: &str = "account.getTmpPassword";
const WALLET: &str = "payments.withdrawStarsRevenueToWallet";
const SESSION: i64 = 5150;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn hex(value: &str) -> Bytes {
    (0..value.len() / 2)
        .map(|index| u8::from_str_radix(&value[index * 2..index * 2 + 2], 16).unwrap())
        .collect()
}
fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let size = (value.len() as u32).to_le_bytes();
        vec![254, size[0], size[1], size[2]]
    };
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn password(current: Bytes) -> Bytes {
    [
        words(&[0x957b50fb, 4]),
        current,
        blob(&hex(SERVER)),
        long(SESSION),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[4; 16]),
    ]
    .concat()
}
fn known() -> Bytes {
    password(
        [
            words(&[0x3a912d4a]),
            blob(&[1; 8]),
            blob(&[2; 8]),
            words(&[3]),
            blob(&hex(PRIME)),
        ]
        .concat(),
    )
}
fn without_password() -> Bytes {
    [
        words(&[0x957b50fb, 0, 0xd45ab096, 0x004a8537]),
        blob(&[4; 16]),
    ]
    .concat()
}
fn url_reply() -> Bytes {
    [
        words(&[0x1dab80b7]),
        blob(b"https://fixture.invalid/withdraw"),
    ]
    .concat()
}
fn temporary() -> Bytes {
    [words(&[0xdb64fd34]), blob(b"tmp-token"), words(&[9000])].concat()
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-stars_withdraw",
        &[json!({"replies":replies,"actions":actions,"methods":[GET, URL, TMP, WALLET]})],
    )
    .remove(0)
}

fn payloads(out: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(out["rpc"][method].clone()).unwrap()
}

fn assert_proof(request: &[u8], prefix: Bytes, suffix: &[u8]) {
    assert_eq!(&request[..prefix.len()], prefix.as_slice());
    let proof = &request[prefix.len()..request.len() - suffix.len()];
    assert_eq!(proof.len(), 260 + 36);
    assert_eq!(&proof[..4], &[254, 0, 1, 0]);
    assert_eq!(proof[260], 32);
    assert_eq!(&request[request.len() - suffix.len()..], suffix);
}

#[test]
fn wallet_withdrawal_errors_map_server_descriptions_and_ambiguous_failures() {
    let rows = [
        (400, "API_WITHDRAWAL_FEATURE_DISABLED", false, "unavailable"),
        (400, "FEATURE_DISABLED", false, "unavailable"),
        (400, "PEER_ID_INVALID", true, "unavailable"),
        (500, "STARS_REVENUE_ONLY_TON", true, "unavailable"),
        (400, "WALLET_UNAVAILABLE", false, "walletUnavailable"),
        (400, "WALLET_CREATING", false, "walletCreating"),
        (400, "NO_PASSWORD", false, "twoStepAuthMissing"),
        (400, "PASSWORD_MISSING", false, "twoStepAuthMissing"),
        (400, "PASSWORD_HASH_INVALID", false, "invalidPassword"),
        (
            400,
            "TMP_PASSWORD_REQUIRED",
            true,
            "temporaryPasswordRejected",
        ),
        (
            400,
            "TMP_PASSWORD_INVALID",
            true,
            "temporaryPasswordRejected",
        ),
        (400, "SRP_ID_INVALID", false, "temporaryPasswordRejected"),
        (400, "AVAILABLE_BALANCE_TOO_SMALL", true, "amountTooSmall"),
        (400, "AMOUNT_TOO_SMALL", true, "amountTooSmall"),
        (400, "AMOUNT_TOO_LARGE", true, "amountTooLarge"),
        (420, "FLOOD_WAIT_5", true, "limitExceeded"),
        (
            400,
            "PASSWORD_TOO_FRESH_30",
            false,
            "twoStepAuthTooFresh(30)",
        ),
        (400, "PASSWORD_TOO_FRESH_0", false, "generic"),
        (400, "PASSWORD_TOO_FRESH_x", false, "generic"),
        (
            400,
            "SESSION_TOO_FRESH_31",
            false,
            "authSessionTooFresh(31)",
        ),
        (400, "SESSION_TOO_FRESH_-1", false, "generic"),
        (400, "SOMETHING_ELSE", true, "generic"),
        (499, "SOMETHING_ELSE", true, "generic"),
        (500, "SOMETHING_ELSE", true, "outcomeUnknown"),
        (303, "SOMETHING_ELSE", true, "outcomeUnknown"),
        (500, "SOMETHING_ELSE", false, "generic"),
    ];
    let cases: Vec<_> = rows
        .iter()
        .map(|(code, text, after, _)| json!([code, text, after]))
        .collect();
    let out = run(json!({}), vec![json!({"op":"mapping","cases":cases})]);
    let expected: Vec<_> = rows.iter().map(|row| row.3).collect();
    assert_eq!(out["trace"], json!([expected]));
}

#[test]
fn withdrawal_url_requires_a_usable_password_and_maps_request_errors() {
    let url = |ton: bool, amount: Option<i64>, peer: i64, secret: &str| json!({"op":"url","ton":ton,"amount":amount,"peer":peer,"password":secret});
    let errors = [
        ("406:SERVER_SAYS", "serverProvided(text: \"SERVER_SAYS\")"),
        ("400:FLOOD_WAIT_9", "limitExceeded"),
        ("400:PASSWORD_HASH_INVALID", "invalidPassword"),
        ("400:PASSWORD_MISSING", "twoStepAuthMissing"),
        ("400:PASSWORD_TOO_FRESH_5", "twoStepAuthTooFresh(5)"),
        ("400:PASSWORD_TOO_FRESH_x", "generic"),
        ("400:SESSION_TOO_FRESH_7", "authSessionTooFresh(7)"),
        ("400:SESSION_TOO_FRESH_y", "generic"),
        ("400:AMOUNT_TOO_SMALL", "amountTooSmall"),
        ("400:OTHER", "generic"),
    ];
    let mut replies = vec![json!(url_reply())];
    replies.extend(errors.iter().map(|(reply, _)| json!(reply)));
    let mut passwords = vec![password(words(&[0xd45ab096]))];
    passwords.extend(std::iter::repeat_with(known).take(errors.len() + 1));
    let mut actions = vec![
        json!({"op":"user","peer":70}),
        url(true, None, 70, ""),
        url(true, None, 71, "secret"),
        url(true, None, 70, "secret"),
        url(true, None, 70, "secret"),
    ];
    actions.extend(errors.iter().map(|_| url(false, Some(250), 70, "secret")));
    let out = run(json!({(GET):passwords,(URL):replies}), actions);
    let mut trace = vec![
        json!(["error", "invalidPassword"]),
        json!(["error", "generic"]),
        json!(["error", "generic"]),
        json!(["ok", "https://fixture.invalid/withdraw"]),
    ];
    trace.extend(errors.iter().map(|(_, error)| json!(["error", error])));
    assert_eq!(out["trace"], json!(trace));
    assert_eq!(
        payloads(&out, GET),
        vec![words(&[0x548a30f5]); errors.len() + 2]
    );
    let input_peer = [words(&[0xdde8a54c]), long(70), long(1070)].concat();
    let requests = payloads(&out, URL);
    assert_eq!(requests.len(), errors.len() + 1);
    assert_proof(
        &requests[0],
        [
            words(&[0x2433dc92, 1]),
            input_peer.clone(),
            words(&[0xd27ff082]),
            long(SESSION),
        ]
        .concat(),
        &[],
    );
    for request in &requests[1..] {
        assert_proof(
            request,
            [
                words(&[0x2433dc92, 2]),
                input_peer.clone(),
                long(250),
                words(&[0xd27ff082]),
                long(SESSION),
            ]
            .concat(),
            &[],
        );
    }
}

#[test]
fn ton_revenue_withdrawal_exchanges_the_password_for_a_temporary_token() {
    let wallet = |secret: &str, amount: Option<i64>| json!({"op":"wallet","password":secret,"amount":amount});
    let out = run(
        json!({
            (GET):[without_password(), known(), known(), known(), known()],
            (TMP):[temporary(), temporary(), "400:PASSWORD_HASH_INVALID", temporary()],
            (WALLET):[words(&[TRUE]), words(&[FALSE]), "500:INTERNAL"]
        }),
        vec![
            wallet("", None),
            wallet("secret", Some(0)),
            wallet("secret", Some(-1)),
            wallet("secret", None),
            wallet("secret", None),
            wallet("secret", Some(500)),
            wallet("secret", None),
            wallet("secret", Some(600)),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            ["error", "invalidPassword"],
            ["error", "amountTooSmall"],
            ["error", "amountTooSmall"],
            ["error", "twoStepAuthMissing"],
            ["ok"],
            ["error", "generic"],
            ["error", "invalidPassword"],
            ["error", "outcomeUnknown"]
        ])
    );
    assert_eq!(payloads(&out, GET), vec![words(&[0x548a30f5]); 5]);
    let tokens = payloads(&out, TMP);
    assert_eq!(tokens.len(), 4);
    for request in tokens {
        assert_proof(
            &request,
            [words(&[0x449e0b51, 0xd27ff082]), long(SESSION)].concat(),
            &words(&[600]),
        );
    }
    let withdraw = |amount: Option<i64>| {
        [
            words(&[0x5717e709, if amount.is_some() { 3 } else { 1 }, 0x7da07ec9]),
            amount.map(long).unwrap_or_default(),
            blob(b"tmp-token"),
        ]
        .concat()
    };
    assert_eq!(
        payloads(&out, WALLET),
        vec![withdraw(None), withdraw(Some(500)), withdraw(Some(600))]
    );
}

const PRIME: &str = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const SERVER: &str = "61ee2df340f38320cab1847bd9aa5090491438fda628ccc02e132dbfe3017672d507b6471190a3ac7117187ec62cc36138b60b37cc6ba5cd4485cd4926c97e8ba1f958c04a00343f0295075d2396fe18bbbec98e59b7e95c34aff2dc340a197752baf77a2ce0a61ecacae258ff58f9c4893d4e6dd1afbc49db1138781f20da0adabffee6f7ba86940de6d015a4d4c55ddbb1259408ab855ff36f19c1b92ca8a54a39cd9fef6d0c496ed0b04c9b013c9182393a65248365fc2d429445db45d2628fafeb572eb4f6724715296e3f84becb9c9f7cc9d95bdc4ed38abf96b91c41132a928f790ffa23cf994b02830c7437d30af9d428c5205db6ebf8a5bd206bb062";
