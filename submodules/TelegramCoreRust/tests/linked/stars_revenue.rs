use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHANNEL: i64 = 2 << 32;
const BROADCAST: &str = "stats.getBroadcastStats";
const GROUP: &str = "stats.getMegagroupStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const REVENUE: &str = "payments.getStarsRevenueStats";
const HOURS: &str = r#"{"columns":[["hours",9]]}"#;
const INCOME: &str = r#"{"columns":[["income",7]]}"#;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn pending(token: &str) -> Bytes {
    [words(&[0x4a27eb2d]), text(token)].concat()
}
fn loaded(data: &str) -> Bytes {
    [words(&[0x8ea464b6, 0, 0x7d748d04]), text(data)].concat()
}
fn metric() -> Bytes {
    [words(&[0xcb43acde]), double(1.0), double(2.0)].concat()
}
fn input_channel(id: i64) -> Bytes {
    [words(&[0xf35aec28]), long(id), long(id + 1000)].concat()
}
fn stars(value: i64) -> Bytes {
    [words(&[0xbbb6b4a3]), long(value), words(&[0])].concat()
}
fn ton(value: i64) -> Bytes {
    [words(&[0x74aee3e0]), long(value)].concat()
}
fn status(amount: fn(i64) -> Bytes, current: i64) -> Bytes {
    [
        words(&[0xfebe5491, 3]),
        amount(current),
        amount(current - 1),
        amount(current + 1),
        words(&[77]),
    ]
    .concat()
}
fn revenue_stats(current: i64) -> Bytes {
    [
        words(&[0x6c207376, 1]),
        loaded(HOURS),
        loaded(INCOME),
        status(stars, current),
        double(0.5),
    ]
    .concat()
}
fn revenue_update(channel: i64, status: Bytes) -> Bytes {
    [
        words(&[0x78d4dec1, 0xa584b019, 0xa2a5371e]),
        long(channel),
        status,
        words(&[7200]),
    ]
    .concat()
}
fn broadcast_response() -> Bytes {
    let mut data = words(&[0x396ca5fc, 0xb637edaf, 100, 350]);
    for _ in 0..7 {
        data.extend(metric());
    }
    data.extend([words(&[0xcbce2fe0]), double(1.0), double(2.0)].concat());
    for _ in 0..12 {
        data.extend(pending("g"));
    }
    data.extend(vector(vec![]));
    data
}
fn group_response() -> Bytes {
    let mut data = words(&[0xef7ff916, 0xb637edaf, 369, 919]);
    for _ in 0..4 {
        data.extend(metric());
    }
    for _ in 0..8 {
        data.extend(pending("g"));
    }
    for _ in 0..4 {
        data.extend(vector(vec![]));
    }
    data
}

fn check(replies: Value, actions: Vec<Value>, trace: Value, rpc: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = rpc.as_object().unwrap().keys().cloned().collect();
    let actual = crate::common::batch(
        "linked-stars_revenue",
        &[json!({"replies":replies,"actions":actions,"methods":methods})],
    )
    .remove(0);
    assert_eq!(actual, json!({"trace":trace,"rpc":rpc}));
}

fn amount(value: i64, nanos: i32, currency: i32) -> Value {
    json!({"a":{"value":value,"nanos":nanos},"c":currency})
}
fn balances(current: i64) -> Value {
    json!({
        "currentBalance":amount(current, 0, 0),
        "availableBalance":amount(current - 1, 0, 0),
        "overallRevenue":amount(current + 1, 0, 0),
        "withdrawEnabled":true,
        "nextWithdrawalTimestamp":77
    })
}
fn stats(current: i64) -> Value {
    json!({
        "topHoursGraph":{"type":2,"data":HOURS},
        "revenueGraph":{"type":2,"data":INCOME},
        "balances":balances(current),
        "usdRate":0.5
    })
}
fn channel(id: i64, broadcast: bool, dc: i32) -> Value {
    json!({"op":"channel","peer":CHANNEL+id,"hash":id+1000,"broadcast":broadcast,"dc":dc})
}

#[test]
fn balances_read_the_legacy_star_fields_and_pending_graphs_do_not_round_trip() {
    let legacy = json!({
        "currentBalanceStars":{"value":5,"nanos":1},
        "availableBalanceStars":{"value":4,"nanos":2},
        "overallRevenueStars":{"value":9,"nanos":3},
        "withdrawEnabled":false
    });
    let mixed = json!({
        "currentBalanceStars":{"value":5,"nanos":0},
        "currentBalance":amount(100, 0, 1),
        "availableBalance":amount(4, 0, 1),
        "overallRevenue":amount(9, 0, 7),
        "withdrawEnabled":true,
        "nextWithdrawalTimestamp":8
    });
    let op = |value: &Value| json!({"op":"balances","value":value});
    let graph = |value: Value| json!({"op":"graph","value":value});
    check(
        json!({}),
        vec![
            op(&legacy),
            op(&mixed),
            op(&json!({"withdrawEnabled":true})),
            graph(json!({"type":0,"token":"later"})),
            graph(json!({"type":3,"token":"later"})),
            graph(json!({"type":9})),
            graph(json!({"type":2,"token":"z","data":"d"})),
            graph(json!({"type":1,"error":"e"})),
        ],
        json!([
            {
                "currentBalance":amount(5, 1, 0),
                "availableBalance":amount(4, 2, 0),
                "overallRevenue":amount(9, 3, 0),
                "withdrawEnabled":false
            },
            {
                "currentBalance":amount(5, 0, 0),
                "availableBalance":amount(4, 0, 1),
                "overallRevenue":amount(9, 0, 0),
                "withdrawEnabled":true,
                "nextWithdrawalTimestamp":8
            },
            "error",
            {"type":3,"token":"later"},
            {"type":3},
            {"type":3},
            {"type":2,"token":"z","data":"d"},
            {"type":1,"error":"e"}
        ]),
        json!({}),
    );
}

