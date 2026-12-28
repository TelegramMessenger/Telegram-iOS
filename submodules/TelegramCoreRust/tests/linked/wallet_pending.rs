use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SERVICE_PEER: i64 = 5;
const LATER: i64 = 2_000_000_000;
const PAST: i64 = 1000;
const HASH: &str = "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=";
const OTHER_HASH: &str = "AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=";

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
fn rpc(code: i32, message: &str) -> Value {
    json!({"code":code,"text":message})
}
fn create(operation: &str, random: i64, timestamp: i64) -> Value {
    json!({"op":"create","peer":SERVICE_PEER,"operation":operation,"random":random,"amount":7,"address":"EQto","comment":"hi","encrypted":true,"timestamp":timestamp})
}
fn created(operation: &str) -> Value {
    json!([SERVICE_PEER, true, operation])
}
fn expired(operation: &str, random: i64, timestamp: i64, then: &str) -> Value {
    json!({"op":"expired","peer":SERVICE_PEER,"operation":operation,"random":random,"timestamp":timestamp,"then":then,"received":PAST,"trace":HASH,"id":40})
}
fn dump() -> Value {
    json!({"op":"dump","peer":SERVICE_PEER})
}
fn users() -> Value {
    json!({"op":"users","ids":[SERVICE_PEER]})
}
fn server(id: i64, tx: Value) -> Value {
    json!({"op":"server","peer":SERVICE_PEER,"id":id,"tx":tx})
}
fn attribute(
    op: &str,
    expires: Value,
    previous: i64,
    hash: Value,
    tx: Value,
    trace: Value,
    server: Value,
) -> Value {
    json!([op, expires, previous, hash, tx, trace, server])
}
fn media(tx: &str) -> Value {
    json!([[5, "EQto", tx, null, false]])
}
fn local_media() -> Value {
    json!([[7, "EQto", "", "hi", true]])
}
fn local_row(stable: i64, attribute: Value) -> Value {
    json!([1, stable, attribute, local_media()])
}
fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"actions":actions})];
    assert_eq!(
        crate::common::batch("linked-wallet_pending", &inputs),
        [json!({"trace":trace,"requests":requests})]
    );
}

#[test]
fn creation_requires_a_known_person_and_a_positive_amount() {
    let ask = |peer: i64, amount: i64| json!({"op":"create","peer":peer,"operation":"o","random":1,"amount":amount,"address":"EQto","comment":null,"encrypted":false,"timestamp":LATER});
    run(
        json!([]),
        json!([
            users(),
            {"op":"bot","peer":6},
            ask((2_i64 << 32) + 5, 7),
            ask(SERVICE_PEER, 0),
            ask(SERVICE_PEER, -1),
            ask(7, 7),
            ask(6, 7),
            server(40, json!("old")),
            create("a", 1, LATER),
            dump()
        ]),
        json!([
            null,
            null,
            null,
            null,
            null,
            created("a"),
            [
                2,
                [
                    local_row(
                        0,
                        attribute(
                            "a",
                            json!(2_000_000_090_i64),
                            40,
                            json!(null),
                            json!(null),
                            json!(null),
                            json!(null)
                        )
                    ),
                    [0, null, null, media("old")]
                ],
                [[
                    1,
                    attribute(
                        "a",
                        json!(2_000_000_090_i64),
                        40,
                        json!(null),
                        json!(null),
                        json!(null),
                        json!(null)
                    )
                ]]
            ]
        ]),
        json!([]),
    );
}

