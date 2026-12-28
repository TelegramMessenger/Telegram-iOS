use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SUGGESTED: &str = "payments.getSuggestedStarRefBots";
const PROGRAM: &str = "bots.updateStarRefProgram";
const ALLOW: &str = "bots.allowSendMessage";
const MAIN: &str = "messages.requestMainWebView";
const DIFFERENCE: &str = "updates.getDifference";
const VECTOR: u32 = 0x1cb5c415;
const WEB: &str = "messages.requestWebView";
const ALIVE: &str = "messages.prolongWebView";
const GET: &str = "payments.getConnectedStarRefBots";
const CONNECT: &str = "payments.connectStarRefBot";
const EDIT: &str = "payments.editConnectedStarRefBot";
const PAUSE: &str = "account.toggleConnectedBotPaused";
const DISABLE: &str = "account.disablePeerConnectedBot";
const MONOFORUM: i64 = (2 << 32) + 23;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}
fn vector(items: &[Bytes]) -> Bytes {
    let mut result = words(&[VECTOR, items.len() as u32]);
    result.extend(items.iter().flatten());
    result
}
fn user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn monoforum() -> Bytes {
    [words(&[0x27bcbbfc]), long(23), long(2023)].concat()
}
fn response(url: &str, query: i64) -> Bytes {
    [words(&[0x4d22ff98, 1]), long(query), text(url)].concat()
}
fn request(flags: u32, to: Bytes, reply: Bytes) -> Bytes {
    [
        words(&[0x269dc2c1, flags]),
        to,
        user(11),
        text(super::reference_platform()),
        reply,
    ]
    .concat()
}
fn reply(flags: u32, message: u32, rest: Bytes) -> Bytes {
    [words(&[0x75c1ad70, flags, message]), rest].concat()
}
fn connection(bot: i64, url: &str) -> Bytes {
    [
        words(&[0x19a13f71, 0]),
        text(url),
        words(&[12345]),
        long(bot),
        words(&[185]),
        long(7),
        long(9),
    ]
    .concat()
}
fn connections(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x98d5ea1d, rows.len() as u32]),
        vector(rows),
        vector(&[]),
    ]
    .concat()
}
fn run(users: &[i64], replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"users": users, "replies": replies, "actions": actions});
    crate::common::batch("linked-msgmore_web_view", &[input]).remove(0)
}

#[test]
fn web_view_reply_targets_follow_the_thread_kind_and_keep_alive_sends_nothing_at_once() {
    let spec = |to: i64, message: Value, thread: Value| json!({"peer": to, "bot": 11, "reply": message, "thread": thread});
    let actual = run(
        &[11, 12, 13],
        json!({
            (WEB): [
                response("a", 101),
                response("b", 102),
                response("c", 103),
                response("d", 104),
                response("e", 105),
            ],
            (ALIVE): [],
        }),
        json!([
            ["channel", MONOFORUM, true],
            [
                "keepAlive",
                [
                    spec(12, json!(77), json!(5)),
                    spec(12, json!(78), json!(null)),
                    spec(MONOFORUM, json!(79), json!(13)),
                    spec(MONOFORUM, json!(80), json!(99)),
                    spec(MONOFORUM, json!(null), json!(13)),
                ]
            ],
        ]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [["open", "open", "open", "open", "open"]],
            "requests": {
                (WEB): [
                    request(1, peer(12), reply(1, 77, words(&[5]))),
                    request(1, peer(12), reply(0, 78, vec![])),
                    request(1, monoforum(), reply(32, 79, peer(13))),
                    request(1, monoforum(), reply(0, 80, vec![])),
                    request(0, monoforum(), vec![]),
                ],
                (ALIVE): [],
            },
        })
    );
}

#[test]
fn an_open_affiliate_list_takes_new_connections_and_hides_removed_links() {
    let actual = run(
        &[11, 12, 13],
        json!({
            (GET): [connections(&[connection(11, "first")])],
            (CONNECT): [
                connections(&[connection(13, "elsewhere")]),
                connections(&[connection(13, "second")]),
            ],
            (EDIT): ["BOT_INVALID", connections(&[])],
        }),
        json!([
            ["open", 12],
            ["items", 1],
            ["connect", 11, 13],
            ["connect", 12, 13],
            ["items", 2],
            ["remove", "first", 1],
            ["items", 1],
            ["remove", "second", 2],
            ["items", 0],
            ["open", 99],
            ["remove", "first", 1],
            ["items", 0],
        ]),
    );
    let edit = |url: &str| [words(&[0xe4fca4a3, 1]), peer(12), text(url)].concat();
    let connect = |to: i64| [words(&[0x7ed5348a]), peer(to), user(13)].concat();
    assert_eq!(
        actual,
        json!({
            "trace": [
                [1, 1, false, true],
                [[11, "first"]],
                true,
                true,
                [[13, "second"], [11, "first"]],
                [[13, "second"]],
                [],
                [0, 0, true, true],
                [],
            ],
            "requests": {
                (GET): [([words(&[0x5869a553, 0]), peer(12), words(&[100])].concat())],
                (CONNECT): [connect(11), connect(12)],
                (EDIT): [edit("first"), edit("second")],
            },
        })
    );
}

