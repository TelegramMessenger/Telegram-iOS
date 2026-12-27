use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PROVIDERS: &str = "payments.getOnrampProviders";
const CURRENCIES: &str = "payments.getOnrampBaseCurrencies";
const AVAILABILITY: &str = "payments.getOnrampAvailability";
const LIMITS: &str = "payments.getOnrampLimits";
const QUOTE: &str = "payments.getOnrampQuote";
const SESSION: &str = "payments.createOnrampSession";
const PURCHASE: &str = "payments.canPurchaseStore";
const ASSIGN: &str = "payments.assignAppStoreTransaction";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;
const BIG: i64 = 9_007_199_254_740_993;

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-store_payments", &inputs),
        expected
    );
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        words(&[254 | ((data.len() as u32) << 8)])
    };
    out.extend_from_slice(data);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}
fn text(s: &str) -> Bytes {
    bytes(s.as_bytes())
}
fn strings(values: &[&str]) -> Bytes {
    values.iter().flat_map(|v| text(v)).collect()
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn string_vector(values: &[&str]) -> Bytes {
    [words(&[VECTOR, values.len() as u32]), strings(values)].concat()
}
fn fields(header: &[u32], values: &[&str]) -> Bytes {
    [words(header), strings(values)].concat()
}

#[test]
fn providers_availability_and_currencies_preserve_duplicates_order_and_empty_options() {
    let provider = |flags, id, name, currencies: &[&str]| {
        [
            fields(&[0x0dc27582, flags], &[id, name]),
            string_vector(currencies),
        ]
        .concat()
    };
    let providers = vector(&[
        provider(1, "base", "Base", &["TON", "USDT"]),
        provider(2, "limits", "Limits", &["USDT"]),
        provider(4, "quote", "Quote", &["TON", "TON"]),
        provider(0, "basic", "Basic", &[]),
    ]);
    let methods = vector(&[
        fields(&[0x9ec8c6a8, 1], &["card"]),
        fields(&[0x9ec8c6a8, 0], &["bank"]),
    ]);
    let regional = [fields(&[0xf9c84973, 5], &["US", "CA"]), methods].concat();
    let supported = [fields(&[0xf9c84973, 2], &["CH"]), vector(&[])].concat();
    let input = json!({"peers":[],"replies":{
        (PROVIDERS):[providers,vector(&[]),"PROVIDERS_UNAVAILABLE"],
        (CURRENCIES):[string_vector(&["CHF","USD","CHF"]),"CURRENCY_UNAVAILABLE"],
        (AVAILABILITY):[regional,supported,"AVAILABILITY_UNAVAILABLE"]
    },"actions":[{"op":"providers"},{"op":"providers","crypto":"TON"},{"op":"providers","crypto":""},
        {"op":"currencies","provider":"base","crypto":"TON"},{"op":"currencies","provider":"base","crypto":"USDT"},
        {"op":"availability","provider":"base","crypto":"TON"},{"op":"availability","provider":"base","crypto":"TON","base":"CHF"},
        {"op":"availability","provider":"base","crypto":"TON","base":""}]});
    let mapped = json!([
        ["base", "Base", ["TON", "USDT"], true, false, false],
        ["limits", "Limits", ["USDT"], false, true, false],
        ["quote", "Quote", ["TON", "TON"], false, false, true],
        ["basic", "Basic", [], false, false, false]
    ]);
    let requests = json!({(PROVIDERS):[words(&[0x3f3e00dc,0]),fields(&[0x3f3e00dc,1],&["TON"]),fields(&[0x3f3e00dc,1],&[""])],
        (CURRENCIES):[fields(&[0x1c8bedf3],&["base","TON"]),fields(&[0x1c8bedf3],&["base","USDT"])],
        (AVAILABILITY):[fields(&[0x2ec29951,0],&["base","TON"]),fields(&[0x2ec29951,1],&["base","TON","CHF"]),fields(&[0x2ec29951,1],&["base","TON",""])]});
    check(vec![(
        input,
        json!({"trace":[[mapped],[[]],"generic",[["CHF","USD","CHF"]],"generic",
        [[true,false,"US","CA",[["card",true],["bank",false]]]],[[false,true,"CH",null,[]]],"generic"],"requests":requests}),
    )]);
}

#[test]
fn decimal_strings_retain_precision_and_quotes_choose_one_amount_field() {
    let limits = [
        "CHF",
        "0001.20",
        "9007199254740993",
        "0.000000001",
        "10000000000000000.00",
        "bank",
    ];
    let quote = [
        "CHF",
        "9007199254740993.000",
        "TON",
        "0.012340000",
        "1.00004",
        "0.01",
        "0.002",
        "0.000000005",
        "9007199254740993.012",
        "card",
    ];
    let l = fields(&[0x7be2677e], &limits);
    let q = [fields(&[0x7a8011e9], &quote), words(&[9220])].concat();
    let mut actions = json!([{"op":"limits"},{"op":"limits","method":"bank"},{"op":"limits","method":""},
        {"op":"quote","baseAmount":"0003.400"},{"op":"quote","cryptoAmount":"0.000000009","method":"card"},
        {"op":"quote","baseAmount":"2.00","method":"bank"},{"op":"quote","cryptoAmount":"1.00"}]);
    for action in actions.as_array_mut().unwrap() {
        action["provider"] = json!("fixture");
        action["crypto"] = json!("TON");
        action["base"] = json!("CHF");
    }
    let input = json!({"peers":[],"actions":actions,"replies":{(LIMITS):[l,l,"LIMITS_UNAVAILABLE"],(QUOTE):[q,q,q,"QUOTE_UNAVAILABLE"]}});
    let request = |id, flags, tail: &[&str]| {
        [
            fields(&[id, flags], &["fixture", "TON", "CHF"]),
            strings(tail),
        ]
        .concat()
    };
    let requests = json!({(LIMITS):[request(0x80e851fd,0,&[]),request(0x80e851fd,1,&["bank"]),request(0x80e851fd,1,&[""])],
        (QUOTE):[request(0xe06645fa,1,&["0003.400"]),request(0xe06645fa,6,&["0.000000009","card"]),request(0xe06645fa,5,&["2.00","bank"]),request(0xe06645fa,2,&["1.00"])]});
    let mut result = json!(quote);
    result.as_array_mut().unwrap().push(json!(9220));
    check(vec![(
        input,
        json!({"trace":[[limits],[limits],"generic",[result],[result],[result],"generic"],"requests":requests}),
    )]);
}

#[test]
fn session_optional_fields_encode_independent_bits_and_keep_wire_order() {
    let options = [
        ("method", "card"),
        ("base", "USD"),
        ("baseAmount", "0100.00"),
        ("memo", "gift 🚀"),
        ("theme", "dark"),
        ("success", "https://fixture.invalid/success"),
        ("failure", "https://fixture.invalid/failure"),
    ];
    let response = [
        fields(
            &[0xd1e42e24],
            &[
                "provider-returned",
                "session-1",
                "https://fixture.invalid/session",
            ],
        ),
        words(&[9500]),
    ]
    .concat();
    let mut actions = vec![];
    let mut requests = vec![];
    let mut replies = vec![];
    let mut trace = vec![];
    for mask in [0, 1, 2, 4, 8, 16, 32, 64, 127, 85, 42] {
        let mut action = json!({"op":"session","provider":"fixture","crypto":"TON","address":"fixture-destination"});
        let mut payload = fields(
            &[0xa2197cf6, mask],
            &["fixture", "TON", "fixture-destination"],
        );
        for (index, (key, value)) in options.iter().copied().enumerate() {
            if mask & (1 << index) != 0 {
                action[key] = json!(value);
                payload.extend(text(value));
            }
        }
        actions.push(action);
        requests.push(payload);
        replies.push(json!(response));
        trace.push(json!([[
            "provider-returned",
            "session-1",
            "https://fixture.invalid/session",
            9500
        ]]));
    }
    actions.push(actions[0].clone());
    requests.push(requests[0].clone());
    replies.push(json!("SESSION_REJECTED"));
    trace.push(json!("generic"));
    check(vec![(
        json!({"peers":[],"replies":{(SESSION):replies},"actions":actions}),
        json!({"trace":trace,"requests":{(SESSION):requests}}),
    )]);
}

fn peers() -> Value {
    json!([{"type":"user","id":41},{"type":"user","id":42},{"type":"noHash","id":43,"name":"No Hash"},
        {"type":"group","id":530,"name":"Fixture Group","members":6,"date":0,"version":0}])
}
fn user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn group() -> Bytes {
    [words(&[0x35a95cb9]), long(530)].concat()
}
fn price(currency: &str, amount: i64) -> Bytes {
    [text(currency), long(amount)].concat()
}
fn subscription(flags: u32) -> Bytes {
    words(&[0xa6751e66, flags])
}
fn auth(flags: u32, phone: &str, hash: &str, days: u32, currency: &str, amount: i64) -> Bytes {
    [
        fields(&[0x3fc18057, flags], &[phone, hash]),
        words(&[days]),
        price(currency, amount),
    ]
    .concat()
}
fn eligible(mut actions: Value, replies: Value, purposes: Vec<Bytes>, trace: Value) {
    for action in actions.as_array_mut().unwrap() {
        action["op"] = json!("eligible");
    }
    let requests: Vec<_> = purposes
        .into_iter()
        .map(|p| [words(&[0x4fdc5ea7]), p].concat())
        .collect();
    check(vec![(
        json!({"peers":peers(),"actions":actions,"replies":{(PURCHASE):replies}}),
        json!({"trace":trace,"requests":{(PURCHASE):requests}}),
    )]);
}

#[test]
fn subscriptions_stars_and_auth_codes_preserve_flags_and_distinguish_unresolved_recipients() {
    let phone = "+15550109999";
    let actions = json!([{"kind":"subscription"},{"kind":"upgrade"},{"kind":"restore"},
        {"kind":"gift","peer":41,"currency":"USD","amount":BIG},
        {"kind":"stars","count":BIG,"currency":"JPY","amount":17},
        {"kind":"stars","count":BIG,"currency":"JPY","amount":17,"peer":41},
        {"kind":"stars","count":BIG,"currency":"JPY","amount":17,"peer":43},
        {"kind":"starsGift","peer":42,"count":BIG,"currency":"JPY","amount":37},
        {"kind":"authCode","restore":false,"phone":phone,"hash":"fixture-hash","days":180,"currency":"USD","amount":BIG},
        {"kind":"authCode","restore":true,"phone":phone,"hash":"fixture-hash","days":180,"currency":"USD","amount":BIG},
        {"kind":"gift","peer":530,"currency":"USD","amount":20},{"kind":"starsGift","peer":43,"count":30,"currency":"USD","amount":20}]);
    let yes = words(&[YES]);
    let no = words(&[NO]);
    let replies =
        json!([yes,no,{"code":406,"error":"STORE_NOT_AVAILABLE"},yes,yes,yes,no,yes,yes,no]);
    let stars = [words(&[0xf9a2a6cb, 0]), long(BIG), price("JPY", 17)].concat();
    let purposes = vec![
        subscription(0),
        subscription(2),
        subscription(1),
        [words(&[0x616f7fe8]), user(41), price("USD", BIG)].concat(),
        stars.clone(),
        [
            words(&[0xf9a2a6cb, 1]),
            long(BIG),
            price("JPY", 17),
            peer(41),
        ]
        .concat(),
        stars,
        [words(&[0x1d741ef7]), user(42), long(BIG), price("JPY", 37)].concat(),
        auth(0, phone, "fixture-hash", 180, "USD", BIG),
        auth(1, phone, "fixture-hash", 180, "USD", BIG),
    ];
    eligible(
        actions,
        replies,
        purposes,
        json!([
            [true],
            [false],
            [false],
            [true],
            [true],
            [true],
            [false],
            [true],
            [true],
            [false],
            [],
            []
        ]),
    );
}

#[test]
fn gift_code_compacts_invalid_recipients_keeps_duplicates_and_separates_message_from_boost() {
    let actions = json!([
        {"kind":"giftCode","users":[42,99,530,41,42,43],"boost":530,"currency":"CHF","amount":BIG+2,"text":"Gift 🚀","bold":[[0,4]]},
        {"kind":"giftCode","users":[99],"boost":99,"currency":"CHF","amount":17,"text":"","bold":[[0,4]]},
        {"kind":"giftCode","users":[41],"currency":"JPY","amount":24,"text":"Plain"},
        {"kind":"giftCode","users":[41],"boost":42,"currency":"USD","amount":99}]);
    let purposes = vec![
        [
            words(&[0xfb790393, 3]),
            vector(&[user(42), user(41), user(42)]),
            group(),
            price("CHF", BIG + 2),
            fields(&[0x751f3146], &["Gift 🚀"]),
            words(&[VECTOR, 1, 0xbd610bc9, 0, 4]),
        ]
        .concat(),
        [words(&[0xfb790393, 0]), vector(&[]), price("CHF", 17)].concat(),
        [
            words(&[0xfb790393, 2]),
            vector(&[user(41)]),
            price("JPY", 24),
            fields(&[0x751f3146], &["Plain"]),
            vector(&[]),
        ]
        .concat(),
        [
            words(&[0xfb790393, 1]),
            vector(&[user(41)]),
            peer(42),
            price("USD", 99),
        ]
        .concat(),
    ];
    eligible(
        actions,
        json!(vec![words(&[YES]); 4]),
        purposes,
        json!([[true], [true], [true], [true]]),
    );
}

#[test]
fn giveaway_flags_distinguish_missing_peers_from_empty_lists_and_require_a_boost_peer() {
    let random = -BIG - 2;
    let stars = BIG + 4;
    let rich = json!({"boost":530,"additional":[42,99,41,42,43],"countries":["CH","US"],"new":true,"winners":true,"prize":"Extra prizes"});
    let minimal = json!({"boost":530,"additional":[],"countries":[],"new":false,"winners":false});
    let mut actions = vec![
        rich.clone(),
        minimal.clone(),
        rich,
        minimal.clone(),
        minimal.clone(),
        minimal,
    ];
    actions[1]["additional"] = json!([99]);
    actions[4]["boost"] = json!(99);
    actions[5]["boost"] = json!(43);
    for (index, a) in actions.iter_mut().enumerate() {
        a["kind"] = json!("giveaway");
        if matches!(index, 2 | 3 | 5) {
            a["kind"] = json!("starsGiveaway");
            a["stars"] = json!(stars);
            a["users"] = json!(if index == 2 { 11 } else { 3 });
        }
        a["random"] = json!(random);
        a["until"] = json!(9180);
        a["currency"] = json!("CHF");
        a["amount"] = json!(BIG);
    }
    let extra = [
        vector(&[peer(42), peer(41), peer(42)]),
        string_vector(&["CH", "US"]),
        text("Extra prizes"),
    ]
    .concat();
    let tail = [long(random), words(&[9180]), price("CHF", BIG)].concat();
    let purposes = vec![
        [
            words(&[0x160544ca, 31]),
            group(),
            extra.clone(),
            tail.clone(),
        ]
        .concat(),
        [words(&[0x160544ca, 2]), group(), vector(&[]), tail.clone()].concat(),
        [
            words(&[0x751f08fa, 31]),
            long(stars),
            group(),
            extra,
            tail.clone(),
            words(&[11]),
        ]
        .concat(),
        [
            words(&[0x751f08fa, 0]),
            long(stars),
            group(),
            tail,
            words(&[3]),
        ]
        .concat(),
    ];
    eligible(
        json!(actions),
        json!(vec![words(&[YES]); 4]),
        purposes,
        json!([[true], [true], [true], [true], [], []]),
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

fn assign(receipt: &[u8], purpose: Bytes) -> Bytes {
    [words(&[0x80ed747d]), bytes(receipt), purpose].concat()
}

#[test]
fn binary_receipt_distinguishes_policy_errors_by_code() {
    let receipt: Bytes = (0..=255).collect();
    let short = [0u8, 255, 128];
    let input = json!({"peers":[],"replies":{(ASSIGN):[updates(&[]),{"code":406,"error":"FIXTURE_POLICY"},{"code":400,"error":"FIXTURE_POLICY"}]},
        "actions":[{"op":"receipt","kind":"subscription","bytes":receipt},{"op":"receipt","kind":"restore","bytes":short},{"op":"receipt","kind":"upgrade","bytes":short}]});
    let long_payload = [words(&[0x80ed747d, 0x000100fe]), receipt, subscription(0)].concat();
    let requests = vec![
        long_payload,
        assign(&short, subscription(1)),
        assign(&short, subscription(2)),
    ];
    check(vec![(
        input,
        json!({"trace":[[true,null],[false,"serverProvided"],[false,"generic"]],"requests":{(ASSIGN):requests}}),
    )]);
}

#[test]
fn receipt_length_switches_to_three_bytes_at_254_and_pads_before_purpose() {
    let cases=[0,1,2,3,4,252,253,254,255,257].into_iter().map(|length|{
        let receipt:Bytes=(0..length).map(|n|n as u8).collect();
        let input=json!({"peers":[],"actions":[{"op":"receipt","kind":"subscription","bytes":receipt}],
            "replies":{(ASSIGN):[updates(&[])]}});
        let request=assign(&receipt,subscription(0));
        (input,json!({"trace":[[true,null]],"requests":{(ASSIGN):[request]}}))
    }).collect();
    check(cases);
}

#[test]
fn unauthorized_receipt_delivers_login_and_popup_in_server_order_and_skips_hidden_notice() {
    let notification = |flags, body| {
        [
            fields(&[0xebe46819, flags], &["receipt", body]),
            words(&[0x3ded6320, VECTOR, 0]),
        ]
        .concat()
    };
    let note = "Fixture receipt confirmation";
    let reply = updates(&[
        notification(0, "Hidden"),
        words(&[0x564fe691]),
        notification(1, note),
    ]);
    let receipt = [0xa5u8, 0];
    let input = json!({"peers":[],"actions":[{"op":"unauthorized"},
        {"op":"receipt","kind":"authCode","restore":true,"phone":"+15550101123","hash":"receipt-fixture","days":14,"currency":"JPY","amount":177,"bytes":receipt},
        {"op":"notifications","count":2},{"op":"receipt","kind":"restore","bytes":receipt},{"op":"receipt","kind":"subscription","bytes":receipt}],
        "replies":{(ASSIGN):[reply,{"code":406,"error":"FIXTURE_POLICY"},"BAD_RECEIPT"]}});
    let requests = vec![
        assign(
            &receipt,
            auth(1, "+15550101123", "receipt-fixture", 14, "JPY", 177),
        ),
        assign(&receipt, subscription(1)),
        assign(&receipt, subscription(0)),
    ];
    check(vec![(
        input,
        json!({"trace":[[true,null],["login-token",note],[false,"serverProvided"],[false,"generic"]],"requests":{(ASSIGN):requests}}),
    )]);
}