#[test]
fn renewal_and_acceptance_only_change_an_unsent_receipt() {
    let renew = |op: &str, amount: i64, expires: i64| json!({"op":"renew","ref":op,"amount":amount,"address":"EQnew","comment":"c","encrypted":false,"expires":expires});
    let accept = |op: &str, hash: &str, received: i64| json!({"op":"accept","ref":op,"hash":hash,"received":received});
    let changed = json!([[9, "EQnew", "", "c", false]]);
    let renewed = attribute(
        "a",
        json!(2_000_000_200_i64),
        0,
        json!(null),
        json!(null),
        json!(null),
        json!(null),
    );
    let accepted = attribute(
        "a",
        json!(2_000_000_390_i64),
        0,
        json!("h1"),
        json!(null),
        json!(null),
        json!(null),
    );
    let row = |attribute: &Value| json!([1, [[1, 0, attribute, changed]], [[1, attribute]]]);
    let mut wrong_renew = renew("a", 100, 2_100_000_000);
    wrong_renew["as"] = json!("other");
    let mut wrong_accept = accept("a", "zz", 2_100_000_000);
    wrong_accept["as"] = json!("other");
    run(
        json!([]),
        json!([
            users(),
            create("a", 1, LATER),
            renew("a", 9, 2_000_000_200),
            renew("a", 0, 2_100_000_000),
            wrong_renew,
            wrong_accept,
            dump(),
            renew("a", 9, 10),
            {"op":"unresolved","ref":"a"},
            {"op":"unresolved","ref":"a","as":"other"},
            accept("a", "h1", 2_000_000_300),
            accept("a", "h2", 2_100_000_000),
            renew("a", 100, 2_100_000_000),
            dump(),
            {"op":"remove","ref":"a","as":"other"},
            {"op":"foreignUpdate","ref":"a"},
            dump(),
            {"op":"remove","ref":"a"},
            dump(),
            create("b", 2, LATER),
            accept("b", "h", PAST),
            {"op":"unresolved","ref":"b"},
            expired("c", 3, PAST, "accept"),
            expired("d", 4, PAST, "resolve"),
            expired("e", 5, PAST, "chain"),
            accept("e", "h", LATER),
            {"op":"unresolved","ref":"e"},
            dump()
        ]),
        json!([
            created("a"),
            row(&renewed),
            true,
            false,
            row(&accepted),
            row(&accepted),
            [0, [], []],
            created("b"),
            false,
            [false, false],
            [false, false],
            [false, false],
            false,
            [0, [], []]
        ]),
        json!([]),
    );
}

#[test]
fn resolution_adopts_the_matching_history_message_and_keeps_the_local_stable_id() {
    let trace = HASH;
    let adopted = |tx: &str, stable: i64| json!([0, stable, null, media(tx)]);
    let plain = |tx: &str| json!([0, null, null, media(tx)]);
    let prefixed = format!("77:{HASH}");
    let requested = |op: &str, previous: i64, tx: Value, chain: Value| {
        attribute(
            op,
            json!(2_000_000_090_i64),
            previous,
            json!(null),
            tx,
            chain,
            json!(null),
        )
    };
    run(
        json!([]),
        json!([
            users(),
            create("a", 1, LATER),
            {"op":"server","peer":SERVICE_PEER,"id":1,"tx":prefixed,"incoming":true},
            {"op":"server","peer":SERVICE_PEER,"id":2,"tx":prefixed,"forwarded":true},
            server(3, json!(format!("x:{HASH}"))),
            server(4, json!(null)),
            server(5, json!(format!("5:{OTHER_HASH}"))),
            {"op":"resolve","ref":"a","tx":""},
            {"op":"resolve","ref":"a","tx":HASH,"as":"other"},
            {"op":"resolve","ref":"a","tx":HASH},
            {"op":"unresolved","ref":"a"},
            {"op":"resolve","ref":"a","tx":"different"},
            {"op":"resolve","ref":"a","tx":HASH,"failed":true},
            {"op":"remove","ref":"a"},
            dump(),
            server(6, json!(prefixed)),
            {"op":"resolve","ref":"a","tx":HASH,"failed":false},
            dump()
        ]),
        json!([
            created("a"),
            false,
            [
                6,
                [
                    local_row(0, requested("a", 0, json!(HASH), json!(null))),
                    plain(&format!("5:{OTHER_HASH}")),
                    plain(&format!("x:{HASH}")),
                    plain(&prefixed),
                    plain(&prefixed)
                ],
                [[1, requested("a", 0, json!(HASH), json!(null))]]
            ],
            [
                6,
                [
                    adopted(&prefixed, 0),
                    plain(&format!("5:{OTHER_HASH}")),
                    plain(&format!("x:{HASH}")),
                    plain(&prefixed),
                    plain(&prefixed)
                ],
                []
            ]
        ]),
        json!([]),
    );
    run(
        json!([]),
        json!([
            users(),
            server(1, json!("exact")),
            create("a", 1, LATER),
            {"op":"chain","ref":"a","trace":"short"},
            {"op":"chain","ref":"a","trace":"!".repeat(44)},
            {"op":"chain","ref":"a","trace":trace,"as":"other"},
            {"op":"chain","ref":"a","trace":trace},
            {"op":"chain","ref":"a","trace":trace},
            {"op":"chain","ref":"a","trace":OTHER_HASH},
            {"op":"resolve","ref":"a","tx":"x","failed":true},
            {"op":"remove","ref":"a"},
            dump(),
            server(2, json!(format!("9:{trace}"))),
            {"op":"server","peer":SERVICE_PEER,"id":3,"tx":"noise","count":150},
            {"op":"chain","ref":"a","trace":trace},
            {"op":"dump","peer":SERVICE_PEER,"limit":1},
            create("b", 2, LATER),
            {"op":"resolve","ref":"b","tx":"gone"},
            {"op":"dump","peer":SERVICE_PEER,"limit":1},
            create("c", 3, PAST),
            {"op":"chain","ref":"c","trace":trace}
        ]),
        json!([
            created("a"),
            [
                2,
                [
                    local_row(0, requested("a", 1, json!(null), json!(trace))),
                    plain("exact")
                ],
                [[1, requested("a", 1, json!(null), json!(trace))]]
            ],
            [152, [plain("noise")], []],
            created("b"),
            [
                153,
                [local_row(
                    1,
                    requested("b", 152, json!("gone"), json!(null))
                )],
                [[1, requested("b", 152, json!("gone"), json!(null))]]
            ],
            created("c")
        ]),
        json!([]),
    );
}