#[test]
fn bot_storage_is_limited_to_five_mebibytes_of_values_and_keys_can_be_removed() {
    let limit = 5 * 1024 * 1024;
    let actual = run(
        &[],
        json!({}),
        json!([
            ["uuid"],
            ["stored", 11],
            ["store", 11, "a", 3],
            ["store", 11, "b", limit - 2],
            ["stored", 11],
            ["store", 11, "b", limit - 3],
            ["stored", 11],
            ["store", 11, "b", null],
            ["store", 11, "absent", null],
            ["stored", 11],
            ["clear", 11],
            ["stored", 11],
            ["stored", 12],
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            [true, true, true],
            null,
            true,
            false,
            [["a", 3]],
            true,
            [["a", 3], ["b", limit - 3]],
            true,
            true,
            [["a", 3]],
            true,
            [],
            null,
        ])
    );
}

#[test]
fn biometric_state_persists_and_only_decodable_bot_entries_are_listed() {
    let actual = run(
        &[],
        json!({}),
        json!([
            ["biometricsNew"],
            ["biometricBots"],
            ["biometrics", 31],
            ["biometrics", 31],
            ["biometricsJunk", 32],
            ["biometricBots"],
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            [32, false, false, true, true],
            [],
            [[9], true, false, null],
            [[9], true, true, [[1, 2], [3]]],
            [31],
        ])
    );
}

#[test]
fn managing_bot_actions_without_stored_settings_still_reach_the_server() {
    let yes = words(&[0x997275b5]);
    let actual = run(
        &[11, 12],
        json!({(PAUSE): [yes.clone()], (DISABLE): [yes]}),
        json!([
            ["cache", 12],
            ["cache", null],
            ["toggle", 12],
            ["removeBot", 12],
            ["cached", 12],
            ["cached", null],
            ["cached", 11],
        ]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [true, true, [true, true], [true, true], null],
            "requests": {
                (PAUSE): [([words(&[0x646e1097]), peer(12), words(&[0xbc799737])].concat())],
                (DISABLE): [([words(&[0x5e437ed9]), peer(12)].concat())],
            },
        })
    );
}

#[test]
fn commission_formatting_and_affiliate_row_equality() {
    let row = json!([11, "u", 1, 2, 3, 4, 5]);
    let mut connected = vec![json!([row, row])];
    for (index, value) in [
        (0, json!(13)),
        (1, json!("v")),
        (2, json!(2)),
        (3, json!(3)),
        (4, json!(null)),
        (5, json!(5)),
        (6, json!(6)),
    ] {
        let mut changed = row.clone();
        changed[index] = value;
        connected.push(json!([row, changed]));
    }
    let actual = run(
        &[11, 13],
        json!({}),
        json!([
            ["permille", [0, 5, 10, 185, 1000, -5]],
            ["connectedEqual", connected],
            [
                "programEqual",
                [[[11, 1], [11, 1]], [[11, 1], [13, 1]], [[11, 1], [11, 2]]]
            ],
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            [
                ["0", "0"],
                ["0.5", "0.5"],
                ["1", "1"],
                ["18.5", "18.5"],
                ["100", "100"],
                ["-0.5", "-0.5"],
            ],
            [true, false, false, false, false, false, false, false],
            [true, false, false],
        ])
    );
}

#[test]
fn affiliate_lists_ask_once_while_loading_and_never_after_the_last_page() {
    let empty = words(&[0x98d5ea1d, 0, VECTOR, 0, VECTOR, 0]);
    let none = words(&[0xb4d5d859, 0, 0, VECTOR, 0, VECTOR, 0]);
    let actual = run(
        &[10, 11],
        json!({(GET): [empty], (SUGGESTED): [none]}),
        json!([
            ["open", 10, true],
            ["loadMore"],
            ["openSuggested", 10],
            ["suggestedMore"],
            ["open", 999],
            ["loadMore"],
        ]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [[0, 0, true, true], [0, 0, true, true], [0, 0, true, true]],
            "requests": {
                (GET): [([words(&[0x5869a553, 0]), peer(10), words(&[100])].concat())],
                (SUGGESTED): [([words(&[0x0d6b48f7, 2]), peer(10), text(""), words(&[100])].concat())],
            },
        })
    );
}

