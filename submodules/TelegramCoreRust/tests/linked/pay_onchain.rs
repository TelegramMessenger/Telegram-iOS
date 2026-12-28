use serde_json::{json, Value};

type Bytes = Vec<u8>;
const BUY: &str = "payments.buyStarGiftOnchain";
const PRICE: &str = "payments.updateStarGiftOnchainPrice";
const CANCEL_SALE: &str = "payments.cancelStarGiftOnchainSale";
const SEND_OFFER: &str = "payments.sendStarGiftOnchainOffer";
const ACCEPT_OFFER: &str = "payments.acceptStarGiftOnchainOffer";
const DECLINE_OFFER: &str = "payments.declineStarGiftOnchainOffer";
const CANCEL_OFFER: &str = "payments.cancelStarGiftOnchainOffer";
const RESOLVE: &str = "payments.resolveStarGiftOffer";
const OFFER: &str = "payments.sendStarGiftOffer";
const SAVE: &str = "payments.saveStarGift";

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
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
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

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_onchain",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

fn telemint(flags: u32, address: &str, amount: i64, payload: &[u8]) -> Bytes {
    call(
        0x3d1356f0,
        &[words(&[flags]), text(address), long(amount), raw(payload)],
    )
}
fn transfer(destination: &str, state: bool) -> Bytes {
    let mut out = call(
        0x889c8615,
        &[
            words(&[u32::from(state)]),
            text(destination),
            long(5),
            int(3),
            raw(&[9]),
        ],
    );
    if state {
        out.extend(call(0x08d6e475, &[raw(&[1]), raw(&[2])]));
    }
    out
}
fn fixed(address: &str, messages: Vec<Bytes>, gasless: Option<Vec<Bytes>>) -> Bytes {
    let mut out = call(
        0x82f9c2b7,
        &[
            words(&[u32::from(gasless.is_some())]),
            text(address),
            vector(messages),
        ],
    );
    if let Some(gasless) = gasless {
        out.extend(vector(gasless));
    }
    out
}