#[test]
fn server_message_ids_take_priority_over_transaction_matching() {
    let mapped = |op: &str, id: i64, previous: i64| {
        attribute(
            op,
            json!(2_000_000_090_i64),
            previous,
            json!(null),
            json!(null),
            json!(null),
            json!(id),
        )
    };
    let row = |op: &str, id: i64| {
        json!([
            1,
            [local_row(0, mapped(op, id, 0))],
            [[1, mapped(op, id, 0)]]
        ])
    };
    run(
        json!([]),
        json!([
            users(),
            create("a", 11, LATER),
            {"op":"mappings","pairs":[]},
            {"op":"mappings","pairs":[[99, 5]]},
            {"op":"mappings","pairs":[[11, 0]]},
            {"op":"mappings","pairs":[[11, 30]]},
            {"op":"mappings","pairs":[[11, 31]]},
            dump(),
            {"op":"unresolved","ref":"a"},
            {"op":"replace","ref":"a","id":29},
            {"op":"resolve","ref":"a","tx":"t"},
            {"op":"dump","peer":SERVICE_PEER},
            server(29, json!("t")),
            {"op":"replace","ref":"a","id":29},
            {"op":"server","peer":SERVICE_PEER,"id":30,"tx":"other","incoming":true},
            {"op":"replace","ref":"a","id":30},
            {"op":"dump","peer":SERVICE_PEER}
        ]),
        json!([
            created("a"),
            [],
            [],
            [],
            [SERVICE_PEER],
            [SERVICE_PEER],
            row("a", 30),
            false,
            [
                1,
                [local_row(
                    0,
                    attribute(
                        "a",
                        json!(2_000_000_090_i64),
                        0,
                        json!(null),
                        json!("t"),
                        json!(null),
                        json!(30)
                    )
                )],
                [[
                    1,
                    attribute(
                        "a",
                        json!(2_000_000_090_i64),
                        0,
                        json!(null),
                        json!("t"),
                        json!(null),
                        json!(30)
                    )
                ]]
            ],
            [
                3,
                [
                    local_row(
                        0,
                        attribute(
                            "a",
                            json!(2_000_000_090_i64),
                            0,
                            json!(null),
                            json!("t"),
                            json!(null),
                            json!(30)
                        )
                    ),
                    [0, null, null, media("other")],
                    [0, null, null, media("t")]
                ],
                [[
                    1,
                    attribute(
                        "a",
                        json!(2_000_000_090_i64),
                        0,
                        json!(null),
                        json!("t"),
                        json!(null),
                        json!(30)
                    )
                ]]
            ]
        ]),
        json!([]),
    );
    run(
        json!([]),
        json!([
            users(),
            create("a", 11, LATER),
            {"op":"mappings","pairs":[[11, 30]]},
            server(30, json!("landed")),
            {"op":"resolve","ref":"a","tx":"anything"},
            dump(),
            server(40, json!("late")),
            expired("b", 12, PAST, "replace"),
            dump(),
            create("c", 13, LATER),
            server(50, json!("unrelated")),
            {"op":"replace","ref":"c","id":50},
            {"op":"dropRaw","peer":SERVICE_PEER,"namespace":0,"id":50},
            dump()
        ]),
        json!([
            created("a"),
            [SERVICE_PEER],
            [1, [[0, 0, null, media("landed")]], []],
            [false, false],
            [
                2,
                [
                    [0, null, null, media("late")],
                    [0, 0, null, media("landed")]
                ],
                []
            ],
            created("c"),
            [
                4,
                [
                    local_row(
                        1,
                        attribute(
                            "c",
                            json!(2_000_000_090_i64),
                            40,
                            json!(null),
                            json!(null),
                            json!(null),
                            json!(null)
                        )
                    ),
                    [0, null, null, media("unrelated")],
                    [0, null, null, media("late")],
                    [0, 0, null, media("landed")]
                ],
                [[
                    1,
                    attribute(
                        "c",
                        json!(2_000_000_090_i64),
                        40,
                        json!(null),
                        json!(null),
                        json!(null),
                        json!(null)
                    )
                ]]
            ]
        ]),
        json!([]),
    );
}

