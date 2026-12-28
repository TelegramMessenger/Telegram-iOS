use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const CHANNEL: [i64; 2] = [2, 70];
const GROUP: [i64; 2] = [2, 80];
const BROADCAST: &str = "stats.getBroadcastStats";
const MEGAGROUP: &str = "stats.getMegagroupStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const REVENUE: &str = "payments.getStarsRevenueStats";
const PASSWORD: &str = "account.getPassword";
const TMP: &str = "account.getTmpPassword";
const WITHDRAW: &str = "payments.getStarsRevenueWithdrawalUrl";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn pending(token: &str) -> Bytes {
    [words(&[0x4a27eb2d]), text(token)].concat()
}

fn loaded(data: &str) -> Bytes {
    [words(&[0x8ea464b6, 0, 0x7d748d04]), text(data)].concat()
}

fn broadcast(changed: usize) -> Bytes {
    let pick = |index: usize, value: u32| value + u32::from(changed == index);
    let mut data = words(&[0x396ca5fc, 0xb637edaf, pick(1, 100), 350]);
    for i in 0..7 {
        data.extend(words(&[0xcb43acde]));
        data.extend(double(f64::from(pick(2 + i, 10))));
        data.extend(double(5.0));
    }
    data.extend(words(&[0xcbce2fe0]));
    data.extend(double(f64::from(pick(9, 17))));
    data.extend(double(25.0));
    for i in 0..12 {
        data.extend(pending(if changed == 10 + i { "other" } else { "graph" }));
    }
    data.extend(vector(&[words(&[0xe7058e7f, pick(22, 41), 501, 17, 23])]));
    data
}

fn megagroup(first: u32) -> Bytes {
    let mut data = words(&[0xef7ff916, 0xb637edaf, first, 919]);
    for _ in 0..4 {
        data.extend(words(&[0xcb43acde]));
        data.extend(double(1.0));
        data.extend(double(2.0));
    }
    for _ in 0..8 {
        data.extend(pending("members"));
    }
    for _ in 0..4 {
        data.extend(vector(&[]));
    }
    data
}

fn channel(peer: [i64; 2], dc: Option<u32>, group: bool) -> Value {
    json!(["channel", {"peer": peer, "hash": peer[1] + 2000, "dc": dc, "group": group}])
}

fn input_channel(id: u32) -> Bytes {
    words(&[0xf35aec28, id, 0, id + 2000, 0])
}

fn channel_peer(id: u32) -> Bytes {
    words(&[0x27bcbbfc, id, 0, id + 2000, 0])
}

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-story_stats_edges", &[json!({"actions": actions})]).remove(0)
}

fn check(actions: Vec<Value>, trace: Value, requests: Value) {
    let mut actions = actions;
    for method in requests.as_object().unwrap().keys() {
        actions.push(json!(["requests", method]));
    }
    assert_eq!(run(actions), json!({"trace": trace, "requests": requests}));
}

#[test]
fn channel_statistics_equality_ignores_only_reaction_and_per_story_counters() {
    let variants: Vec<_> = (0..=22).map(broadcast).collect();
    let mut expected = vec![false; 23];
    for unchanged in [0, 5, 6, 7, 8] {
        expected[unchanged] = true;
    }
    check(
        vec![json!(["compare", broadcast(0), variants])],
        json!([expected]),
        json!({}),
    );
}

#[test]
fn channel_and_group_statistics_need_the_right_channel_kind_and_follow_the_stats_datacenter() {
    let empty = r#"{"columns":[[1]]}"#;
    let load = |token: &str, x: Option<i64>| {
        let mut data = words(&[0x621d5fa0, x.is_some() as u32]);
        data.extend(text(token));
        if let Some(x) = x {
            data.extend(long(x));
        }
        data
    };
    check(
        vec![
            channel(CHANNEL, Some(4), false),
            channel(GROUP, Some(2), true),
            json!(["enqueue", BROADCAST, ["FIXTURE_RETRY", broadcast(0)]]),
            json!(["channelStats", CHANNEL]),
            json!(["channelLoaded"]),
            json!([
                "enqueue",
                GRAPH,
                [loaded(empty), loaded(empty), "FIXTURE_GONE"]
            ]),
            json!(["channelDetail", "deep", 5]),
            channel(CHANNEL, Some(2), false),
            json!(["channelDetail", "near", 6]),
            json!(["channelDetail", "gone", 7]),
            json!(["uncache", CHANNEL]),
            json!(["detailOutcome", "none", 8]),
            json!(["growth"]),
            json!(["drain"]),
            json!(["channelCurrent"]),
            json!(["channelStats", GROUP]),
            json!(["channelStats", [2, 404]]),
            json!(["groupStats", CHANNEL]),
            json!(["groupStats", [2, 404]]),
            json!(["drain"]),
            json!(["groupCurrent"]),
            json!(["enqueue", MEGAGROUP, ["FIXTURE_RETRY", megagroup(7)]]),
            json!(["groupStats", GROUP]),
            json!(["groupLoaded"]),
        ],
        json!([
            [["onDemand", "graph"], 100],
            ["loaded", null, empty],
            ["loaded", null, empty],
            null,
            [],
            [["onDemand", "graph"], 100],
            [],
            [["onDemand", "members"], 7]
        ]),
        json!({
            (BROADCAST): [
                ([words(&[0xab42441a, 0]), input_channel(70)].concat()),
                ([words(&[0xab42441a, 0]), input_channel(70)].concat())
            ],
            (GRAPH): [load("deep", Some(5)), load("near", Some(6)), load("gone", Some(7))],
            (MEGAGROUP): [
                ([words(&[0xdcdf8607, 0]), input_channel(80)].concat()),
                ([words(&[0xdcdf8607, 0]), input_channel(80)].concat())
            ]
        }),
    );
}

