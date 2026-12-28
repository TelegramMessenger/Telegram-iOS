use serde_json::{json, Value};

type Bytes = Vec<u8>;
const MESSAGE: &str = "stats.getMessageStats";
const POLL: &str = "stats.getPollStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const CHANNEL: i64 = 2 << 32;
const GROUP: i64 = 1 << 32;
const SECRET: i64 = 3 << 32;
const WIDE: i64 = 9_007_199_254_740_993;
const STEP: &str = r#"{"columns":[["x",7200000,10800000],["y",1,2]]}"#;
const PLAIN: &str = r#"{"columns":[["y",1]]}"#;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn pending(token: &str) -> Bytes {
    [words(&[0x4a27eb2d]), text(token)].concat()
}
fn failed(error: &str) -> Bytes {
    [words(&[0xbedc9822]), text(error)].concat()
}
fn loaded(data: &str, zoom: Option<&str>) -> Bytes {
    [
        words(&[0x8ea464b6, u32::from(zoom.is_some()), 0x7d748d04]),
        text(data),
        zoom.map(text).unwrap_or_default(),
    ]
    .concat()
}
fn message_stats(views: Bytes, reactions: Bytes) -> Bytes {
    [words(&[0x7fe91c14]), views, reactions].concat()
}
fn poll_stats(votes: Bytes) -> Bytes {
    [words(&[0x2999beed]), votes].concat()
}
fn input_channel(id: i64) -> Bytes {
    [words(&[0xf35aec28]), long(id), long(id + 1000)].concat()
}
fn input_peer_channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 1000)].concat()
}
fn input_peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn message_request(channel: i64, message: i32) -> Bytes {
    [
        words(&[0xb6e0a3f5, 0]),
        input_channel(channel),
        message.to_le_bytes().to_vec(),
    ]
    .concat()
}
fn poll_request(peer: Bytes, message: i32) -> Bytes {
    [
        words(&[0xc27dfa68, 0]),
        peer,
        message.to_le_bytes().to_vec(),
    ]
    .concat()
}
fn graph_request(token: &str, x: Option<i64>) -> Bytes {
    [
        words(&[0x621d5fa0, u32::from(x.is_some())]),
        text(token),
        x.map(long).unwrap_or_default(),
    ]
    .concat()
}

fn channel(id: i64, datacenter: Option<i32>) -> Value {
    json!({"op":"peer","kind":"channel","peer":CHANNEL+id,"hash":id+1000,"dc":datacenter})
}
fn message(peer: i64, id: i32) -> Value {
    json!({"op":"message","peer":peer,"id":id})
}
fn open_message(name: &str, peer: i64, id: i32) -> Value {
    json!({"op":"openMessage","name":name,"peer":peer,"id":id})
}
fn open_poll(name: &str, peer: i64, id: i32) -> Value {
    json!({"op":"openPoll","name":name,"peer":peer,"id":id})
}
fn message_state(name: &str) -> Value {
    json!({"op":"messageState","name":name})
}
fn poll_state(name: &str) -> Value {
    json!({"op":"pollState","name":name})
}
fn detail(name: &str, graph: Value, x: i64) -> Value {
    json!({"op":"detail","name":name,"graph":graph,"x":x})
}

fn check(replies: Value, actions: Vec<Value>, trace: Value, rpc: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = rpc.as_object().unwrap().keys().cloned().collect();
    let actual = crate::common::batch(
        "linked-stars_message_stats",
        &[json!({"replies":replies,"actions":actions,"methods":methods})],
    )
    .remove(0);
    assert_eq!(actual, json!({"trace":trace,"rpc":rpc}));
}

