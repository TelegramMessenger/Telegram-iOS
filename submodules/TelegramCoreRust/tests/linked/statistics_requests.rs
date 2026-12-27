use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHANNEL: i64 = 2_i64 << 32;
const BROADCAST: &str = "stats.getBroadcastStats";
const GROUP: &str = "stats.getMegagroupStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const REVENUE: &str = "payments.getStarsRevenueStats";
const WITHDRAW: &str = "payments.getStarsRevenueWithdrawalUrl";
const PASSWORD: &str = "account.getPassword";
const WALLET: &str = "payments.withdrawStarsRevenueToWallet";
const ADS: &str = "payments.getStarsRevenueAdsAccountUrl";
const DATA: &str = r#"{"columns":[["x",7200],["y",18]]}"#;
const HOURS: &str = r#"{"columns":[["hours",9]]}"#;
const INCOME: &str = r#"{"columns":[["income",7]]}"#;
const BROADCAST_TOKENS: [&str; 12] = [
    "growth",
    "followers",
    "mute",
    "top-hours",
    "interactions",
    "instant-pages",
    "views-by-source",
    "followers-by-source",
    "languages",
    "reactions-by-emotion",
    "stories",
    "story-reactions",
];
const GROUP_TOKENS: [&str; 8] = [
    "group-growth",
    "group-members",
    "group-source",
    "group-languages",
    "group-messages",
    "group-actions",
    "group-hours",
    "group-weekdays",
];

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-statistics_requests", &inputs);
    assert_eq!(actual.len(), expected.len());
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}
fn case(replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}
fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut bytes = vec![s.len() as u8];
    bytes.extend_from_slice(s.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn metric(a: f64, b: f64) -> Bytes {
    [w(&[0xcb43acde]), double(a), double(b)].concat()
}
fn pending(token: &str) -> Bytes {
    [w(&[0x4a27eb2d]), text(token)].concat()
}
fn loaded(data: &str, zoom: Option<&str>) -> Bytes {
    [
        w(&[0x8ea464b6, zoom.is_some() as u32, 0x7d748d04]),
        text(data),
        zoom.map(text).unwrap_or_default(),
    ]
    .concat()
}
fn graph_request(token: &str, x: Option<i64>) -> Bytes {
    [
        w(&[0x621d5fa0, x.is_some() as u32]),
        text(token),
        x.map(long).unwrap_or_default(),
    ]
    .concat()
}
fn seed(id: i64, broadcast: bool, dc: i32) -> Value {
    json!({"op":"channel","peer":CHANNEL+id,"hash":id+2000,"title":"Fixture","date":1,"version":1,"broadcast":broadcast,"dc":dc})
}
fn pending_rows(tokens: &[&str]) -> Value {
    json!(tokens
        .iter()
        .map(|token| json!(["pending", token]))
        .collect::<Vec<_>>())
}
fn broadcast_header() -> Bytes {
    let mut data = w(&[0x396ca5fc, 0xb637edaf, 100, 350]);
    for i in 1..=7 {
        data.extend(metric(i as f64 + 0.5, i as f64 + 0.25));
    }
    data.extend(w(&[0xcbce2fe0]));
    data.extend(double(17.5));
    data.extend(double(25.0));
    data
}
fn broadcast_state(graphs: Value, posts: Value) -> Value {
    json!({"period":[100,350],"values":[[1.5,1.25],[2.5,2.25],[3.5,3.25],[4.5,4.25],[5.5,5.25],[6.5,6.25],[7.5,7.25]],
        "notifications":[17.5,25],"posts":posts,"graphs":graphs})
}

#[test]
fn broadcast_updates_all_twelve_graphs_independently_and_preserves_message_and_story_counters() {
    let mut response = broadcast_header();
    for token in BROADCAST_TOKENS {
        response.extend(pending(token));
    }
    response.extend(vector(vec![
        w(&[0xe7058e7f, 41, 501, 17, 23]),
        w(&[0x8a480e27, 42, 502, 19, 29]),
    ]));
    let id = CHANNEL + 63;
    let posts = json!([
        [["message", id, 0, 41], 501, 17, 23],
        [["story", id, 42], 502, 19, 29]
    ]);
    let mut state = broadcast_state(pending_rows(&BROADCAST_TOKENS), posts);
    let next = json!({"op":"nextBroadcast"});
    let mut actions = vec![
        seed(63, true, 2),
        json!({"op":"broadcast","peer":id}),
        next.clone(),
    ];
    let mut trace = vec![state.clone()];
    let mut replies = Vec::new();
    let mut requests = Vec::new();
    for (slot, token) in BROADCAST_TOKENS.iter().enumerate() {
        let zoom = format!("zoom-{token}");
        let load = json!({"op":"loadBroadcast","slot":slot});
        actions.extend([load.clone(), next.clone(), load]);
        replies.push(json!(loaded(DATA, Some(&zoom))));
        requests.push(graph_request(token, None));
        state["graphs"][slot] = json!(["loaded", zoom, DATA]);
        trace.push(state.clone());
    }
    let x = 9_007_199_254_740_993_i64;
    let error = [w(&[0xbedc9822]), text("Graph spent")].concat();
    replies.extend([json!(error), json!("GRAPH_INVALID")]);
    actions.extend([
        json!({"op":"detail","context":"broadcast","slot":0,"x":x}),
        json!({"op":"detail","context":"broadcast","graph":{"type":0,"token":"rejected"},"x":0}),
        json!({"op":"detail","context":"broadcast","graph":{"type":2,"data":DATA},"x":10}),
    ]);
    trace.extend([json!(["failed", "Graph spent"]), Value::Null, Value::Null]);
    requests.extend([
        graph_request("zoom-growth", Some(x)),
        graph_request("rejected", Some(0)),
    ]);
    check([case(
        json!({(BROADCAST):[response],(GRAPH):replies}),
        json!(actions),
        json!(trace),
        json!({(BROADCAST):[w(&[0xab42441a,0,0xf35aec28,63,0,2063,0])],(GRAPH):requests}),
    )]);
}

#[test]
fn broken_or_empty_growth_suppresses_dependent_graphs_and_skips_detail_requests() {
    let cases = [
        (loaded("not JSON", None), json!(["failed", ""])),
        (loaded("{}", None), json!(["empty"])),
        (
            [w(&[0xbedc9822]), text("Unavailable")].concat(),
            json!(["failed", "Unavailable"]),
        ),
    ];
    check(cases.map(|(growth, expected)| {
        let mut response = broadcast_header();
        response.extend(growth);
        response.extend(loaded(r#"{"columns":[]}"#, None));
        response.extend(loaded("{}", None));
        response.extend(pending(""));
        for _ in 0..8 {
            response.extend(pending("suppressed"));
        }
        response.extend(vector(vec![]));
        let mut graphs = vec![
            expected,
            json!(["empty"]),
            json!(["empty"]),
            json!(["failed", "An error occured. Please try again later."]),
        ];
        graphs.extend(vec![json!(["empty"]); 8]);
        let state = broadcast_state(json!(graphs), json!([]));
        case(
            json!({(BROADCAST):[response],(GRAPH):[]}),
            json!([seed(64,true,2),{"op":"broadcast","peer":CHANNEL+64},
            {"op":"nextBroadcast"},{"op":"loadBroadcast","slot":0},{"op":"loadBroadcast","slot":4},
            {"op":"detail","context":"broadcast","slot":0,"x":7000}]),
            json!([state, null]),
            json!({(BROADCAST):[w(&[0xab42441a,0,0xf35aec28,64,0,2064,0])],(GRAPH):[]}),
        )
    }));
}

#[test]
fn megagroup_loads_remote_datacenter_graphs_and_persists_only_supplied_ranking_users() {
    let mut response = w(&[0xef7ff916, 0xb637edaf, 369, 919]);
    for i in 1..=4 {
        response.extend(metric((i * 10) as f64, (i * 3) as f64));
    }
    for token in GROUP_TOKENS {
        response.extend(pending(token));
    }
    response.extend(vector(vec![w(&[0x9d04af9b, 12, 0, 90, 42])]));
    response.extend(vector(vec![w(&[0xd7584c87, 13, 0, 8, 9, 10])]));
    response.extend(vector(vec![w(&[0x535f779d, 14, 0, 58])]));
    response.extend(vector(vec![[
        w(&[0xb1b8cc83, 3, 0, 12, 0, 9912, 0]),
        text("Top Poster"),
    ]
    .concat()]));
    let mut state = json!({"period":[369,919],"values":[[10,3],[20,6],[30,9],[40,12]],
        "posters":[[12,90,42]],"admins":[[13,8,9,10]],"inviters":[[14,58]],"graphs":pending_rows(&GROUP_TOKENS)});
    let next = json!({"op":"nextGroup"});
    let user = |peer: i64| json!({"op":"user","peer":peer});
    let mut actions = vec![
        seed(71, false, 4),
        user(12),
        json!({"op":"group","peer":CHANNEL+71}),
        next.clone(),
        user(12),
        user(13),
        user(14),
    ];
    let mut trace = vec![
        Value::Null,
        state.clone(),
        json!("Top Poster"),
        Value::Null,
        Value::Null,
    ];
    let mut replies = vec![];
    let mut requests = vec![];
    for (slot, token) in GROUP_TOKENS.iter().enumerate() {
        let zoom = format!("zoom-{token}");
        let load = json!({"op":"loadGroup","slot":slot});
        actions.extend([load.clone(), next.clone(), load]);
        replies.push(loaded(DATA, Some(&zoom)));
        requests.push(graph_request(token, None));
        state["graphs"][slot] = json!(["loaded", zoom, DATA]);
        trace.push(state.clone());
    }
    let good = r#"{"columns":[["x",7]]}"#;
    actions.extend([
        json!({"op":"detail","context":"group","graph":{"type":0,"token":"bad-zoom"},"x":-22}),
        json!({"op":"detail","context":"group","graph":{"type":0,"token":"good-zoom"},"x":12}),
        json!({"op":"detail","context":"group","graph":{"type":3},"x":12}),
    ]);
    replies.extend([loaded("[1]", None), loaded(good, None)]);
    requests.extend([
        graph_request("bad-zoom", Some(-22)),
        graph_request("good-zoom", Some(12)),
    ]);
    trace.extend([
        json!(["failed", ""]),
        json!(["loaded", null, good]),
        Value::Null,
    ]);
    check([case(
        json!({(GROUP):[response],(GRAPH):replies}),
        json!(actions),
        json!(trace),
        json!({(GROUP):[w(&[0xdcdf8607,0,0xf35aec28,71,0,2071,0])],(GRAPH):requests}),
    )]);
}

fn revenue(ton: bool, offset: i64) -> Bytes {
    let mut data = w(&[0x6c207376, if ton { 0 } else { 1 }]);
    if !ton {
        data.extend(loaded(HOURS, None));
    }
    data.extend(loaded(INCOME, Some("income-zoom")));
    data.extend(w(&[0xfebe5491, if ton { 0 } else { 3 }]));
    for (amount, nanos) in [(81, 12), (61, 14), (501, 16)] {
        data.extend(w(&[if ton { 0x74aee3e0 } else { 0xbbb6b4a3 }]));
        data.extend(long(amount + offset));
        if !ton {
            data.extend(w(&[nanos]));
        }
    }
    if !ton {
        data.extend(w(&[8100]));
    }
    data.extend(double(if ton { 7.5 } else { 0.125 }));
    data
}

#[test]
fn stars_and_ton_have_separate_caches_and_frozen_reload_preserves_last_successful_balance() {
    let id = CHANNEL + 75;
    let open = |ton: bool| json!({"op":"revenue","peer":id,"ton":ton});
    let cache = |ton: bool| json!({"op":"cache","collection":38,"peer":id,"ton":ton});
    let next = json!({"op":"nextRevenue"});
    let reload = json!({"op":"reload"});
    let hours = json!(["loaded", null, HOURS]);
    let income = json!(["loaded", "income-zoom", INCOME]);
    let stars = json!({"hours":hours,"revenue":income,"rate":0.125,"amounts":[[0,81,12],[0,61,14],[0,501,16]],"enabled":true,"next":8100});
    let ton = json!({"hours":null,"revenue":income,"rate":7.5,"amounts":[[1,81,0],[1,61,0],[1,501,0]],"enabled":false,"next":null});
    let refreshed = json!({"hours":hours,"revenue":income,"rate":0.125,"amounts":[[0,5081,12],[0,5061,14],[0,5501,16]],"enabled":true,"next":8100});
    let zoom = r#"{"columns":[["income",45]]}"#;
    let request = |flags| w(&[0xd91ffad6, flags, 0x27bcbbfc, 75, 0, 2075, 0]);
    check([case(
        json!({(REVENUE):[revenue(false,0),revenue(true,0)],(GRAPH):[loaded(zoom,None)]}),
        json!([seed(75,true,2),open(false),next,cache(false),cache(true),open(true),next,cache(true),
            open(false),next,{"op":"enqueue","method":REVENUE,"replies":[revenue(false,5000)]},reload,next,cache(false),cache(true),
            {"op":"enqueue","method":REVENUE,"replies":["FROZEN_METHOD_INVALID"]},reload,next,cache(false),
            {"op":"detail","context":"revenue","graph":{"type":2,"token":"income-zoom","data":INCOME},"x":7199},
            {"op":"detail","context":"revenue","graph":{"type":2,"data":HOURS},"x":7199}]),
        json!([
            stars,
            stars,
            null,
            ton,
            ton,
            stars,
            refreshed,
            refreshed,
            ton,
            null,
            refreshed,
            ["loaded", null, zoom],
            null
        ]),
        json!({(REVENUE):[request(0),request(2),request(0),request(0),request(0)],(GRAPH):[graph_request("income-zoom",Some(7199))]}),
    )]);
}

fn failure(error: &str) -> Value {
    json!([false, [], error])
}

#[test]
fn withdrawal_availability_maps_challenges_rejects_malformed_timeouts_and_ignores_success_url() {
    let errors = [
        ("PASSWORD_HASH_INVALID", "requestPassword"),
        ("PASSWORD_MISSING", "twoStepAuthMissing"),
        ("PASSWORD_TOO_FRESH_720", "twoStepAuthTooFresh(720)"),
        ("SESSION_TOO_FRESH_42", "authSessionTooFresh(42)"),
        ("PASSWORD_TOO_FRESH_bad", "generic"),
        ("SESSION_TOO_FRESH_2147483648", "generic"),
        ("SESSION_TOO_FRESH_0", "authSessionTooFresh(0)"),
        (
            "PASSWORD_TOO_FRESH_2147483647",
            "twoStepAuthTooFresh(2147483647)",
        ),
        ("REJECTED", "generic"),
    ];
    let mut replies = Vec::new();
    let mut trace = Vec::new();
    for (error, expected) in errors {
        replies.push(json!(error));
        trace.push(failure(expected));
    }
    let success = [w(&[0x1dab80b7]), text("https://fixture.invalid/withdraw")].concat();
    replies.push(json!(success));
    trace.push(json!([true, [], null]));
    let wire = w(&[0x2433dc92, 0, 0x7f3b18ea, 0x9880f658]);
    check([case(
        json!({(WITHDRAW):replies}),
        json!(vec![json!({"op":"availability"}); errors.len() + 1]),
        json!(trace),
        json!({(WITHDRAW):vec![wire;errors.len()+1]}),
    )]);
}

#[test]
fn unavailable_peers_password_failures_and_invalid_wallet_amounts_never_submit_withdrawals() {
    let no_password = w(&[0x957b50fb, 0, 0xd45ab096, 0x004a8537, 0]);
    let withdraw = json!({"op":"withdraw","peer":41,"ton":false,"amount":200,"password":"fixture"});
    check([case(
        json!({(PASSWORD):["FIXTURE_REJECTED","FLOOD_WAIT_25",no_password],(WITHDRAW):[],(WALLET):[]}),
        json!([{"op":"users","ids":[41]},
            {"op":"withdraw","peer":41,"ton":false,"amount":200,"password":""},
            {"op":"withdraw","peer":99,"ton":false,"amount":200,"password":"fixture"},
            withdraw,{"op":"withdraw","peer":41,"ton":true,"password":"fixture"},withdraw,
            {"op":"wallet","password":"","amount":6},{"op":"wallet","password":"fixture","amount":0},
            {"op":"wallet","password":"fixture","amount":-1}]),
        json!([
            failure("invalidPassword"),
            failure("generic"),
            failure("generic"),
            failure("limitExceeded"),
            failure("twoStepAuthMissing"),
            failure("invalidPassword"),
            failure("amountTooSmall"),
            failure("amountTooSmall")
        ]),
        json!({(PASSWORD):vec![w(&[0x548a30f5]);3],(WITHDRAW):[],(WALLET):[]}),
    )]);
}

#[test]
fn ads_account_resolves_peer_before_request_and_returns_nil_for_rpc_errors() {
    let url = "https://fixture.invalid/ads?period=7";
    let response = [w(&[0x394e7f21]), text(url)].concat();
    let request = w(&[0xd1d7efc5, 0xdde8a54c, 48, 0, 1048, 0]);
    let channel_request = w(&[0xd1d7efc5, 0x27bcbbfc, 76, 0, 2076, 0]);
    check([
        case(
            json!({(ADS):[response,"ADS_UNAVAILABLE"]}),
            json!([{"op":"users","ids":[48]},
        {"op":"ads","peer":49},{"op":"ads","peer":48},{"op":"ads","peer":48}]),
            json!([null, url, null]),
            json!({(ADS):[request,request]}),
        ),
        case(
            json!({(ADS):[response]}),
            json!([seed(76,true,2),{"op":"ads","peer":CHANNEL+76}]),
            json!([url]),
            json!({(ADS):[channel_request]}),
        ),
    ]);
}
