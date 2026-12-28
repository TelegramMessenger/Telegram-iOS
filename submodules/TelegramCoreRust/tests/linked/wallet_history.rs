use serde_json::{json, Value};

type Bytes = Vec<u8>;
const STATE: &str = "wallet.getState";
const HISTORY: &str = "wallet.getTransactions";
const BY_IDS: &str = "wallet.getTransactionsByIDs";
const BY_HASH: &str = "wallet.getTransactionsByMsgHash";
const GASLESS: &str = "wallet.getGaslessInfo";
const BALANCE: &str = "wallet.getExistingWaltBalance";
const ADDRESSES: &str = "wallet.getUserAddresses";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn blob(s: &[u8]) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn text(s: &str) -> Bytes {
    blob(s.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn wire_user(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("Wire"),
    ]
    .concat()
}
fn wire_channel(id: i64) -> Bytes {
    [
        words(&[0x7ad15240, 0x2100, 0]),
        long(id),
        long(id + 2000),
        text("Room"),
        words(&[0x37c1011c, 5]),
    ]
    .concat()
}
fn channel_peer(id: i64) -> i64 {
    (2_i64 << 32) + id
}
fn history(
    balance: i64,
    items: &[Bytes],
    next: Option<&str>,
    chats: &[Bytes],
    users: &[Bytes],
) -> Bytes {
    [
        words(&[0x4322d5a5, next.is_some() as u32]),
        long(balance),
        vector(items),
        next.map(text).unwrap_or_default(),
        vector(chats),
        vector(users),
    ]
    .concat()
}
#[allow(clippy::too_many_arguments)]
fn tx(
    flags: u32,
    id: &str,
    amount: i64,
    fee: i64,
    date: u32,
    peer: Bytes,
    comment: Option<&str>,
    hash: Option<&str>,
    nft: Option<Bytes>,
) -> Bytes {
    let flags = flags
        | (comment.is_some() as u32) << 3
        | (hash.is_some() as u32) << 4
        | (nft.is_some() as u32) << 7;
    [
        words(&[0x952dc143, flags]),
        text(id),
        long(amount),
        long(fee),
        words(&[date]),
        peer,
        comment.map(text).unwrap_or_default(),
        hash.map(text).unwrap_or_default(),
        nft.unwrap_or_default(),
    ]
    .concat()
}
fn domain_peer(code: u32, head: Bytes, address: &str, domain: Option<&str>, tail: Bytes) -> Bytes {
    [
        words(&[code, domain.is_some() as u32]),
        head,
        text(address),
        domain.map(text).unwrap_or_default(),
        tail,
    ]
    .concat()
}
fn gift_action(code: u32, body: Bytes) -> Bytes {
    [words(&[0x4af4aff8, code]), body].concat()
}
fn simple(flags: u32, id: &str, peer: Bytes) -> Bytes {
    tx(flags, id, 1, 2, 3, peer, None, None, None)
}
fn simple_snapshot(id: &str, peer: Value, action: Value, staking: Value, offer: Value) -> Value {
    json!([
        false, false, false, false, id, 1, 2, 3, peer, null, false, false, null, null, action,
        staking, offer
    ])
}
fn web(url: &str, hash: i64, size: u32, mime: &str) -> Bytes {
    [
        words(&[0x1c570ed1]),
        text(url),
        long(hash),
        words(&[size]),
        text(mime),
        vector(&[]),
    ]
    .concat()
}
fn web_direct(url: &str) -> Bytes {
    [
        words(&[0xf9c8bcc6]),
        text(url),
        words(&[5]),
        text("image/png"),
        vector(&[]),
    ]
    .concat()
}
fn unique_gift() -> Bytes {
    [
        words(&[0xc6f3afb3, 0]),
        long(901),
        long(902),
        text("Plush"),
        text("plush-7"),
        words(&[7]),
        vector(&[]),
        words(&[1, 100]),
    ]
    .concat()
}
fn minimal_nft() -> Bytes {
    [
        words(&[0x173dfaf3, 0]),
        text("EQitem"),
        text("EQowner"),
        text("12"),
    ]
    .concat()
}
fn full_nft() -> Bytes {
    let attribute = [words(&[0x4c1ef10e]), text("Color"), text("Red")].concat();
    [
        words(&[0x173dfaf3, 0x3ff]),
        text("EQcollection"),
        text("EQfull"),
        text("EQowner"),
        text("3"),
        text("Name"),
        text("Words"),
        web("https://a.example/i.png", 11, 100, "image/png"),
        web_direct("https://a.example/s.png"),
        web(
            "https://a.example/c.bin",
            13,
            300,
            "application/octet-stream",
        ),
        web(
            "https://a.example/l.tgs",
            14,
            400,
            "application/x-tgsticker",
        ),
        vector(&[attribute]),
        words(&[0x7d748d04]),
        text("{\"k\":1}"),
        unique_gift(),
    ]
    .concat()
}
fn file(url: &str, hash: i64, size: u32, mime: &str) -> Value {
    json!([url, hash, size, mime, url, size, hash])
}
fn check(cases: Vec<(Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (replies, actions, trace, requests) in cases {
        inputs.push(json!({"replies":replies,"actions":actions}));
        expected.push(json!({"trace":trace,"requests":requests}));
    }
    assert_eq!(
        crate::common::batch("linked-wallet_history", &inputs),
        expected
    );
}

#[test]
fn state_flags_and_failures_map_to_wallet_states() {
    let ready = |flags: u32| {
        [
            words(&[0x95c5346b, flags]),
            text("EQme"),
            blob(&[1, 2, 3]),
            long(-5),
        ]
        .concat()
    };
    check(vec![(
        json!({(STATE):[words(&[0x9cb9b2ec, 0]), words(&[0x9cb9b2ec, 1]), ready(1), ready(2), ready(4), "WALLET_UNAVAILABLE"]}),
        json!(vec![json!({"op":"state"}); 6]),
        json!([
            ["empty", false],
            ["empty", true],
            ["ready", true, false, false, "EQme", [1, 2, 3], -5],
            ["ready", false, true, false, "EQme", [1, 2, 3], -5],
            ["ready", false, false, true, "EQme", [1, 2, 3], -5],
            {"error":"generic"}
        ]),
        json!({(STATE):vec![words(&[0xab83b33a]); 6]}),
    )]);
}

#[test]
fn history_decodes_every_peer_kind_flags_and_offer_stage() {
    let offer = |code: u32, flags: u32, counterparty: Option<&str>, tail: Bytes| {
        gift_action(
            code,
            [
                words(&[flags]),
                text("EQoffer"),
                counterparty.map(text).unwrap_or_default(),
                tail,
            ]
            .concat(),
        )
    };
    let items = vec![
        tx(
            0x167,
            "1:a",
            -9,
            4,
            500,
            domain_peer(0xd4ea706d, long(5), "EQu", Some("u.ton"), vec![]),
            Some("hello"),
            Some("hash1"),
            None,
        ),
        simple(
            0,
            "2",
            domain_peer(0xd4ea706d, long(6), "EQgone", None, vec![]),
        ),
        simple(
            0,
            "3",
            domain_peer(0x54e70c31, long(8), "EQc", None, vec![]),
        ),
        simple(
            0,
            "4",
            domain_peer(0x54e70c31, long(9), "EQnoc", Some("c.ton"), vec![]),
        ),
        simple(0, "5", words(&[0xf4729499, 1])),
        simple(0, "6", words(&[0xf4729499, 0])),
        simple(
            0,
            "7",
            domain_peer(0x062cc1bc, vec![], "EQa", Some("a.ton"), vec![]),
        ),
        simple(
            0,
            "8",
            domain_peer(0xe595186e, vec![], "EQr", None, text("Ramp")),
        ),
        simple(0, "9", words(&[0x728bed5a])),
        simple(0, "10", words(&[0x9f7783f7, 0x55b9ed3b])),
        simple(0, "11", words(&[0x9f7783f7, 0x0f18bd73])),
        simple(0, "12", words(&[0x9f7783f7, 0x34e46ca8])),
        simple(0, "13", gift_action(0xf932b52d, vec![])),
        simple(0, "14", gift_action(0x9a082f8e, vec![])),
        simple(
            0,
            "15",
            gift_action(0x480a59bd, [words(&[1]), long(5), long(9)].concat()),
        ),
        simple(
            0,
            "16",
            gift_action(0x480a59bd, [words(&[0]), long(9)].concat()),
        ),
        simple(
            0,
            "17",
            offer(
                0xe50fd20e,
                3,
                Some("EQseller"),
                [long(10), long(12), long(2), words(&[77])].concat(),
            ),
        ),
        simple(
            0,
            "18",
            offer(0xe50fd20e, 0, None, [long(10), long(12), long(2)].concat()),
        ),
        simple(
            0,
            "19",
            offer(
                0xf4d60e48,
                1,
                Some("EQseller"),
                [long(10), long(2)].concat(),
            ),
        ),
        simple(
            0,
            "20",
            offer(0xf4d60e48, 0, Some(""), [long(10), long(2)].concat()),
        ),
        simple(
            0,
            "21",
            offer(
                0x65c8b78d,
                7,
                Some("EQx"),
                [long(10), long(8), long(2)].concat(),
            ),
        ),
        simple(0, "22", offer(0x65c8b78d, 0, None, long(8))),
        simple(
            0,
            "23",
            offer(0xc5a854ec, 3, Some("EQx"), [long(10), long(8)].concat()),
        ),
        simple(0, "24", offer(0xc5a854ec, 0, None, long(8))),
        simple(
            0,
            "25",
            offer(0xda858ed0, 3, Some("EQx"), [long(10), long(8)].concat()),
        ),
        simple(0, "26", offer(0xda858ed0, 0, None, long(8))),
    ];
    let reply = history(
        1234,
        &items,
        Some("next"),
        &[wire_channel(8)],
        &[wire_user(5)],
    );
    let plain =
        |id: &str, peer: Value| simple_snapshot(id, peer, json!(null), json!(null), json!(null));
    let gift = |id: &str, peer: Value, action: &str, offer: Value| {
        simple_snapshot(id, peer, json!(action), json!(null), offer)
    };
    let to = |address: &str| json!(["address", address, null]);
    let unsupported = || json!(["unsupported"]);
    let both = r#"{"counterpartyAddress":"EQx","offerAddress":"EQoffer"}"#;
    let bare = r#"{"offerAddress":"EQoffer"}"#;
    let seller = r#"{"counterpartyAddress":"EQseller","offerAddress":"EQoffer"}"#;
    let expected = json!([
        [
            true,
            true,
            true,
            true,
            "1:a",
            -9,
            4,
            500,
            ["user", 5, "EQu", "u.ton"],
            "hello",
            true,
            true,
            "hash1",
            null,
            null,
            null,
            null
        ],
        plain("2", to("EQgone")),
        plain("3", json!(["channel", channel_peer(8), "EQc", null])),
        plain("4", json!(["address", "EQnoc", "c.ton"])),
        plain("5", json!(["gift", true])),
        plain("6", json!(["gift", false])),
        plain("7", json!(["address", "EQa", "a.ton"])),
        plain("8", json!(["onramp", "EQr", null, "Ramp"])),
        plain("9", unsupported()),
        simple_snapshot("10", unsupported(), json!(null), json!(0), json!(null)),
        simple_snapshot("11", unsupported(), json!(null), json!(1), json!(null)),
        simple_snapshot("12", unsupported(), json!(null), json!(2), json!(null)),
        gift("13", unsupported(), "0", json!(null)),
        gift("14", unsupported(), "2", json!(null)),
        gift(
            "15",
            unsupported(),
            r#"{"kind":8,"oldPrice":5,"price":9}"#,
            json!(null)
        ),
        gift("16", unsupported(), r#"{"kind":8,"price":9}"#, json!(null)),
        gift(
            "17",
            to("EQseller"),
            &format!(
                r#"{{"amount":12,"expiresAt":77,"kind":3,"offer":{seller},"price":10,"serviceFee":2}}"#
            ),
            json!(["EQoffer", "EQseller"])
        ),
        gift(
            "18",
            unsupported(),
            &format!(r#"{{"amount":12,"kind":3,"offer":{bare},"price":10,"serviceFee":2}}"#),
            json!(["EQoffer", null])
        ),
        gift(
            "19",
            to("EQseller"),
            &format!(r#"{{"isBuyer":true,"kind":4,"offer":{seller},"price":10,"serviceFee":2}}"#),
            json!(["EQoffer", "EQseller"])
        ),
        gift(
            "20",
            unsupported(),
            r#"{"isBuyer":false,"kind":4,"offer":{"counterpartyAddress":"","offerAddress":"EQoffer"},"price":10,"serviceFee":2}"#,
            json!(["EQoffer", ""])
        ),
        gift(
            "21",
            to("EQx"),
            &format!(r#"{{"fine":2,"kind":5,"offer":{both},"price":10,"refundAmount":8}}"#),
            json!(["EQoffer", "EQx"])
        ),
        gift(
            "22",
            unsupported(),
            &format!(r#"{{"kind":5,"offer":{bare},"refundAmount":8}}"#),
            json!(["EQoffer", null])
        ),
        gift(
            "23",
            to("EQx"),
            &format!(r#"{{"kind":6,"offer":{both},"price":10,"refundAmount":8}}"#),
            json!(["EQoffer", "EQx"])
        ),
        gift(
            "24",
            unsupported(),
            &format!(r#"{{"kind":6,"offer":{bare},"refundAmount":8}}"#),
            json!(["EQoffer", null])
        ),
        gift(
            "25",
            to("EQx"),
            &format!(r#"{{"kind":7,"offer":{both},"price":10,"refundAmount":8}}"#),
            json!(["EQoffer", "EQx"])
        ),
        gift(
            "26",
            unsupported(),
            &format!(r#"{{"kind":7,"offer":{bare},"refundAmount":8}}"#),
            json!(["EQoffer", null])
        )
    ]);
    let query = |flags: u32, offset: &str, limit: u32| {
        [words(&[0xa8830a83, flags]), text(offset), words(&[limit])].concat()
    };
    check(vec![(
        json!({(HISTORY):[reply, history(0, &[], None, &[], &[]), history(1, &[], None, &[], &[]), history(2, &[], None, &[], &[]), "WALLET_UNAVAILABLE"]}),
        json!([
            {"op":"history","in":false,"out":false,"offset":"","limit":50},
            {"op":"history","in":true,"out":false,"offset":"a","limit":1},
            {"op":"history","in":false,"out":true,"offset":"b","limit":2},
            {"op":"history","in":true,"out":true,"offset":"c","limit":3},
            {"op":"history","in":true,"out":true,"offset":"","limit":4}
        ]),
        json!([
            [1234, "next", expected],
            [0, null, []],
            [1, null, []],
            [2, null, []],
            {"error":"generic"}
        ]),
        json!({(HISTORY):[query(0, "", 50), query(1, "a", 1), query(2, "b", 2), query(3, "c", 3), query(3, "", 4)]}),
    )]);
}

#[test]
fn history_by_id_and_hash_keeps_collectible_metadata() {
    let items = [
        tx(
            0,
            "n1",
            1,
            2,
            3,
            words(&[0x728bed5a]),
            None,
            None,
            Some(full_nft()),
        ),
        tx(
            0,
            "n2",
            1,
            2,
            3,
            words(&[0x728bed5a]),
            None,
            None,
            Some(minimal_nft()),
        ),
    ];
    let full = json!([
        "EQcollection",
        "EQfull",
        "EQowner",
        "3",
        "Name",
        "Words",
        file("https://a.example/i.png", 11, 100, "image/png"),
        null,
        file(
            "https://a.example/c.bin",
            13,
            300,
            "application/octet-stream"
        ),
        file(
            "https://a.example/l.tgs",
            14,
            400,
            "application/x-tgsticker"
        ),
        [["Color", "Red"]],
        "{\"k\":1}",
        [901, 902, "Plush", 7, "plush-7"]
    ]);
    let minimal = json!([
        null, "EQitem", "EQowner", "12", null, null, null, null, null, null, null, null, null
    ]);
    let row = |id: &str, nft: Value| {
        json!([
            false,
            false,
            false,
            false,
            id,
            1,
            2,
            3,
            ["unsupported"],
            null,
            false,
            false,
            null,
            nft,
            null,
            null,
            null
        ])
    };
    let ids = |code: u32, values: &[&str]| {
        [
            words(&[code]),
            vector(&values.iter().map(|x| text(x)).collect::<Vec<_>>()),
        ]
        .concat()
    };
    check(vec![(
        json!({(BY_IDS):[history(7, &items, None, &[], &[]), "BAD"],(BY_HASH):[history(8, &[], Some(""), &[], &[]), "BAD"]}),
        json!([
            {"op":"byIds","ids":["n1","n2"]},
            {"op":"byIds","ids":[]},
            {"op":"byHash","hashes":["h"]},
            {"op":"byHash","hashes":["h","i"]}
        ]),
        json!([
            [7, null, [row("n1", full), row("n2", minimal)]],
            {"error":"generic"},
            [8, "", []],
            {"error":"generic"}
        ]),
        json!({(BY_IDS):[ids(0x811ceab6, &["n1","n2"]), ids(0x811ceab6, &[])],(BY_HASH):[ids(0xa6bb795d, &["h"]), ids(0xa6bb795d, &["h","i"])]}),
    )]);
}

#[test]
fn gasless_info_takes_the_last_update_and_requires_one() {
    let info = |flags: u32, left: u32, reset: u32, min: i64, relayer: &str| {
        [
            words(&[0xa8ae1cac, flags, left, reset]),
            long(min),
            text(relayer),
        ]
        .concat()
    };
    let updates = |items: &[Bytes]| {
        [
            words(&[0x74ae4240]),
            vector(items),
            vector(&[]),
            vector(&[]),
            words(&[7200, 0]),
        ]
        .concat()
    };
    check(vec![(
        json!({(GASLESS):[updates(&[info(1, 2, 3, 4, "first"), info(0, 5, 6, 7, "second")]), updates(&[info(1, 9, 8, 7, "one")]), updates(&[]), "GASLESS_DOWN"]}),
        json!(vec![json!({"op":"gasless"}); 4]),
        json!([
            [false, 5, 6, 7, "second"],
            [true, 9, 8, 7, "one"],
            {"error":"generic"},
            {"error":"generic"}
        ]),
        json!({(GASLESS):vec![words(&[0x742df0a1]); 4]}),
    )]);
}

#[test]
fn existing_balance_emits_the_cached_flag_before_the_refreshed_value() {
    let balance = |flags: u32, url: &str| [words(&[0xbde90a8d, flags]), text(url)].concat();
    check(vec![(
        json!({(BALANCE):["DOWN", balance(1, "u"), "DOWN", balance(1, ""), balance(0, "")]}),
        json!(vec![json!({"op":"balance"}); 5]),
        json!([
            [[false, null]],
            [[false, null], [true, "u"]],
            [[true, null]],
            [[true, null], [true, ""]],
            [[true, null], [false, ""]]
        ]),
        json!({(BALANCE):vec![words(&[0x691f4360]); 5]}),
    )]);
}

#[test]
fn user_addresses_cache_by_single_key_and_every_address() {
    let key = |n: u8| vec![n; 32];
    let address = |user: Option<i64>, value: &str, public: &[u8]| {
        [
            words(&[0xfe78eecc, user.is_some() as u32]),
            user.map(long).unwrap_or_default(),
            text(value),
            blob(public),
        ]
        .concat()
    };
    let reply = |items: &[Bytes], users: &[Bytes]| {
        [words(&[0x928e7b55]), vector(items), vector(users)].concat()
    };
    let request = |flags: u32, users: &[Bytes], addresses: &[&str]| {
        [
            words(&[0x5275dfdd, flags]),
            vector(users),
            vector(&addresses.iter().map(|x| text(x)).collect::<Vec<_>>()),
        ]
        .concat()
    };
    let input_self = words(&[0xf7c1b13f]);
    let input_five = [words(&[0xf21158c6]), long(5), long(1005)].concat();
    let ask = |users: Value, addresses: Value, force: bool, age: Value| json!({"op":"addresses","users":users,"addresses":addresses,"force":force,"age":age});
    let row = |user: Value, value: &str, n: u8| json!([user, value, key(n)]);
    check(vec![(
        json!({(ADDRESSES):[
            reply(&[address(Some(5), "EQ5", &key(5))], &[wire_user(5)]),
            reply(&[address(Some(5), "EQ5b", &key(6))], &[]),
            reply(&[address(Some(1000), "EQself", &key(1)), address(Some(5), "EQ5", &key(5))], &[]),
            reply(&[], &[]),
            reply(&[], &[]),
            reply(&[], &[]),
            reply(&[address(None, "EQplain", &key(9))], &[]),
            reply(&[address(None, "EQshort", &[1, 2]), address(Some(77), "EQunknown", &key(7))], &[]),
            "DOWN"
        ]}),
        json!([
            ask(json!([]), json!([]), false, json!(null)),
            {"op":"users","ids":[5, 77000]},
            ask(json!([5]), json!([]), false, json!(null)),
            ask(json!([5]), json!([]), false, json!(null)),
            ask(json!([5]), json!([]), false, json!(-1)),
            ask(json!([1000, 5]), json!([]), true, json!(null)),
            ask(json!([]), json!(["EQnone"]), false, json!(null)),
            ask(json!([]), json!(["EQnone"]), false, json!(null)),
            ask(json!([]), json!(["EQnone"]), true, json!(-1)),
            ask(json!([]), json!(["EQnone"]), false, json!(null)),
            ask(json!([]), json!(["EQplain"]), false, json!(null)),
            ask(json!([]), json!(["EQplain"]), false, json!(null)),
            ask(json!([]), json!(["EQshort", "EQunknown"]), false, json!(null)),
            ask(json!([6]), json!([]), false, json!(null)),
            ask(json!([channel_peer(5)]), json!([]), false, json!(null)),
            ask(json!([]), json!(["EQfail"]), false, json!(null)),
            {"op":"cachedPeers","addresses":[]},
            {"op":"cachedPeers","addresses":["EQ5","EQ5","EQself","EQplain","EQshort","EQunknown","EQmissing"]}
        ]),
        json!([
            [],
            [row(json!(5), "EQ5", 5)],
            [row(json!(5), "EQ5", 5)],
            [row(json!(5), "EQ5b", 6)],
            [row(json!(1000), "EQself", 1), row(json!(5), "EQ5", 5)],
            [],
            [],
            [],
            [],
            [row(json!(null), "EQplain", 9)],
            [row(json!(null), "EQplain", 9)],
            [[null, "EQshort", [1, 2]], row(json!(77), "EQunknown", 7)],
            {"error":"generic"},
            {"error":"generic"},
            {"error":"generic"},
            [],
            [["address", "EQplain", null], ["user", 5, "EQ5", null]]
        ]),
        json!({(ADDRESSES):[
            request(0, std::slice::from_ref(&input_five), &[]),
            request(0, std::slice::from_ref(&input_five), &[]),
            request(1, &[input_self, input_five], &[]),
            request(0, &[], &["EQnone"]),
            request(0, &[], &["EQnone"]),
            request(1, &[], &["EQnone"]),
            request(0, &[], &["EQplain"]),
            request(0, &[], &["EQshort", "EQunknown"]),
            request(0, &[], &["EQfail"])
        ]}),
    )]);
}