#[test]
fn message_stats_count_local_attributes_and_derive_the_interval_from_the_x_column() {
    let cases: [(Bytes, Value, i64); 9] = [
        (
            loaded(STEP, Some("zoom-v")),
            json!(["loaded", "zoom-v", STEP]),
            3600,
        ),
        (
            loaded(r#"{"columns":[["x",10000,4000],["y",1]]}"#, None),
            json!(["loaded", null, r#"{"columns":[["x",10000,4000],["y",1]]}"#]),
            6,
        ),
        (
            loaded(r#"{"columns":[["x",7200],["y",1]]}"#, None),
            json!(["loaded", null, r#"{"columns":[["x",7200],["y",1]]}"#]),
            86400,
        ),
        (
            loaded(r#"{"columns":[["y",1,2]]}"#, None),
            json!(["loaded", null, r#"{"columns":[["y",1,2]]}"#]),
            86400,
        ),
        (
            loaded(r#"{"columns":[["x",1000,5000]]}"#, None),
            json!(["loaded", null, r#"{"columns":[["x",1000,5000]]}"#]),
            86400,
        ),
        (
            loaded(r#"{"columns":[["x","a",2000,5000],["y",1]]}"#, None),
            json!([
                "loaded",
                null,
                r#"{"columns":[["x","a",2000,5000],["y",1]]}"#
            ]),
            3,
        ),
        (pending("later"), json!(["pending", "later"]), 86400),
        (loaded(r#"{"columns":[]}"#, None), json!(["empty"]), 86400),
        (loaded("[1]", None), json!(["failed", ""]), 86400),
    ];
    let mut actions = vec![channel(10, Some(2))];
    let mut replies = Vec::new();
    let mut trace = Vec::new();
    let mut requests = Vec::new();
    for (index, (graph, expected, delta)) in cases.into_iter().enumerate() {
        let id = index as i32 + 1;
        let mut seeded = message(CHANNEL + 10, id);
        let counters = if index == 0 {
            seeded["views"] = json!(120);
            seeded["forwards"] = json!(7);
            seeded["reactions"] = json!([3, 4]);
            (120, 7, 7)
        } else {
            (0, 0, 0)
        };
        let name = format!("m{id}");
        actions.extend([
            seeded,
            open_message(&name, CHANNEL + 10, id),
            message_state(&name),
        ]);
        replies.push(json!(message_stats(graph, failed("none"))));
        trace.push(json!([
            counters.0,
            counters.1,
            counters.2,
            expected,
            delta,
            ["failed", "none"]
        ]));
        requests.push(message_request(10, id));
    }
    check(
        json!({(MESSAGE):replies}),
        actions,
        json!(trace),
        json!({(MESSAGE):requests}),
    );
}

#[test]
fn message_stats_retry_on_the_statistics_datacenter() {
    let stats = message_stats(pending("views"), pending("emotions"));
    check(
        json!({(MESSAGE):["STATS_UNAVAILABLE", stats]}),
        vec![
            channel(11, Some(4)),
            message(CHANNEL + 11, 5),
            open_message("remote", CHANNEL + 11, 5),
            message_state("remote"),
        ],
        json!([[
            0,
            0,
            0,
            ["pending", "views"],
            86400,
            ["pending", "emotions"]
        ]]),
        json!({(MESSAGE):[message_request(11, 5), message_request(11, 5)]}),
    );
}

#[test]
fn message_stats_stay_empty_without_a_cached_channel_message_and_access_hash() {
    let empty = |name: &str| json!({"op":"messageState","name":name,"empty":true});
    check(
        json!({}),
        vec![
            channel(20, None),
            message(CHANNEL + 20, 1),
            open_message("uncached", CHANNEL + 20, 1),
            empty("uncached"),
            channel(21, Some(2)),
            open_message("missing-message", CHANNEL + 21, 1),
            empty("missing-message"),
            json!({"op":"peer","kind":"group","peer":GROUP+22,"dc":2}),
            message(GROUP + 22, 1),
            open_message("group", GROUP + 22, 1),
            empty("group"),
            json!({"op":"peer","kind":"channel","peer":CHANNEL+23,"dc":2}),
            message(CHANNEL + 23, 1),
            open_message("no-hash", CHANNEL + 23, 1),
            empty("no-hash"),
            message(CHANNEL + 24, 1),
            open_message("no-peer", CHANNEL + 24, 1),
            empty("no-peer"),
        ],
        json!([null, null, null, null, null]),
        json!({(MESSAGE):[]}),
    );
}

#[test]
fn message_detail_graphs_use_the_token_and_the_statistics_datacenter() {
    let first = message_stats(pending("views"), pending("emotions"));
    let zoomed = loaded(PLAIN, Some("deeper"));
    check(
        json!({
            (MESSAGE):[first.clone(), first],
            (GRAPH):[zoomed, loaded(PLAIN, None), "GRAPH_INVALID", failed("spent")]
        }),
        vec![
            channel(30, Some(2)),
            message(CHANNEL + 30, 1),
            open_message("home", CHANNEL + 30, 1),
            message_state("home"),
            channel(31, Some(4)),
            message(CHANNEL + 31, 2),
            open_message("away", CHANNEL + 31, 2),
            message_state("away"),
            detail("home", json!(["pending", "tok-a"]), WIDE),
            detail("away", json!(["loaded", "tok-b", "{}"]), -1),
            detail("home", json!(["pending", "tok-c"]), 0),
            detail("away", json!(["pending", "tok-d"]), 7),
            detail("home", json!(["loaded", null, "{}"]), 5),
            detail("home", json!(["failed", "x"]), 5),
            detail("home", json!(["empty"]), 5),
        ],
        json!([
            [
                0,
                0,
                0,
                ["pending", "views"],
                86400,
                ["pending", "emotions"]
            ],
            [
                0,
                0,
                0,
                ["pending", "views"],
                86400,
                ["pending", "emotions"]
            ],
            [[["loaded", "deeper", PLAIN]], true],
            [[["loaded", null, PLAIN]], true],
            [[null], true],
            [[["failed", "spent"]], true],
            [[null], true],
            [[null], true],
            [[null], true]
        ]),
        json!({
            (MESSAGE):[message_request(30, 1), message_request(31, 2)],
            (GRAPH):[
                graph_request("tok-a", Some(WIDE)),
                graph_request("tok-b", Some(-1)),
                graph_request("tok-c", Some(0)),
                graph_request("tok-d", Some(7))
            ]
        }),
    );
}

#[test]
fn poll_stats_fall_back_to_the_home_datacenter_and_load_votes_only_for_cached_channels() {
    let load = |name: &str| json!({"op":"loadVotes","name":name});
    let reached = |name: &str, graph: Value| json!({"op":"pollState","name":name,"graph":graph});
    let requests = |count: usize| json!({"op":"waitRequests","method":GRAPH,"count":count});
    check(
        json!({
            (POLL):[
                "STATS_UNAVAILABLE",
                poll_stats(pending("votes")),
                poll_stats(loaded(PLAIN, Some("zoom"))),
                poll_stats(pending("")),
                poll_stats(pending("remote"))
            ],
            (GRAPH):["GRAPH_INVALID", pending("votes-2"), loaded(PLAIN, None), loaded(STEP, None)]
        }),
        vec![
            json!({"op":"peer","kind":"user","peer":40,"hash":1040}),
            open_poll("user", 40, 3),
            poll_state("user"),
            load("user"),
            json!({"op":"barrier"}),
            poll_state("user"),
            json!({"op":"detail","name":"user","graph":["pending","nowhere"],"x":1,"pending":true}),
            channel(41, Some(0)),
            open_poll("zero", CHANNEL + 41, 4),
            poll_state("zero"),
            load("zero"),
            detail("zero", json!(["loaded", null, "{}"]), 1),
            channel(42, Some(2)),
            open_poll("blank", CHANNEL + 42, 5),
            poll_state("blank"),
            load("blank"),
            channel(43, Some(4)),
            open_poll("away", CHANNEL + 43, 6),
            poll_state("away"),
            load("away"),
            requests(1),
            poll_state("away"),
            load("away"),
            reached("away", json!(["pending", "votes-2"])),
            load("away"),
            reached("away", json!(["loaded", null, PLAIN])),
            load("away"),
            detail("away", json!(["pending", "zoomed"]), 9),
        ],
        json!([
            ["pending", "votes"],
            ["pending", "votes"],
            [[], false],
            ["loaded", "zoom", PLAIN],
            [[null], true],
            ["failed", "An error occured. Please try again later."],
            ["pending", "remote"],
            ["pending", "remote"],
            ["pending", "votes-2"],
            ["loaded", null, PLAIN],
            [[["loaded", null, STEP]], true]
        ]),
        json!({
            (POLL):[
                poll_request(input_peer_user(40), 3),
                poll_request(input_peer_user(40), 3),
                poll_request(input_peer_channel(41), 4),
                poll_request(input_peer_channel(42), 5),
                poll_request(input_peer_channel(43), 6)
            ],
            (GRAPH):[
                graph_request("remote", None),
                graph_request("remote", None),
                graph_request("votes-2", None),
                graph_request("zoomed", Some(9))
            ]
        }),
    );
}

#[test]
fn poll_stats_stay_empty_for_missing_and_secret_peers() {
    let empty = |name: &str| json!({"op":"pollState","name":name,"empty":true});
    check(
        json!({}),
        vec![
            open_poll("missing", 50, 1),
            empty("missing"),
            json!({"op":"loadVotes","name":"missing"}),
            json!({"op":"peer","kind":"secret","peer":SECRET+51}),
            open_poll("secret", SECRET + 51, 1),
            empty("secret"),
        ],
        json!([null, null]),
        json!({(POLL):[], (GRAPH):[]}),
    );
}

#[test]
fn stats_values_compare_every_field_and_replace_only_their_graph() {
    let base = json!({"views":1,"forwards":2,"reactions":3,"interactions":["empty"],"delta":4,"emotions":["empty"]});
    check(
        json!({}),
        vec![
            json!({"op":"compareMessage","base":base,"replacement":["pending","r"],"others":[
                {},
                {"views":9},
                {"forwards":9},
                {"reactions":9},
                {"interactions":["pending","a"]},
                {"delta":9},
                {"emotions":["failed","e"]}
            ]}),
            json!({"op":"comparePoll","base":["pending","a"],"replacement":["empty"],
                "others":[["pending","a"],["pending","b"],["empty"]]}),
        ],
        json!([
            [true, false, false, false, false, false, false],
            [1, 2, 3, ["pending", "r"], 4, ["empty"]],
            [true, false, false],
            ["empty"]
        ]),
        json!({}),
    );
}