#[test]
fn a_new_affiliate_program_is_dropped_when_the_bot_has_no_cached_data() {
    let program = [words(&[0xdd0c66f2, 0]), long(11), words(&[100])].concat();
    let actual = run(
        &[11],
        json!({(PROGRAM): [program]}),
        json!([["program", 11]]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [[true, true, true]],
            "requests": {(PROGRAM): [([words(&[0x778b5ab3, 0]), user(11), words(&[100])].concat())]},
        })
    );
}

#[test]
fn a_full_screen_result_is_reported_and_allowing_an_unknown_bot_never_ends() {
    let opened = [words(&[0x4d22ff98, 15]), long(7), text("u")].concat();
    let actual = run(
        &[11, 12],
        json!({(WEB): [opened], (ALLOW): []}),
        json!([["webView", 12, 11], ["allowMessages", 999]]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [[7, 7, "u"], false],
            "requests": {(WEB): [request(0, peer(12), vec![])], (ALLOW): []},
        })
    );
}

#[test]
fn a_sent_web_view_result_ends_the_keep_alive_and_a_failed_affiliate_page_ends_the_list() {
    let main = [words(&[0x4d22ff98, 3]), long(8), text("m")].concat();
    let actual = run(
        &[10, 11, 12],
        json!({
            (MAIN): [main],
            (GET): ["PEER_ID_INVALID"],
            (DIFFERENCE): [words(&[0x5d75a138, 1, 0])],
            (WEB): [response("w", 55)],
            (ALIVE): [],
        }),
        json!([["mainWebView", 12, 11], ["open", 10], ["dismiss", 12, 11]]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [[1, 8, "m"], [0, 0, true, true], true],
            "requests": {
                (MAIN): [([words(&[0xc9e01e7b, 0]), peer(12), user(11), text(super::reference_platform())].concat())],
                (GET): [([words(&[0x5869a553, 0]), peer(10), words(&[100])].concat())],
                (DIFFERENCE): [words(&[0x19c2f763, 1, 1, 10000, 1, 0])],
                (WEB): [request(0, peer(12), vec![])],
                (ALIVE): [],
            },
        })
    );
}

#[test]
fn a_minute_later_each_open_web_view_is_prolonged_and_a_refusal_ends_its_keep_alive() {
    let spec = |to: i64, message: Value, thread: Value| json!({"peer": to, "bot": 11, "reply": message, "thread": thread});
    let prolong = |flags: u32, to: Bytes, query: i64, reply: Bytes| {
        [
            words(&[0xb0d81a83, flags]),
            to,
            user(11),
            long(query),
            reply,
        ]
        .concat()
    };
    let yes = words(&[0x997275b5]);
    let threaded = prolong(1, peer(12), 101, reply(1, 77, words(&[5])));
    let direct = prolong(1, monoforum(), 102, reply(32, 79, peer(13)));
    let unresolved = prolong(1, monoforum(), 103, reply(1, 80, words(&[99])));
    let plain = prolong(0, peer(12), 104, vec![]);
    let actual = run(
        &[11, 12, 13],
        json!({
            (WEB): [
                response("a", 101),
                response("b", 102),
                response("c", 103),
                response("d", 104),
            ],
            (ALIVE): [],
        }),
        json!([
            ["channel", MONOFORUM, true],
            [
                "prolong",
                [
                    spec(12, json!(77), json!(5)),
                    spec(MONOFORUM, json!(79), json!(13)),
                    spec(MONOFORUM, json!(80), json!(99)),
                    spec(12, json!(null), json!(null)),
                ],
                [
                    [threaded.clone(), yes.clone()],
                    [direct.clone(), yes.clone()],
                    [unresolved.clone(), yes],
                    [plain.clone(), "QUERY_ID_INVALID"],
                ]
            ],
        ]),
    );
    assert_eq!(actual["trace"], json!([["open", "open", "open", "error"]]));
    let mut asked: Vec<Bytes> = serde_json::from_value(actual["requests"][ALIVE].clone()).unwrap();
    let mut expected = vec![threaded, direct, unresolved, plain];
    asked.sort();
    expected.sort();
    assert_eq!(asked, expected);
    assert_eq!(
        actual["requests"][WEB],
        json!([
            request(1, peer(12), reply(1, 77, words(&[5]))),
            request(1, monoforum(), reply(32, 79, peer(13))),
            request(1, monoforum(), reply(0, 80, vec![])),
            request(0, peer(12), vec![]),
        ])
    );
}
