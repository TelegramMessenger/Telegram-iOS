use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CREATE: &str = "wallet.tonConnectCreateSession";
const REGISTER: &str = "wallet.tonConnectRegisterKey";
const CONNECT: &str = "wallet.tonConnectSubmitConnectResult";
const PENDING: &str = "wallet.tonConnectGetPending";
const CLAIM: &str = "wallet.tonConnectClaimRequest";
const RESPOND: &str = "wallet.tonConnectSubmitResponse";
const EVENT: &str = "wallet.tonConnectNextEventId";
const CLOSE: &str = "wallet.tonConnectCloseSession";
const SESSIONS: &str = "wallet.tonConnectGetSessions";
const SERVICE: i64 = 777000;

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
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn rpc(code: i32, message: &str) -> Value {
    json!({"code":code,"text":message})
}
fn failed(code: i32, message: &str) -> Value {
    json!({"error":format!("rpc(code: {code}, description: \"{message}\")")})
}
fn error(name: &str) -> Value {
    json!({ "error": name })
}
fn call(method: u32, session: i64) -> Bytes {
    [words(&[method]), long(session)].concat()
}
fn web(mime: &str, size: u32) -> Bytes {
    [
        words(&[0x1c570ed1]),
        text("https://d.example/i"),
        long(33),
        words(&[size]),
        text(mime),
        vector(&[]),
    ]
    .concat()
}
fn manifest(icon: Option<Bytes>) -> Bytes {
    [
        words(&[0x12229264, icon.is_some() as u32]),
        text("https://d.example"),
        text("Dapp"),
        icon.unwrap_or_default(),
    ]
    .concat()
}
fn session(
    flags: u32,
    id: i64,
    client: Option<&str>,
    manifest: Option<Bytes>,
    failure: Option<u32>,
) -> Bytes {
    let flags = flags
        | (client.is_some() as u32) << 3
        | (manifest.is_some() as u32) << 4
        | (failure.is_some() as u32) << 5;
    [
        words(&[0x126556c6, flags]),
        long(id),
        text("dapp"),
        client.map(text).unwrap_or_default(),
        blob(&[4, 5]),
        manifest.unwrap_or_default(),
        failure.map(|x| words(&[x])).unwrap_or_default(),
        words(&[99]),
    ]
    .concat()
}
fn bare_snapshot(flags: u32, id: i64, states: [bool; 4]) -> Value {
    json!([flags, id, "dapp", null, [4, 5], null, null, 99, states])
}
fn check(cases: Vec<(Value, Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (replies, actions, trace, requests, sizes) in cases {
        let measured: Vec<_> = sizes.as_object().unwrap().keys().collect();
        inputs.push(json!({"replies":replies,"actions":actions,"measured":measured}));
        expected.push(json!({"trace":trace,"requests":requests,"sizes":sizes}));
    }
    assert_eq!(
        crate::common::batch("linked-wallet_tonconnect", &inputs),
        expected
    );
}

#[test]
fn sessions_decode_state_flags_manifest_and_only_bounded_image_icons() {
    let icons = [
        Some(web("image/png", 100)),
        Some(web("IMAGE/SVG", 2 * 1024 * 1024)),
        Some(web("image/png", 2 * 1024 * 1024 + 1)),
        Some(web("image/png", 0)),
        Some(web("text/html", 5)),
        Some(
            [
                words(&[0xf9c8bcc6]),
                text("https://d.example/n"),
                words(&[5]),
                text("image/png"),
                vector(&[]),
            ]
            .concat(),
        ),
        None,
    ];
    let full: Vec<_> = icons
        .into_iter()
        .enumerate()
        .map(|(n, icon)| session(0, n as i64, Some("client"), Some(manifest(icon)), Some(6)))
        .collect();
    let states = [
        session(1, 11, None, None, None),
        session(2, 12, None, None, None),
        session(4, 13, None, None, None),
    ];
    let listed = |items: &[Bytes]| [words(&[0x0e1f6896]), vector(items)].concat();
    let row = |id: i64, icon: Value| {
        json!([
            56,
            id,
            "dapp",
            "client",
            [4, 5],
            ["https://d.example", "Dapp", icon],
            6,
            99,
            [false, false, false, true]
        ])
    };
    check(vec![(
        json!({(SESSIONS):[listed(&full), listed(&states), rpc(400, "TONCONNECT_BAD_REQUEST_ID"), rpc(400, "BAD_REQUEST_ID"), rpc(420, "FLOOD_WAIT_3")]}),
        json!(vec![json!({"op":"sessions"}); 5]),
        json!([
            [
                row(0, json!(["https://d.example/i", 33, 100, "image/png"])),
                row(1, json!(["https://d.example/i", 33, 2097152, "IMAGE/SVG"])),
                row(2, json!(null)),
                row(3, json!(null)),
                row(4, json!(null)),
                row(5, json!(null)),
                row(6, json!(null))
            ],
            [
                bare_snapshot(1, 11, [true, false, false, false]),
                bare_snapshot(2, 12, [false, true, false, false]),
                bare_snapshot(4, 13, [false, false, true, false])
            ],
            error("badRequestId"),
            error("badRequestId"),
            failed(420, "FLOOD_WAIT_3")
        ]),
        json!({(SESSIONS):vec![words(&[0xa7ffb56e]); 5]}),
        json!({}),
    )]);
}

#[test]
fn handshake_requests_carry_every_optional_field() {
    let request = |flags: u32, msg: u32, topic: Option<&str>, trace: Option<&str>| {
        [
            words(&[0xa15f8513, flags]),
            long(21),
            words(&[msg]),
            blob(&[8]),
            words(&[500]),
            topic.map(text).unwrap_or_default(),
            trace.map(text).unwrap_or_default(),
        ]
        .concat()
    };
    let pending = |requests: &[Bytes]| {
        [
            words(&[0x85c0f124]),
            session(1, 21, None, None, None),
            vector(requests),
        ]
        .concat()
    };
    let challenge = [words(&[0x4bc89693]), blob(&[1, 2, 3]), long(44)].concat();
    let next = [words(&[0x582464e3]), long(45)].concat();
    check(vec![(
        json!({
            (CREATE):[session(1, 21, None, None, None), rpc(400, "MANIFEST_INVALID")],
            (REGISTER):[challenge, rpc(400, "CLIENT_INVALID")],
            (PENDING):[pending(&[request(3, 7, Some("sign"), Some("tr")), request(0, 8, None, None)]), pending(&[]), rpc(400, "SESSION_INVALID")],
            (EVENT):[next, rpc(500, "INTERNAL")],
            (SESSIONS):[]
        }),
        json!([
            {"op":"create","dapp":"dapp","url":"https://d.example"},
            {"op":"create","dapp":"d","url":"u"},
            {"op":"register","session":21,"client":"c1"},
            {"op":"register","session":22,"client":"c2"},
            {"op":"pending","dapp":"dapp"},
            {"op":"pending","session":21},
            {"op":"pending","session":22},
            {"op":"event","session":21},
            {"op":"event","session":21}
        ]),
        json!([
            bare_snapshot(1, 21, [true, false, false, false]),
            failed(400, "MANIFEST_INVALID"),
            [[1, 2, 3], 44],
            failed(400, "CLIENT_INVALID"),
            [
                bare_snapshot(1, 21, [true, false, false, false]),
                [
                    [3, 21, 7, [8], 500, "sign", "tr"],
                    [0, 21, 8, [8], 500, null, null]
                ]
            ],
            [bare_snapshot(1, 21, [true, false, false, false]), []],
            failed(400, "SESSION_INVALID"),
            45,
            failed(500, "INTERNAL")
        ]),
        json!({
            (CREATE):[
                ([words(&[0xcc931046]), text("dapp"), text("https://d.example")].concat()),
                ([words(&[0xcc931046]), text("d"), text("u")].concat())
            ],
            (REGISTER):[
                ([call(0x338bcf1c, 21), text("c1")].concat()),
                ([call(0x338bcf1c, 22), text("c2")].concat())
            ],
            (PENDING):[
                ([words(&[0x11aee065, 1]), text("dapp")].concat()),
                ([words(&[0x11aee065, 2]), long(21)].concat()),
                ([words(&[0x11aee065, 2]), long(22)].concat())
            ],
            (EVENT):vec![call(0x775d7244, 21); 2],
            (SESSIONS):[]
        }),
        json!({}),
    )]);
}

#[test]
fn submissions_encode_flags_and_report_both_boolean_results() {
    check(vec![(
        json!({
            (CONNECT):[yes(), no(), rpc(400, "CHALLENGE_INVALID")],
            (CLAIM):[yes(), no(), rpc(400, "BAD_REQUEST_ID")],
            (RESPOND):[yes(), no(), rpc(400, "EXPIRED")],
            (CLOSE):[yes(), no(), rpc(400, "CLOSED")]
        }),
        json!([
            {"op":"connect","session":1,"answer":[1],"body":[2]},
            {"op":"connect","session":2,"answer":[3],"body":[4],"error":true,"trace":"tr"},
            {"op":"connect","session":3,"answer":[],"body":[],"error":false},
            {"op":"claim","session":4,"message":9,"request":"a"},
            {"op":"claim","session":5,"message":10,"request":" ~","answer":[5],"declined":true},
            {"op":"claim","session":6,"message":11,"request":"id"},
            {"op":"respond","session":7,"message":12,"body":[6]},
            {"op":"respond","session":8,"message":13,"body":[7],"trace":"x"},
            {"op":"respond","session":9,"message":14,"body":[]},
            {"op":"close","session":10},
            {"op":"close","session":11,"body":[8]},
            {"op":"close","session":12}
        ]),
        json!([
            true,
            false,
            failed(400, "CHALLENGE_INVALID"),
            true,
            false,
            error("badRequestId"),
            true,
            false,
            failed(400, "EXPIRED"),
            true,
            false,
            failed(400, "CLOSED")
        ]),
        json!({
            (CONNECT):[
                ([words(&[0xc2c00779, 0]), long(1), blob(&[1]), blob(&[2])].concat()),
                ([words(&[0xc2c00779, 3]), long(2), blob(&[3]), blob(&[4]), text("tr")].concat()),
                ([words(&[0xc2c00779, 0]), long(3), blob(&[]), blob(&[])].concat())
            ],
            (CLAIM):[
                ([words(&[0x66b57b41, 0]), long(4), words(&[9]), text("a")].concat()),
                ([words(&[0x66b57b41, 3]), long(5), words(&[10]), text(" ~"), blob(&[5])].concat()),
                ([words(&[0x66b57b41, 0]), long(6), words(&[11]), text("id")].concat())
            ],
            (RESPOND):[
                ([words(&[0xfac67d3c, 0]), long(7), words(&[12]), blob(&[6])].concat()),
                ([words(&[0xfac67d3c, 1]), long(8), words(&[13]), blob(&[7]), text("x")].concat()),
                ([words(&[0xfac67d3c, 0]), long(9), words(&[14]), blob(&[])].concat())
            ],
            (CLOSE):[
                ([words(&[0xd63f61ce, 0]), long(10)].concat()),
                ([words(&[0xd63f61ce, 1]), long(11), blob(&[8])].concat()),
                ([words(&[0xd63f61ce, 0]), long(12)].concat())
            ]
        }),
        json!({}),
    )]);
}

#[test]
fn oversized_payloads_and_bad_request_ids_never_reach_the_server() {
    const LIMIT: u32 = 1_048_576;
    let long_id = "a".repeat(101);
    let longest = "a".repeat(100);
    check(vec![(
        json!({(CONNECT):[yes()],(CLAIM):[yes()],(RESPOND):[yes()],(CLOSE):[yes()]}),
        json!([
            {"op":"connect","session":1,"answer":[],"bodyCount":LIMIT + 1},
            {"op":"connect","session":1,"answer":[],"body":[],"error":false,"traceCount":101},
            {"op":"connect","session":1,"answer":[],"bodyCount":LIMIT,"error":false,"traceCount":100},
            {"op":"claim","session":1,"message":1,"request":""},
            {"op":"claim","session":1,"message":1,"request":long_id},
            {"op":"claim","session":1,"message":1,"request":"a\n"},
            {"op":"claim","session":1,"message":1,"request":"é"},
            {"op":"claim","session":1,"message":1,"request":longest},
            {"op":"respond","session":1,"message":1,"bodyCount":LIMIT + 1},
            {"op":"respond","session":1,"message":1,"body":[],"traceCount":101},
            {"op":"respond","session":1,"message":1,"bodyCount":LIMIT,"traceCount":100},
            {"op":"close","session":1,"bodyCount":LIMIT + 1},
            {"op":"close","session":1,"bodyCount":LIMIT}
        ]),
        json!([
            error("invalidPayload"),
            error("invalidPayload"),
            true,
            error("badRequestId"),
            error("badRequestId"),
            error("badRequestId"),
            error("badRequestId"),
            true,
            error("invalidPayload"),
            error("invalidPayload"),
            true,
            error("invalidPayload"),
            true
        ]),
        json!({(CLAIM):[([words(&[0x66b57b41, 0]), long(1), words(&[1]), text(&longest)].concat())]}),
        json!({(CONNECT):[1_048_704],(RESPOND):[1_048_704],(CLOSE):[1_048_596]}),
    )]);
}

#[test]
fn replayed_service_messages_surface_as_request_events() {
    let request = |flags: i32, session: i64| json!({"kind":"request","flags":flags,"session":session,"expires":50,"topic":"t","trace":"r","dapp":"D"});
    let message = |peer: i64,
                   author: Value,
                   namespace: i32,
                   incoming: bool,
                   id: i32,
                   media: Value| {
        json!({"peer":peer,"author":author,"namespace":namespace,"incoming":incoming,"id":id,"media":media})
    };
    let good = |id: i32, media: Value| message(SERVICE, json!(SERVICE), 0, true, id, media);
    let collect =
        |kind: &str, messages: Value| json!({"op":"collect","kind":kind,"messages":messages});
    let event = |id: i32, flags: i32, session: i64, accepted: bool, declined: bool| {
        json!([
            "request", SERVICE, 0, id, id, flags, session, 50, "t", "r", "D", accepted, declined
        ])
    };
    check(vec![(
        json!({}),
        json!([
            collect("add", json!([
                good(1, json!([{"kind":"other"}, request(4, 7), request(8, 8)])),
                message(SERVICE, json!(SERVICE), 1, true, 2, json!([request(0, 1)])),
                message(5, json!(SERVICE), 0, true, 3, json!([request(0, 1)])),
                message(SERVICE, json!(5), 0, true, 4, json!([request(0, 1)])),
                message(SERVICE, json!(null), 0, true, 5, json!([request(0, 1)])),
                message(SERVICE, json!(SERVICE), 0, false, 6, json!([request(0, 1)])),
                good(7, json!([{"kind":"other"}])),
                good(8, json!([request(8, 9)]))
            ])),
            collect("edit", json!([good(9, json!([request(12, 10)]))])),
            {"op":"collect","kind":"disconnect","messages":[],"ids":[3, 4]},
            collect("other", json!([good(10, json!([request(0, 1)]))]))
        ]),
        json!([
            [event(1, 4, 7, true, false), event(8, 8, 9, false, true)],
            [event(9, 12, 10, true, true)],
            [["disconnect", [3, 4]]],
            []
        ]),
        json!({}),
        json!({}),
    )]);
}
