use serde_json::{json, Value};

type Bytes = Vec<u8>;
const OPTIONS: &str = "payments.getPremiumGiftCodeOptions";
const CHECK: &str = "payments.checkGiftCode";
const APPLY: &str = "payments.applyGiftCode";
const INFO: &str = "payments.getGiveawayInfo";
const LAUNCH: &str = "payments.launchPrepaidGiveaway";
const CARD: &str = "payments.getBankCardData";
const RATES: &str = "payments.getCurrencyRates";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut out = vec![s.len() as u8];
    out.extend_from_slice(s.as_bytes());
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(vec![]),
        vector(vec![]),
        vector(vec![]),
        int(0),
        int(0),
    ]
    .concat()
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_codes",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

fn option(users: i32, months: i32, product: Option<&str>, quantity: Option<i32>) -> Bytes {
    let flags = u32::from(product.is_some()) | u32::from(quantity.is_some()) << 1;
    let mut out = [words(&[0x257e962b, flags]), int(users), int(months)].concat();
    if let Some(product) = product {
        out.extend(text(product));
    }
    if let Some(quantity) = quantity {
        out.extend(int(quantity));
    }
    out.extend([text("USD"), long(i64::from(users * months * 100))].concat());
    out
}

#[test]
fn gift_code_options_are_cached_only_without_a_peer_and_errors_clear_the_cache() {
    let request = words(&[0x2757ba54, 0]);
    let out = run(
        json!({(OPTIONS): [
            vector(vec![option(1, 3, Some("store.a"), Some(2)), option(5, 6, None, None)]),
            "OPTIONS_FIXTURE",
            vector(vec![option(2, 3, None, None)]),
            vector(vec![option(3, 3, None, None)]),
            vector(vec![option(4, 3, None, None)]),
            "OPTIONS_FIXTURE"
        ]}),
        json!([
            ["seedSecret"],
            ["options", null, false],
            ["options", null, true],
            ["options", null, false],
            ["options", null, true],
            ["options", 55, false],
            ["options", "secret", false],
            ["freshOptions", null],
            ["freshOptions", 55],
            ["freshOptions", "secret"],
            ["options", null, true],
            [
                "decode",
                "{\"users\":1,\"months\":3,\"currency\":\"USD\",\"amount\":5}"
            ]
        ]),
    );
    let first = json!([
        [1, 3, "store.a", 2, "USD", 300],
        [5, 6, null, 1, "USD", 3000]
    ]);
    let plain = |users: i32| json!([[users, 3, null, 1, "USD", users * 300]]);
    assert_eq!(
        out["results"],
        json!([
            [[], first],
            [first],
            [first, []],
            [[], plain(2)],
            [plain(3)],
            [[]],
            [plain(4)],
            [[]],
            [[]],
            [plain(2)],
            [1, 3, null, 1, "USD", 5]
        ])
    );
    let boosted = [words(&[0x2757ba54, 1]), input_user(55)].concat();
    assert_eq!(
        out["requests"][OPTIONS],
        json!([request, request, request, boosted, request, boosted])
    );
}