#[test]
fn revenue_and_channel_statistics_compare_their_fields() {
    let base = stats(10);
    let changed = |key: &str, value: Value| {
        let mut copy = base.clone();
        copy[key] = value;
        copy
    };
    let mut without_hours = base.clone();
    without_hours
        .as_object_mut()
        .unwrap()
        .remove("topHoursGraph");
    let channel_base = json!({"period":[1,2],"posts":[7]});
    check(
        json!({}),
        vec![
            json!({"op":"compareStats","base":base,"others":[
                base,
                changed("topHoursGraph", json!({"type":2,"data":"other"})),
                without_hours,
                changed("revenueGraph", json!({"type":3})),
                changed("balances", balances(11)),
                changed("usdRate", json!(0.25))
            ]}),
            json!({"op":"withBalances","base":base,"value":balances(30)}),
            json!({"op":"compareChannelStats","base":channel_base,"others":[
                {},
                {"period":[1,3]},
                {"posts":[8]},
                {"posts":[]},
                {"last":"broken"},
                {"followers":true},
                {"views":true},
                {"shares":true},
                {"notifications":true}
            ]}),
        ],
        json!([
            [true, false, false, false, false, false],
            {
                "topHoursGraph":{"type":2,"data":HOURS},
                "revenueGraph":{"type":2,"data":INCOME},
                "balances":balances(30),
                "usdRate":0.5
            },
            [true, false, false, false, false, false, false, false, false]
        ]),
        json!({}),
    );
}

#[test]
fn graph_loads_before_statistics_arrive_do_nothing() {
    check(
        json!({}),
        vec![json!({"op":"idle","peer":CHANNEL+59})],
        json!([[true, true]]),
        json!({(BROADCAST):[],(GROUP):[],(GRAPH):[]}),
    );
}

#[test]
fn broadcast_statistics_use_the_remote_datacenter_and_group_statistics_the_home_one() {
    check(
        json!({(BROADCAST):[broadcast_response()],(GROUP):[group_response()]}),
        vec![
            channel(60, true, 4),
            json!({"op":"broadcast","peer":CHANNEL+60}),
            channel(61, false, 2),
            json!({"op":"group","peer":CHANNEL+61}),
        ],
        json!([
            [100, 350, ["pending", "g"], 0],
            [369, 919, ["pending", "g"], 0]
        ]),
        json!({
            (BROADCAST):vec![[words(&[0xab42441a, 0]), input_channel(60)].concat()],
            (GROUP):vec![[words(&[0xdcdf8607, 0]), input_channel(61)].concat()]
        }),
    );
}

#[test]
fn revenue_status_updates_replace_balances_of_the_same_peer_and_currency() {
    let update = |bytes: Bytes| json!({"op":"update","bytes":bytes});
    let state = |current: i64| json!({"op":"revenueState","current":current});
    let cache = json!({"op":"cache","peer":CHANNEL+62,"ton":false});
    let mut first = update(revenue_update(62, status(stars, 200)));
    first["updated"] = json!(1);
    check(
        json!({
            (REVENUE):[revenue_stats(100), revenue_stats(300)],
            "updates.getDifference":[words(&[0x5d75a138, 7200, 0])]
        }),
        vec![
            channel(62, true, 2),
            json!({"op":"revenue","peer":CHANNEL+62,"ton":false}),
            state(100),
            json!({"op":"watch"}),
            json!({"op":"online"}),
            first,
            state(200),
            cache.clone(),
            update(revenue_update(62, status(ton, 500))),
            state(200),
            update(revenue_update(63, status(stars, 600))),
            state(200),
            cache.clone(),
            json!({"op":"reload"}),
            state(300),
            cache,
        ],
        json!([
            stats(100),
            1,
            stats(200),
            stats(200),
            1,
            stats(200),
            1,
            stats(200),
            stats(200),
            stats(300),
            stats(300)
        ]),
        json!({
            (REVENUE):vec![
                [words(&[0xd91ffad6, 0, 0x27bcbbfc]), long(62), long(1062)].concat(),
                [words(&[0xd91ffad6, 0, 0x27bcbbfc]), long(62), long(1062)].concat()
            ]
        }),
    );
}

#[test]
fn revenue_statistics_stay_empty_for_a_missing_peer() {
    check(
        json!({}),
        vec![
            json!({"op":"revenue","peer":CHANNEL+64,"ton":true}),
            json!({"op":"revenueState","empty":true}),
        ],
        json!([null]),
        json!({(REVENUE):[]}),
    );
}