fn updates(items: &[Bytes], users: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(users),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}
fn gasless_update() -> Bytes {
    [words(&[0xa8ae1cac, 1, 3, 4]), long(5), text("relay")].concat()
}
fn sent_update(flags: u32, hash: &str, transaction: Option<Bytes>) -> Bytes {
    [
        words(&[0xb1434d4a, flags | (transaction.is_some() as u32) << 1]),
        text(hash),
        transaction.unwrap_or_default(),
    ]
    .concat()
}
fn wallet_transaction(flags: u32, id: &str, user: i64) -> Bytes {
    [
        words(&[0x952dc143, flags]),
        text(id),
        long(-7),
        long(1),
        words(&[5]),
        words(&[0xd4ea706d, 0]),
        long(user),
        text("EQto"),
    ]
    .concat()
}
fn message_id(id: u32, random: i64) -> Bytes {
    [words(&[0x4e90bfd6, id]), long(random)].concat()
}
fn request(flags: u32, gasless: Option<usize>, user: Option<i64>, random: i64) -> Bytes {
    let input = match user {
        Some(id) => [words(&[0xf21158c6]), long(id), long(id + 1000)].concat(),
        None => words(&[0xb98886cf]),
    };
    [
        words(&[0xd9e5d9e2, flags]),
        blob(&[0xab; 2]),
        gasless.map(|n| blob(&vec![0xcd; n])).unwrap_or_default(),
        input,
        long(random),
    ]
    .concat()
}
fn send(random: i64, peer: Value, reference: Value) -> Value {
    json!({"op":"send","normal":2,"random":random,"peer":peer,"ref":reference})
}

#[test]
fn transfer_payload_limits_and_server_errors_are_reported() {
    let sized = |normal: usize, gasless: Value| json!({"op":"send","normal":normal,"gasless":gasless,"random":1});
    run(
        json!([
            rpc(400, "WALLET_TRANSFER_DATA_INVALID"),
            rpc(400, "WALLET_KEY_MISMATCH"),
            rpc(400, "WALLET_TRANSFER_SEND_FAILED"),
            rpc(-503, "Timeout"),
            rpc(500, "INTERNAL")
        ]),
        json!([
            users(),
            sized(0, json!(null)),
            sized(16385, json!(null)),
            sized(1, json!(16385)),
            create("a", 1, LATER),
            {"op":"send","normal":0,"random":1,"ref":"a"},
            dump(),
            sized(16384, json!(16384)),
            send(2, json!(null), json!(null)),
            send(3, json!(SERVICE_PEER), json!(null)),
            send(4, json!(77), json!(null)),
            send(5, json!((2_i64 << 32) + 5), json!(null))
        ]),
        json!([
            "invalidData",
            "invalidData",
            "invalidData",
            created("a"),
            "invalidData",
            [0, [], []],
            "invalidData",
            "keyMismatch",
            "sendFailed",
            "network",
            "generic"
        ]),
        json!([
            32796,
            request(0, None, None, 2),
            request(0, None, Some(SERVICE_PEER), 3),
            request(0, None, None, 4),
            request(0, None, None, 5)
        ]),
    );
}