#[test]
fn sale_steps_validate_the_request_and_the_returned_transaction() {
    let buys = [
        telemint(1, "nft", 100, &[1, 2]),
        telemint(0, "nft", 101, &[1]),
        telemint(0, "nft", 100, &[]),
        telemint(0, "nft", 77, &[3]),
        telemint(0, "nft", 60, &[3]),
        telemint(0, "nft", 50, &[3]),
        telemint(0, "nft", 0, &[3]),
        telemint(0, "", 5, &[3]),
        fixed(
            "sale",
            vec![transfer("a", true), transfer("b", false)],
            Some(vec![]),
        ),
        fixed("sale", vec![], None),
        fixed("", vec![transfer("a", false)], None),
        fixed("sale", vec![transfer("a", false)], None),
    ];
    let prices = [
        json!(telemint(0, "nft", 70, &[])),
        json!(telemint(0, "nft", 70, &[4])),
        json!(telemint(0, "nft", 80, &[4])),
        json!(fixed(
            "sale",
            vec![transfer("a", false)],
            Some(vec![transfer("g", false)])
        )),
    ];
    let out = run(
        json!({
            (BUY): buys,
            (PRICE): prices,
            (CANCEL_SALE): [telemint(0, "nft", 1, &[5])]
        }),
        json!([
            ["sale", "", ["cancel"]],
            ["sale", "s", ["buy", 0, null, true, null]],
            ["sale", "s", ["buyStars", -1, null, true, null]],
            ["sale", "s", ["list", 0]],
            ["sale", "s", ["change", -1]],
            ["sale", "s", ["buy", 100, 999, true, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buy", 100, 55, false, "Hi"]],
            ["sale", "s", ["buyStars", 0, null, true, ""]],
            ["sale", "s", ["buyStars", 0, 55, true, "Yo"]],
            ["sale", "s", ["buyStars", 50, null, true, null]],
            ["sale", "s", ["buyStars", 50, null, false, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buy", 100, null, true, null]],
            ["sale", "s", ["buyStars", 0, null, true, null]],
            ["sale", "s", ["list", 70]],
            ["sale", "s", ["list", 70]],
            ["sale", "s", ["change", 80]],
            ["sale", "s", ["list", 90]],
            ["sale", "s", ["cancel"]]
        ]),
    );
    let message = |destination: &str, state: Value| json!([destination, 5, 3, [9], state]);
    assert_eq!(
        out["results"],
        json!([
            ["itemNotFound"],
            ["priceInvalid"],
            ["priceInvalid"],
            ["priceInvalid"],
            ["priceInvalid"],
            ["generic"],
            [["telemint", "nft", 100, [1, 2], true], "ok"],
            ["priceChanged"],
            ["generic"],
            [["telemint", "nft", 77, [3], false], "ok"],
            ["priceChanged"],
            [["telemint", "nft", 50, [3], false], "ok"],
            ["generic"],
            ["generic"],
            [
                [
                    "fixed",
                    "sale",
                    [message("a", json!([[1], [2]])), message("b", json!(null))],
                    null
                ],
                "ok"
            ],
            ["generic"],
            ["generic"],
            ["generic"],
            ["generic"],
            [["telemint", "nft", 70, [4], false], "ok"],
            ["saleInactive"],
            [
                [
                    "fixed",
                    "sale",
                    [message("a", json!(null))],
                    [message("g", json!(null))]
                ],
                "ok"
            ],
            [["telemint", "nft", 1, [5], false], "ok"]
        ])
    );
    let buy = |flags: u32, amount: i64, rest: &[Bytes]| {
        call(
            0x5c76a369,
            &[words(&[flags]), text("s"), long(amount), rest.concat()],
        )
    };
    let note =
        |value: &str, entities: Vec<Bytes>| call(0x751f3146, &[text(value), vector(entities)]);
    let bold = call(0xbd610bc9, &[int(0), int(2)]);
    let plain = buy(0, 100, &[]);
    assert_eq!(
        out["requests"],
        json!({
            (BUY): [
                plain,
                buy(7, 100, &[input_user(55), note("Hi", vec![bold])]),
                buy(0, 0, &[]),
                buy(3, 0, &[input_user(55), note("Yo", vec![])]),
                buy(0, 50, &[]),
                buy(4, 50, &[]),
                plain,
                plain,
                plain,
                plain,
                plain,
                buy(0, 0, &[])
            ],
            (PRICE): [
                call(0xc240e3cf, &[text("s"), long(70)]),
                call(0xc240e3cf, &[text("s"), long(70)]),
                call(0xc240e3cf, &[text("s"), long(80)]),
                call(0xc240e3cf, &[text("s"), long(90)])
            ],
            (CANCEL_SALE): [call(0xa24f493a, &[text("s")])]
        })
    );
}

#[test]
fn sale_server_errors_map_to_their_cases() {
    let cases = [
        ("STARGIFT_ONCHAIN_SALE_DISABLED", "saleDisabled"),
        ("STARGIFT_ONCHAIN_NOT_FOR_SALE", "notForSale"),
        ("STARGIFT_ONCHAIN_PRICE_CHANGED", "priceChanged"),
        ("STARGIFT_ONCHAIN_PRICE_INVALID", "priceInvalid"),
        ("STARGIFT_ONCHAIN_NOT_MINTED", "notMinted"),
        ("STARGIFT_ONCHAIN_SALE_ACTIVE", "saleActive"),
        ("STARGIFT_ONCHAIN_SALE_INACTIVE", "saleInactive"),
        ("STARGIFT_ONCHAIN_NOT_OWNER", "notOwner"),
        ("STARGIFT_ONCHAIN_ITEM_NOT_FOUND", "itemNotFound"),
        ("STARGIFT_ONCHAIN_SELF_PURCHASE", "selfPurchase"),
        ("WALLET_UNAVAILABLE", "walletUnavailable"),
        ("WALLET_CREATING", "walletCreating"),
        ("TRANSACTION_CREATION_FAILED", "transactionCreationFailed"),
        ("USER_DISALLOWED_STARGIFTS", "disallowedStarGift"),
        ("STARGIFT_NOT_FOUND", "notForSale"),
        ("STARGIFT_RESELL_NOT_ALLOWED", "notForSale"),
        ("ALLOW_PAYMENT_REQUIRED", "paidMessageRequired"),
        ("ALLOW_PAYMENT_REQUIRED_25", "paidMessageRequired"),
        ("SOMETHING_ELSE", "generic"),
    ];
    let mut replies: Vec<Value> = cases.iter().map(|case| json!(case.0)).collect();
    replies.push(json!({"code":406,"error":"SOMETHING_ELSE"}));
    let actions: Vec<Value> = (0..replies.len())
        .map(|_| json!(["sale", "s", ["cancel"]]))
        .collect();
    let out = run(json!({ (CANCEL_SALE): replies }), Value::Array(actions));
    let mut expected: Vec<Value> = cases.iter().map(|case| json!([case.1])).collect();
    expected.push(json!(["serverProvided SOMETHING_ELSE"]));
    assert_eq!(out["results"], Value::Array(expected));
}

fn offer(flags: u32) -> Bytes {
    let mut out = call(
        0xfe5681cf,
        &[
            words(&[flags]),
            long(31),
            text("offer"),
            int(500),
            transfer("m", false),
        ],
    );
    if flags & 8 != 0 {
        out.extend(transfer("g", false));
    }
    if flags & 1 != 0 {
        out.extend([long(1), long(2)].concat());
    }
    if flags & 2 != 0 {
        out.extend(long(3));
    }
    if flags & 4 != 0 {
        out.extend(long(4));
    }
    out
}

#[test]
fn onchain_offers_keep_the_gasless_message_only_when_accepting() {
    let out = run(
        json!({
            (SEND_OFFER): [offer(15), "OFFER_FIXTURE", {"code":420,"error":"FLOOD_WAIT_3"}],
            (ACCEPT_OFFER): [offer(15)],
            (CANCEL_OFFER): [offer(0)],
            (DECLINE_OFFER): [updates(), "DECLINE_FIXTURE"]
        }),
        json!([
            ["offer", "s", 900, 3600, 7],
            ["offer", "s", 900, 3600, 8],
            ["offer", "s", 900, 3600, 9],
            ["acceptOffer", 12],
            ["cancelOffer", 13],
            ["declineOffer", 14],
            ["declineOffer", 15]
        ]),
    );
    let message = |destination: &str| json!([destination, 5, 3, [9], null]);
    let parsed = |gasless: Value, amounts: [Value; 4]| {
        let [rent, execution, forward, fine] = amounts;
        json!([
            [
                31,
                "offer",
                500,
                message("m"),
                gasless,
                rent,
                execution,
                forward,
                fine
            ],
            "ok"
        ])
    };
    let all = [json!(1), json!(2), json!(3), json!(4)];
    let none = [json!(null), json!(null), json!(null), json!(null)];
    assert_eq!(
        out["results"],
        json!([
            parsed(json!(null), all.clone()),
            ["400 OFFER_FIXTURE"],
            ["420 FLOOD_WAIT_3"],
            parsed(message("g"), all),
            parsed(json!(null), none),
            ["ok"],
            ["400 DECLINE_FIXTURE"]
        ])
    );
    let send = |id: i64| call(0xb57d903e, &[text("s"), long(900), int(3600), long(id)]);
    assert_eq!(
        out["requests"],
        json!({
            (SEND_OFFER): [send(7), send(8), send(9)],
            (ACCEPT_OFFER): [call(0xfbba9ede, &[int(12)])],
            (CANCEL_OFFER): [call(0x1c12babc, &[int(13)])],
            (DECLINE_OFFER): [call(0x5a1186a6, &[int(14)]), call(0x5a1186a6, &[int(15)])]
        })
    );
}

#[test]
fn star_offers_are_resolved_and_sent() {
    let out = run(
        json!({
            (RESOLVE): [updates(), updates(), "RESOLVE_FIXTURE"],
            (OFFER): [updates(), updates(), "OFFER_FIXTURE"]
        }),
        json!([
            ["resolve", 21, true],
            ["resolve", 22, false],
            ["resolve", 23, true],
            ["sendOffer", 55, "s", 40, "stars", 100, null],
            ["sendOffer", 55, "s", 41, "ton", 200, 9],
            ["sendOffer", 55, "s", 42, "stars", 300, null],
            ["sendOffer", 999, "s", 43, "stars", 400, null]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            ["ok"],
            ["ok"],
            ["generic"],
            ["ok"],
            ["ok"],
            ["generic"],
            ["generic"]
        ])
    );
    let resolve = |flags: u32, id: i32| call(0xe9ce781c, &[words(&[flags]), int(id)]);
    assert_eq!(
        out["requests"][RESOLVE],
        json!([resolve(0, 21), resolve(1, 22), resolve(0, 23)])
    );
    let sent: Vec<Bytes> = out["requests"][OFFER]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| serde_json::from_value(x.clone()).unwrap())
        .collect();
    let stars = |amount: i64| call(0xbbb6b4a3, &[long(amount), int(0)]);
    let parts = [
        (0u32, stars(40), 100, vec![]),
        (1, call(0x74aee3e0, &[long(41)]), 200, long(9)),
        (0, stars(42), 300, vec![]),
    ];
    assert_eq!(sent.len(), parts.len());
    for (request, (flags, price, duration, tail)) in sent.iter().zip(parts) {
        let head = call(
            0x8fb86b41,
            &[
                words(&[flags]),
                input_user(55),
                text("s"),
                price,
                int(duration),
            ],
        );
        let random = head.len()..head.len() + 8;
        assert_eq!(request[..random.start], head[..]);
        assert_eq!(request[random.end..], tail[..]);
    }
}

fn gift() -> Bytes {
    call(
        0xc6f3afb3,
        &[
            words(&[0]),
            long(900),
            long(901),
            text("U"),
            text("u"),
            int(1),
            vector(vec![]),
            int(1),
            int(2),
        ],
    )
}

#[test]
fn a_locally_marked_offer_keeps_its_outcome_until_the_server_answers() {
    let out = run(
        json!({}),
        json!([
            ["storeOffer", 55, 1, 128, 700, gift(), true],
            ["mark", 55, 1, 999, 2],
            ["message", 55, 1],
            ["localFlags", 700, 0, "later"],
            ["mark", 55, 1, null, 2],
            ["message", 55, 1],
            ["localFlags", 700, 0, "now"],
            ["localFlags", 700, 128, "now"],
            ["mark", 55, 1, 700, 1],
            ["message", 55, 1],
            ["localFlags", 700, 4, "now"],
            ["localFlags", 700, 0, "now"],
            ["storeOffer", 55, 2, 0, 701, gift(), false],
            ["mark", 55, 2, 701, 1073741824],
            ["message", 55, 2],
            ["localFlags", 701, 0, "later"],
            ["localFlags", 701, 0, "now"],
            ["mark", 55, 2, null, 2],
            ["message", 55, 2],
            ["storeOffer", 55, 3, 128, 702, gift(), false],
            ["mark", 55, 3, null, 128],
            ["localFlags", 702, 0, "now"],
            ["mark", 55, 9, null, 2],
            [
                "storeGift",
                55,
                4,
                true,
                "ton",
                [true, false, false, false],
                gift()
            ],
            ["mark", 55, 4, null, 2],
            ["message", 55, 4]
        ]),
    );
    let forwarded = |flags: i32| json!(["note", flags, 700, 11, 14, [77, "sig"]]);
    let stored = |flags: i32, offer: i64| json!(["note", flags, offer, 11, 14, null]);
    assert_eq!(
        out["results"],
        json!([
            ["ok"],
            forwarded(128),
            0,
            ["ok"],
            forwarded(130),
            2,
            130,
            ["ok"],
            forwarded(130),
            4,
            0,
            ["ok"],
            stored(1073741824, 701),
            0,
            0,
            ["ok"],
            stored(1073741824, 701),
            ["ok"],
            0,
            ["ok"],
            ["ok"],
            ["note", false]
        ])
    );
}

#[test]
fn an_incoming_ton_gift_is_saved_to_the_profile_once_the_server_accepts() {
    let eligible = [true, false, false, false];
    let out = run(
        json!({ (SAVE): [
            words(&[0xbc799737]),
            "SAVE_FIXTURE",
            words(&[0x997275b5]),
            words(&[0x997275b5])
        ]}),
        json!([
            ["acceptChannelGift"],
            ["acceptGift", 1000, 1],
            ["acceptGift", 55, 9],
            ["storeGift", 55, 10, false, "ton", eligible, gift()],
            ["acceptGift", 55, 10],
            ["storeGift", 55, 11, true, "ton", eligible, gift()],
            ["acceptGift", 55, 11],
            ["acceptGift", 55, 11],
            ["message", 55, 11],
            ["acceptGift", 55, 11],
            ["message", 55, 11],
            ["storeGift", 55, 12, true, "stars", eligible, gift()],
            ["acceptGift", 55, 12],
            ["message", 55, 12]
        ]),
    );
    let answer = |value: bool| json!([value, "ok"]);
    assert_eq!(
        out["results"],
        json!([
            answer(false),
            answer(false),
            answer(false),
            answer(false),
            answer(false),
            answer(false),
            ["note", false],
            answer(true),
            ["note", true],
            answer(true),
            ["note", false]
        ])
    );
    let save = |id: i32| call(0x2a2a697c, &[words(&[0, 0x69279795]), int(id)]);
    assert_eq!(
        out["requests"][SAVE],
        json!([save(11), save(11), save(11), save(12)])
    );
}