#[test]
fn gift_codes_are_checked_and_applied() {
    let user = [words(&[0xb1b8cc83, 3, 0]), long(90), long(91), text("Code")].concat();
    let full = [
        words(&[0xeb983f8f, 31, 0xa2a5371e]),
        long(500),
        int(12),
        long(55),
        int(100),
        int(90),
        int(200),
        vector(vec![]),
        vector(vec![user]),
    ]
    .concat();
    let minimal = [
        words(&[0xeb983f8f, 0]),
        int(7),
        int(1),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat();
    let out = run(
        json!({
            (CHECK): [full, minimal, "CODE_FIXTURE"],
            (APPLY): [updates(), "PREMIUM_SUB_ACTIVE_UNTIL_1700000123", "PREMIUM_SUB_ACTIVE_UNTIL_soon", "GIFT_SLUG_INVALID"]
        }),
        json!([
            ["check", "a"],
            ["name", 90],
            ["check", "b"],
            ["check", "c"],
            ["apply", "a"],
            ["apply", "b"],
            ["apply", "c"],
            ["apply", "d"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            [[
                "a",
                [2, 500],
                [[2, 500], 0, 12],
                [0, 55],
                100,
                90,
                200,
                true,
                true
            ]],
            "Code",
            [["b", null, null, null, 7, 1, null, false, false]],
            [null],
            "ok",
            "wait 1700000123",
            "generic",
            "generic"
        ])
    );
    let slug = |method: u32, slug: &str| [words(&[method]), text(slug)].concat();
    assert_eq!(
        out["requests"],
        json!({
            (CHECK): [slug(0x8e51b4c1, "a"), slug(0x8e51b4c1, "b"), slug(0x8e51b4c1, "c")],
            (APPLY): [slug(0xf6e26854, "a"), slug(0xf6e26854, "b"), slug(0xf6e26854, "c"), slug(0xf6e26854, "d")]
        })
    );
}

fn ongoing(flags: u32) -> Bytes {
    let mut out = [words(&[0x4367daa0, flags]), int(40)].concat();
    if flags & 2 != 0 {
        out.extend(int(30));
    }
    if flags & 4 != 0 {
        out.extend(long(77));
    }
    if flags & 16 != 0 {
        out.extend(text("AE"));
    }
    out
}
fn finished(flags: u32) -> Bytes {
    let mut out = [words(&[0xe175e66f, flags]), int(40)].concat();
    if flags & 8 != 0 {
        out.extend(text("won"));
    }
    if flags & 16 != 0 {
        out.extend(long(250));
    }
    out.extend([int(50), int(3)].concat());
    if flags & 4 != 0 {
        out.extend(int(2));
    }
    out
}

#[test]
fn giveaway_status_follows_the_flag_priority() {
    let replies = [
        ongoing(9),
        ongoing(1 | 2 | 4 | 16),
        ongoing(2 | 4 | 16),
        ongoing(2 | 4),
        ongoing(4),
        ongoing(0),
        finished(2 | 8 | 16),
        finished(8 | 16),
        finished(8),
        finished(4),
    ];
    let mut scripted: Vec<Value> = replies.iter().map(|x| json!(x)).collect();
    scripted.push(json!("GIVEAWAY_FIXTURE"));
    let mut actions = vec![json!(["seedSecret"])];
    actions.extend((0..11).map(|x| json!(["info", 55, x])));
    actions.push(json!(["info", "secret", 1]));
    let out = run(json!({ (INFO): scripted }), Value::Array(actions));
    let status = |status: Value| json!([["ongoing", 40, status]]);
    let result =
        |status: Value, activated: Value| json!([["finished", status, 40, 50, 3, activated]]);
    assert_eq!(
        out["results"],
        json!([
            status(json!("almostOver")),
            status(json!("participating")),
            status(json!(["disallowedCountry", "AE"])),
            status(json!(["joinedTooEarly", 30])),
            status(json!(["channelAdmin", [2, 77]])),
            status(json!("notQualified")),
            result(json!("refunded"), json!(null)),
            result(json!(["wonStars", 250]), json!(null)),
            result(json!(["wonPremium", "won"]), json!(null)),
            result(json!("notWon"), json!(2)),
            [null],
            []
        ])
    );
    let request: Vec<Bytes> = (0..11)
        .map(|x| [words(&[0xf4239425]), input_user(55), int(x)].concat())
        .collect();
    assert_eq!(out["requests"][INFO], json!(request));
}

#[test]
fn prepaid_giveaways_encode_their_purpose_and_skip_unknown_peers() {
    let out = run(
        json!({ (LAUNCH): [updates(), "LAUNCH_FIXTURE"] }),
        json!([
            [
                "launch",
                55,
                null,
                0,
                900,
                [55, 777],
                ["US", "AE"],
                true,
                true,
                "prize",
                4242,
                1000
            ],
            [
                "launch",
                55,
                2500,
                5,
                901,
                [],
                [],
                false,
                false,
                null,
                4243,
                1001
            ],
            [
                "launch",
                999,
                null,
                0,
                902,
                [],
                [],
                false,
                false,
                null,
                4244,
                1002
            ]
        ]),
    );
    assert_eq!(out["results"], json!(["ok", "generic", "ok"]));
    let premium = [
        words(&[0x5ff58f20]),
        input_user(55),
        long(900),
        words(&[0x160544ca, 31]),
        input_user(55),
        vector(vec![input_user(55)]),
        vector(vec![text("US"), text("AE")]),
        text("prize"),
        long(4242),
        int(1000),
        text(""),
        long(0),
    ]
    .concat();
    let stars = [
        words(&[0x5ff58f20]),
        input_user(55),
        long(901),
        words(&[0x751f08fa, 0]),
        long(2500),
        input_user(55),
        long(4243),
        int(1001),
        text(""),
        long(0),
        int(5),
    ]
    .concat();
    assert_eq!(out["requests"][LAUNCH], json!([premium, stars]));
}

#[test]
fn bank_cards_use_the_web_documents_datacenter_and_rates_are_cached() {
    let card =
        |title: &str, urls: Vec<Bytes>| [words(&[0x3e24e573]), text(title), vector(urls)].concat();
    let url = [
        words(&[0xf568028a]),
        text("https://bank.test"),
        text("Open"),
    ]
    .concat();
    let rate = |currency: &str, rate: f64| {
        [
            words(&[0x30d9743c]),
            text(currency),
            rate.to_le_bytes().to_vec(),
        ]
        .concat()
    };
    let rates = [
        words(&[0xbbcce4c2]),
        vector(vec![rate("USD", 1.5), rate("TON", 0.25)]),
    ]
    .concat();
    let out = run(
        json!({
            (CARD): [card("Far", vec![url]), card("Near", vec![]), "BANK_FIXTURE"],
            (RATES): ["RATES_FIXTURE", rates]
        }),
        json!([
            ["bankCard", "4242"],
            ["webDocumentsHost", 2],
            ["bankCard", "4343"],
            ["bankCard", "4444"],
            ["rates"],
            ["rates"],
            ["rates"]
        ]),
    );
    let listed = json!([["USD", 1.5], ["TON", 0.25]]);
    assert_eq!(
        out["results"],
        json!([
            [["Far", [["Open", "https://bank.test"]]]],
            [["Near", []]],
            [null],
            [null],
            [listed],
            [listed]
        ])
    );
    let number = |number: &str| [words(&[0x2e79d779]), text(number)].concat();
    assert_eq!(
        out["requests"],
        json!({
            (CARD): [number("4242"), number("4343"), number("4444")],
            (RATES): [words(&[0xd35983e8]), words(&[0xd35983e8])]
        })
    );
}