#[test]
fn accepted_transfers_record_the_hash_and_adopt_the_returned_transaction() {
    let ok = updates(
        &[
            message_id(60, 21),
            sent_update(1, "msg", Some(wallet_transaction(0, "tx-1", SERVICE_PEER))),
            gasless_update(),
        ],
        &[],
    );
    let failed_on_chain = updates(
        &[
            sent_update(0, "msg", Some(wallet_transaction(4, "tx-2", SERVICE_PEER))),
            gasless_update(),
        ],
        &[],
    );
    let elsewhere = updates(
        &[
            sent_update(0, "msg", Some(wallet_transaction(0, "tx-3", 8))),
            gasless_update(),
        ],
        &[],
    );
    let no_hash = updates(&[sent_update(0, "", None), gasless_update()], &[]);
    let no_gasless = updates(&[sent_update(0, "msg", None)], &[]);
    let gasless_request = request(1, Some(3), Some(SERVICE_PEER), 21);
    let mut first = send(21, json!(SERVICE_PEER), json!("a"));
    first["gasless"] = json!(3);
    let accepted = |op: &str, previous: i64| {
        attribute(
            op,
            json!("now+90"),
            previous,
            json!("msg"),
            json!(null),
            json!(null),
            json!(null),
        )
    };
    run(
        json!([ok, failed_on_chain, elsewhere, no_hash, no_gasless]),
        json!([
            users(),
            create("a", 21, LATER),
            first,
            dump(),
            create("b", 22, LATER),
            send(22, json!(SERVICE_PEER), json!("b")),
            dump(),
            create("c", 23, LATER),
            send(23, json!(SERVICE_PEER), json!("c")),
            create("d", 24, LATER),
            send(24, json!(SERVICE_PEER), json!("d")),
            send(25, json!(SERVICE_PEER), json!("d")),
            dump()
        ]),
        json!([
            created("a"),
            [
                true,
                "msg",
                ["tx-1", false, SERVICE_PEER, "EQto"],
                [true, 3]
            ],
            [
                1,
                [local_row(
                    0,
                    attribute(
                        "a",
                        json!("now+90"),
                        0,
                        json!("msg"),
                        json!("tx-1"),
                        json!(null),
                        json!(60)
                    )
                )],
                [[
                    1,
                    attribute(
                        "a",
                        json!("now+90"),
                        0,
                        json!("msg"),
                        json!("tx-1"),
                        json!(null),
                        json!(60)
                    )
                ]]
            ],
            created("b"),
            [
                false,
                "msg",
                ["tx-2", true, SERVICE_PEER, "EQto"],
                [true, 3]
            ],
            [
                1,
                [local_row(
                    0,
                    attribute(
                        "a",
                        json!("now+90"),
                        0,
                        json!("msg"),
                        json!("tx-1"),
                        json!(null),
                        json!(60)
                    )
                )],
                [[
                    1,
                    attribute(
                        "a",
                        json!("now+90"),
                        0,
                        json!("msg"),
                        json!("tx-1"),
                        json!(null),
                        json!(60)
                    )
                ]]
            ],
            created("c"),
            [false, "msg", ["tx-3", false], [true, 3]],
            created("d"),
            "sendFailed",
            "generic",
            [
                3,
                [
                    local_row(
                        3,
                        attribute(
                            "d",
                            json!(2_000_000_090_i64),
                            0,
                            json!(null),
                            json!(null),
                            json!(null),
                            json!(null)
                        )
                    ),
                    local_row(2, accepted("c", 0)),
                    local_row(
                        0,
                        attribute(
                            "a",
                            json!("now+90"),
                            0,
                            json!("msg"),
                            json!("tx-1"),
                            json!(null),
                            json!(60)
                        )
                    )
                ],
                [
                    [
                        1,
                        attribute(
                            "a",
                            json!("now+90"),
                            0,
                            json!("msg"),
                            json!("tx-1"),
                            json!(null),
                            json!(60)
                        )
                    ],
                    [1, accepted("c", 0)],
                    [
                        1,
                        attribute(
                            "d",
                            json!(2_000_000_090_i64),
                            0,
                            json!(null),
                            json!(null),
                            json!(null),
                            json!(null)
                        )
                    ]
                ]
            ]
        ]),
        json!([
            gasless_request,
            request(0, None, Some(SERVICE_PEER), 22),
            request(0, None, Some(SERVICE_PEER), 23),
            request(0, None, Some(SERVICE_PEER), 24),
            request(0, None, Some(SERVICE_PEER), 25)
        ]),
    );
}