fn stars(value: i64, nanos: u32) -> Bytes {
    [words(&[0xbbb6b4a3]), long(value), words(&[nanos])].concat()
}

fn status(flags: u32, current: Bytes, available: Bytes, total: Bytes) -> Bytes {
    let mut data = [words(&[0xfebe5491, flags]), current, available, total].concat();
    if flags & 2 != 0 {
        data.extend(words(&[1234]));
    }
    data
}

fn revenue(value: i64) -> Bytes {
    let mut data = words(&[0x6c207376, 0]);
    data.extend(pending("income"));
    data.extend(status(
        3,
        stars(value, 1),
        stars(value + 1, 2),
        stars(value + 2, 3),
    ));
    data.extend(double(0.5));
    data
}

#[test]
fn cached_legacy_balances_are_read_as_stars_and_live_answers_replace_them() {
    let legacy = json!([
        null,
        "empty",
        [31, 1, 0],
        [32, 2, 0],
        [33, 3, 0],
        true,
        99,
        0.25
    ]);
    let live = json!([
        null,
        ["onDemand", "income"],
        [81, 1, 0],
        [82, 2, 0],
        [83, 3, 0],
        true,
        1234,
        0.5
    ]);
    let request = |flags: u32| [words(&[0xd91ffad6, flags]), channel_peer(70)].concat();
    let output = run(vec![
        channel(CHANNEL, Some(2), false),
        json!(["legacy", CHANNEL, false, [31, 32, 33, true, 99, 0.25]]),
        json!(["revenue", CHANNEL, false]),
        json!(["revenueLoaded"]),
        json!(["waitRequests", REVENUE, 1]),
        json!(["enqueue", GRAPH, [loaded(r#"{"columns":[[1]]}"#)]]),
        json!([
            "revenueDetail",
            [
                null,
                "income",
                [[1, 0, 0], [1, 0, 0], [1, 0, 0], true, null],
                0.0
            ],
            3
        ]),
        json!(["revenueEmptyDetail"]),
        json!(["hold", REVENUE, revenue(81)]),
        json!(["revenue", CHANNEL, false]),
        json!(["revenueLoaded"]),
        json!(["waitRequests", REVENUE, 2]),
        json!(["release"]),
        json!(["revenueLeft", "empty"]),
        json!(["revenue", [2, 404], true]),
        json!(["drain"]),
        json!(["revenueCurrent"]),
        json!(["requests", REVENUE]),
    ]);
    assert_eq!(
        output["trace"],
        json!([
            legacy,
            ["loaded", null, r#"{"columns":[[1]]}"#],
            null,
            legacy,
            live,
            null
        ])
    );
    assert_eq!(output["requests"][REVENUE], json!([request(0), request(0)]));
}

#[test]
fn revenue_equality_checks_each_amount_flag_graph_and_rate() {
    let amounts = |a: i64, b: i64, c: i64, enabled: bool, next: Value| {
        json!([[a, 0, 0], [b, 0, 0], [c, 0, 0], enabled, next])
    };
    let base = amounts(1, 2, 3, true, json!(5));
    let stats = |hours: Value, graph: &str, balances: &Value, rate: f64| {
        json!([hours, graph, balances, rate])
    };
    check(
        vec![
            json!([
                "balanceEquality",
                base,
                [
                    base,
                    amounts(9, 2, 3, true, json!(5)),
                    amounts(1, 9, 3, true, json!(5)),
                    amounts(1, 2, 9, true, json!(5)),
                    amounts(1, 2, 3, false, json!(5)),
                    amounts(1, 2, 3, true, json!(null))
                ]
            ]),
            json!([
                "revenueEquality",
                stats(json!("h"), "g", &base, 1.0),
                [
                    stats(json!("h"), "g", &base, 1.0),
                    stats(json!(null), "g", &base, 1.0),
                    stats(json!("h"), "other", &base, 1.0),
                    stats(json!("h"), "g", &amounts(9, 2, 3, true, json!(5)), 1.0),
                    stats(json!("h"), "g", &base, 2.0)
                ]
            ]),
        ],
        json!([
            [true, false, false, false, false, false],
            [true, false, false, false, false]
        ]),
        json!({}),
    );
}

#[test]
fn wallet_withdrawal_errors_map_server_codes_and_unknown_outcomes() {
    let cases: Vec<(i32, &str, bool, &str)> = vec![
        (400, "API_WITHDRAWAL_FEATURE_DISABLED", false, "unavailable"),
        (400, "FEATURE_DISABLED", true, "unavailable"),
        (400, "PEER_ID_INVALID", true, "unavailable"),
        (400, "STARS_REVENUE_ONLY_TON", true, "unavailable"),
        (400, "WALLET_UNAVAILABLE", true, "walletUnavailable"),
        (400, "WALLET_CREATING", true, "walletCreating"),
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
        (420, "FLOOD_WAIT_9", true, "limitExceeded"),
        (
            400,
            "PASSWORD_TOO_FRESH_60",
            false,
            "twoStepAuthTooFresh(60)",
        ),
        (400, "PASSWORD_TOO_FRESH_0", false, "generic"),
        (
            400,
            "SESSION_TOO_FRESH_61",
            false,
            "authSessionTooFresh(61)",
        ),
        (400, "SESSION_TOO_FRESH_x", false, "generic"),
        (500, "INTERNAL", true, "outcomeUnknown"),
        (-503, "Timeout", true, "outcomeUnknown"),
        (500, "INTERNAL", false, "generic"),
        (400, "OTHER", true, "generic"),
    ];
    let inputs: Vec<_> = cases.iter().map(|c| json!([c.0, c.1, c.2])).collect();
    let expected: Vec<_> = cases.iter().map(|c| c.3).collect();
    check(
        vec![json!(["tonErrors", inputs])],
        json!([expected]),
        json!({}),
    );
}

fn password(has_password: bool) -> Bytes {
    let mut data = words(&[0x957b50fb, if has_password { 4 } else { 0 }]);
    if has_password {
        data.extend(words(&[0xd45ab096]));
        data.extend(text("srp"));
        data.extend(long(5));
    }
    data.extend(words(&[0xd45ab096, 0x004a8537]));
    data.extend(text("random"));
    data
}

#[test]
fn withdrawals_stop_before_submission_without_a_usable_password_derivation() {
    check(
        vec![
            channel(CHANNEL, Some(2), false),
            json!([
                "enqueue",
                PASSWORD,
                [
                    "PASSWORD_HASH_INVALID",
                    password(false),
                    "FLOOD_WAIT_3",
                    "FIXTURE_DOWN",
                    password(false)
                ]
            ]),
            json!(["walletWithdraw", "", null]),
            json!(["walletWithdraw", "secret", 0]),
            json!(["walletWithdraw", "secret", 5]),
            json!(["walletWithdraw", "secret", null]),
            json!(["withdrawUrl", true, CHANNEL, null, ""]),
            json!(["withdrawUrl", true, [2, 404], null, "secret"]),
            json!(["withdrawUrl", true, CHANNEL, null, "secret"]),
            json!(["withdrawUrl", false, CHANNEL, 10, "secret"]),
            json!(["withdrawUrl", false, CHANNEL, 10, "secret"]),
            json!([
                "enqueue",
                WITHDRAW,
                [
                    "PASSWORD_HASH_INVALID",
                    "PASSWORD_MISSING",
                    "PASSWORD_TOO_FRESH_7",
                    "SESSION_TOO_FRESH_8",
                    "PASSWORD_TOO_FRESH_x",
                    "FIXTURE_DOWN"
                ]
            ]),
            json!(["availability"]),
            json!(["availability"]),
            json!(["availability"]),
            json!(["availability"]),
            json!(["availability"]),
            json!(["availability"]),
        ],
        json!([
            "invalidPassword",
            "amountTooSmall",
            "invalidPassword",
            "twoStepAuthMissing",
            "invalidPassword",
            "generic",
            "limitExceeded",
            "generic",
            "twoStepAuthMissing",
            "requestPassword",
            "twoStepAuthMissing",
            "twoStepAuthTooFresh(7)",
            "authSessionTooFresh(8)",
            "generic",
            "generic"
        ]),
        json!({
            (PASSWORD): vec![words(&[0x548a30f5]); 5],
            (TMP): [],
            (WITHDRAW): vec![words(&[0x2433dc92, 0, 0x7f3b18ea, 0x9880f658]); 6]
        }),
    );
}
