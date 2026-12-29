use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const CHANNEL: [i64; 2] = [2, 70];
const STORY: &str = "stats.getStoryStats";
const MESSAGE: &str = "stats.getMessageStats";
const POLL: &str = "stats.getPollStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const STORY_FORWARDS: &str = "stats.getStoryPublicForwards";
const MESSAGE_FORWARDS: &str = "stats.getMessagePublicForwards";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn loaded(data: &str, zoom: Option<&str>) -> Bytes {
    let mut out = words(&[0x8ea464b6, zoom.is_some() as u32, 0x7d748d04]);
    out.extend(text(data));
    if let Some(token) = zoom {
        out.extend(text(token));
    }
    out
}

fn on_demand(token: &str) -> Bytes {
    [words(&[0x4a27eb2d]), text(token)].concat()
}

fn failed(error: &str) -> Bytes {
    [words(&[0xbedc9822]), text(error)].concat()
}

fn pair(constructor: u32, first: Bytes, second: Bytes) -> Bytes {
    [words(&[constructor]), first, second].concat()
}

fn channel_peer() -> Bytes {
    words(&[0x27bcbbfc, 70, 0, 2070, 0])
}

fn input_channel() -> Bytes {
    words(&[0xf35aec28, 70, 0, 2070, 0])
}

fn channel(dc: Option<u32>) -> Value {
    json!(["channel", {"peer": CHANNEL, "hash": 2070, "dc": dc}])
}

fn graph_request(token: &str, x: Option<i64>) -> Bytes {
    let mut data = words(&[0x621d5fa0, x.is_some() as u32]);
    data.extend(text(token));
    if let Some(x) = x {
        data.extend(x.to_le_bytes());
    }
    data
}

fn check(actions: Vec<Value>, trace: Value, requests: Value) {
    super::require_linked_backend();
    let mut actions = actions;
    for method in requests.as_object().unwrap().keys() {
        actions.push(json!(["requests", method]));
    }
    assert_eq!(
        crate::common::batch("linked-story_statistics", &[json!({"actions": actions})]),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn story_statistics_derive_the_day_delta_and_load_detail_graphs_from_the_stats_datacenter() {
    let day = r#"{"columns":[["x",1000,87401000],["y0",1,2]]}"#;
    let single = r#"{"columns":[["x",5],["y0",1]]}"#;
    let open = r#"{"columns":[["y0",1],["x",5,9]]}"#;
    let reactions = r#"{"columns":[["y0"]]}"#;
    let request = |id: u32| [words(&[0x374fef40, 0]), channel_peer(), words(&[id])].concat();
    check(
        vec![
            channel(Some(4)),
            json!([
                "enqueue",
                STORY,
                [
                    "FIXTURE_RETRY",
                    pair(
                        0x50cd067c,
                        loaded(day, Some("zoom")),
                        loaded(reactions, None)
                    ),
                    pair(0x50cd067c, loaded(single, None), on_demand("later")),
                    pair(0x50cd067c, loaded(open, None), failed("SERVER")),
                    pair(
                        0x50cd067c,
                        on_demand("views"),
                        loaded(r#"{"columns":[]}"#, None)
                    )
                ]
            ]),
            json!(["story", "a", CHANNEL, 9]),
            json!(["loaded", "a"]),
            json!(["story", "b", CHANNEL, 10]),
            json!(["loaded", "b"]),
            json!(["story", "c", CHANNEL, 11]),
            json!(["loaded", "c"]),
            json!(["story", "d", CHANNEL, 12]),
            json!(["loaded", "d"]),
            json!(["enqueue", GRAPH, [loaded(day, None), "FIXTURE_GONE"]]),
            json!(["detail", "a", ["loaded", "zoom", day], 1000]),
            json!(["detail", "a", ["onDemand", "lost"], 7]),
            json!(["detail", "a", ["loaded", null, day], 1000]),
            json!(["detail", "a", ["empty"], 1000]),
            json!(["story", "missing", [2, 404], 9]),
            json!(["settle", 0.2]),
            json!(["current", "missing"]),
        ],
        json!([
            [["loaded", "zoom", day], 87400, ["loaded", null, reactions]],
            [["loaded", null, single], 86400, ["onDemand", "later"]],
            [["loaded", null, open], 86400, ["failed", "SERVER"]],
            [["onDemand", "views"], 86400, "empty"],
            ["loaded", null, day],
            null,
            null,
            null,
            null
        ]),
        json!({
            (STORY): [request(9), request(9), request(10), request(11), request(12)],
            (GRAPH): [graph_request("zoom", Some(1000)), graph_request("lost", Some(7))]
        }),
    );
}

#[test]
fn message_statistics_add_stored_counters_and_need_channel_cache_and_message() {
    let day = r#"{"columns":[["x",90000000,3600000],["y0",1,2]]}"#;
    let plain = r#"{"columns":[["y0",1]]}"#;
    let single = r#"{"columns":[["x",5],["y0",1]]}"#;
    let request = |id: u32| [words(&[0xb6e0a3f5, 0]), input_channel(), words(&[id])].concat();
    check(
        vec![
            channel(Some(2)),
            json!(["message", CHANNEL, 5, [120, 7, 3, 4]]),
            json!(["message", CHANNEL, 6, []]),
            json!([
                "enqueue",
                MESSAGE,
                [
                    "FIXTURE_RETRY",
                    pair(0x7fe91c14, loaded(day, None), loaded(plain, Some("t"))),
                    pair(0x7fe91c14, loaded(plain, None), loaded(plain, None)),
                    pair(0x7fe91c14, loaded(single, None), loaded(plain, None))
                ]
            ]),
            json!(["messageStats", "a", CHANNEL, 5]),
            json!(["loaded", "a"]),
            json!(["messageStats", "b", CHANNEL, 6]),
            json!(["loaded", "b"]),
            json!(["messageStats", "c", CHANNEL, 5]),
            json!(["loaded", "c"]),
            json!(["messageStats", "missing", CHANNEL, 404]),
            json!(["settle", 0.2]),
            json!(["current", "missing"]),
            json!(["enqueue", GRAPH, [failed("NO_DATA")]]),
            json!(["detail", "a", ["onDemand", "t"], 3]),
            json!(["detail", "a", ["failed", "x"], 3]),
        ],
        json!([
            [
                120,
                7,
                7,
                ["loaded", null, day],
                86400,
                ["loaded", "t", plain]
            ],
            [
                0,
                0,
                0,
                ["loaded", null, plain],
                86400,
                ["loaded", null, plain]
            ],
            [
                120,
                7,
                7,
                ["loaded", null, single],
                86400,
                ["loaded", null, plain]
            ],
            null,
            ["failed", "NO_DATA"],
            null
        ]),
        json!({
            (MESSAGE): [request(5), request(5), request(6), request(5)],
            (GRAPH): [graph_request("t", Some(3))]
        }),
    );
}

#[test]
fn poll_statistics_fall_back_to_the_home_datacenter_and_replace_the_votes_graph_on_demand() {
    let votes = r#"{"columns":[["x",1,2]]}"#;
    let request = |peer: Bytes, id: u32| [words(&[0xc27dfa68, 0]), peer, words(&[id])].concat();
    let answer = |graph: Bytes| [words(&[0x2999beed]), graph].concat();
    check(
        vec![
            channel(None),
            json!(["users", [7]]),
            json!([
                "enqueue",
                POLL,
                [
                    "FIXTURE_RETRY",
                    answer(on_demand("votes")),
                    answer(loaded(votes, Some("z"))),
                    answer(on_demand("")),
                    answer(on_demand("votes"))
                ]
            ]),
            json!(["poll", "a", CHANNEL, 5]),
            json!(["votes", "a"]),
            json!(["loaded", "a"]),
            json!(["votes", "a"]),
            json!(["settle", 0.3]),
            json!(["current", "a"]),
            channel(Some(2)),
            json!(["enqueue", GRAPH, [loaded(votes, None), "FIXTURE_GONE"]]),
            json!(["votes", "a"]),
            json!(["until", "a", ["loaded", null, votes]]),
            json!(["votes", "a"]),
            json!(["poll", "b", [0, 7], 6]),
            json!(["loaded", "b"]),
            json!(["votes", "b"]),
            json!(["poll", "c", CHANNEL, 7]),
            json!(["loaded", "c"]),
            json!(["votes", "c"]),
            channel(Some(4)),
            json!(["poll", "d", CHANNEL, 8]),
            json!(["loaded", "d"]),
            json!(["votes", "d"]),
            json!(["settle", 0.3]),
            json!(["current", "d"]),
            json!(["enqueue", GRAPH, [loaded(votes, None)]]),
            json!(["detail", "d", ["onDemand", "deep"], 4]),
            json!(["detail", "d", ["failed", ""], 4]),
            json!(["poll", "missing", [2, 404], 9]),
            json!(["settle", 0.2]),
            json!(["current", "missing"]),
        ],
        json!([
            ["onDemand", "votes"],
            ["onDemand", "votes"],
            ["loaded", null, votes],
            ["loaded", "z", votes],
            ["failed", "An error occured. Please try again later."],
            ["onDemand", "votes"],
            ["onDemand", "votes"],
            ["loaded", null, votes],
            null,
            null
        ]),
        json!({
            (POLL): [
                request(channel_peer(), 5),
                request(channel_peer(), 5),
                request(words(&[0xdde8a54c, 7, 0, 1007, 0]), 6),
                request(channel_peer(), 7),
                request(channel_peer(), 8)
            ],
            (GRAPH): [
                graph_request("votes", None),
                graph_request("votes", None),
                graph_request("deep", Some(4))
            ]
        }),
    );
}

fn graph_values() -> (Bytes, Bytes) {
    (loaded(r#"{"columns":[[1]]}"#, None), loaded("[1]", None))
}

#[test]
fn graph_answers_distinguish_empty_failed_loaded_and_deferred_data() {
    let columns = r#"{"columns":[[1]]}"#;
    let (full, array) = graph_values();
    check(
        vec![json!([
            "parse",
            [
                full,
                array,
                loaded("{}", Some("z")),
                loaded(r#"{"columns":[]}"#, None),
                loaded("not json", None),
                failed("NOPE"),
                on_demand("tok"),
                on_demand("")
            ]
        ])],
        json!([[
            [["loaded", null, columns], null, false],
            [["failed", ""], null, true],
            ["empty", null, true],
            ["empty", null, true],
            [["failed", ""], null, true],
            [["failed", "NOPE"], null, true],
            [["onDemand", "tok"], "tok", false],
            [
                ["failed", "An error occured. Please try again later."],
                null,
                true
            ]
        ]]),
        json!({}),
    );
}

#[test]
fn statistics_equality_checks_every_field_and_graph_replacement_keeps_the_rest() {
    let a = json!(["onDemand", "a"]);
    let b = json!(["onDemand", "b"]);
    let story = json!([a, 1, a]);
    let message = json!([1, 2, 3, a, 4, a]);
    let mut actions = vec![];
    let mut trace = vec![];
    for (kind, base, variants) in [
        (
            "story",
            &story,
            vec![
                (json!([a, 1, a]), true, true),
                (json!([b, 1, a]), false, true),
                (json!([a, 2, a]), false, false),
                (json!([a, 1, b]), false, false),
            ],
        ),
        (
            "message",
            &message,
            vec![
                (json!([1, 2, 3, a, 4, a]), true, true),
                (json!([9, 2, 3, a, 4, a]), false, false),
                (json!([1, 9, 3, a, 4, a]), false, false),
                (json!([1, 2, 9, a, 4, a]), false, false),
                (json!([1, 2, 3, b, 4, a]), false, true),
                (json!([1, 2, 3, a, 9, a]), false, false),
                (json!([1, 2, 3, a, 4, b]), false, false),
            ],
        ),
        (
            "poll",
            &json!([a]),
            vec![(json!([a]), true, true), (json!([b]), false, true)],
        ),
    ] {
        for (other, equal, replaced) in variants {
            actions.push(json!(["equal", kind, base, other]));
            trace.push(json!([equal, replaced]));
        }
    }
    check(actions, json!(trace), json!({}));
}

fn story_wire(id: u32, flags: u32, extra: &[Bytes], media: bool) -> Bytes {
    let mut data = words(&[0x53a1f8f1, flags, id, 100 + id]);
    if flags & (1 << 18) != 0 {
        data.extend(words(&[0x59511722, 7, 0]));
    }
    if flags & (1 << 17) != 0 {
        data.extend(extra[0].clone());
    }
    data.extend(words(&[5000 + id]));
    if flags & 1 != 0 {
        data.extend(text("cap"));
    }
    if flags & 2 != 0 {
        data.extend(vector(&[words(&[0xbd610bc9, 0, 2])]));
    }
    if media {
        data.extend(words(&[0x70322949]));
        for field in ["123", "Ann", "Lee", ""] {
            data.extend(text(field));
        }
        data.extend(words(&[0, 0]));
    } else {
        data.extend(words(&[0x3ded6320]));
    }
    if flags & (1 << 2) != 0 {
        data.extend(vector(&[
            words(&[0xfffe1bac]),
            words(&[0xb8905fb2, VECTOR, 1, 7, 0]),
        ]));
    }
    if flags & (1 << 3) != 0 {
        data.extend(words(&[0x1f68f201, 1 | 2 | 4 | 8 | 16, 40, 3]));
        data.extend(vector(&[[
            words(&[0xa3d1cb80, 0, 0x1b2286b8]),
            text("👍"),
            words(&[2]),
        ]
        .concat()]));
        data.extend(words(&[2, VECTOR, 2, 7, 0, 404, 0]));
    }
    if flags & (1 << 15) != 0 {
        data.extend(words(&[0x1b2286b8]));
        data.extend(text("🔥"));
    }
    if flags & (1 << 19) != 0 {
        data.extend(words(&[VECTOR, 1, 6]));
    }
    data
}

fn chat() -> Bytes {
    let mut data = words(&[0x7ad15240, (1 << 5) | (1 << 13), 0, 70, 0, 2070, 0]);
    data.extend(text("News"));
    data.extend(words(&[0x37c1011c, 100]));
    data
}

fn user() -> Bytes {
    let mut data = words(&[0xb1b8cc83, 3, 0, 7, 0, 1007, 0]);
    data.extend(text("Ann"));
    data
}

fn forwards(count: u32, items: &[Bytes], next: Option<&str>) -> Bytes {
    let mut data = words(&[0x93037e20, next.is_some() as u32, count]);
    data.extend(vector(items));
    if let Some(next) = next {
        data.extend(text(next));
    }
    data.extend(vector(&[chat()]));
    data.extend(vector(&[user()]));
    data
}

fn message_forward(id: u32) -> Bytes {
    let mut data = words(&[0x01f2bf4a, 0xf901a47e, 0, 0, id, 0xa2a5371e, 70, 0, 900]);
    data.extend(text("shared"));
    data
}

fn story_forward(story: Bytes) -> Bytes {
    [words(&[0xedf3add0, 0xa2a5371e, 70, 0]), story].concat()
}

#[test]
fn public_forwards_page_messages_and_full_stories_until_an_empty_or_failed_page() {
    let header = [words(&[0xb826e150, 1 | 4 | 8, 0xa2a5371e, 70, 0, 3])].concat();
    let anonymous = [words(&[0xb826e150, 2]), text("Ghost")].concat();
    let rich_flags = (1 << 0)
        | (1 << 1)
        | (1 << 2)
        | (1 << 3)
        | (1 << 5)
        | (1 << 7)
        | (1 << 8)
        | (1 << 10)
        | (1 << 11)
        | (1 << 12)
        | (1 << 13)
        | (1 << 15)
        | (1 << 16)
        | (1 << 17)
        | (1 << 18)
        | (1 << 19);
    let rich = story_wire(1, rich_flags, &[header], true);
    let quiet = story_wire(2, 1 << 17, &[anonymous], true);
    let empty_media = story_wire(3, 0, &[], false);
    let skipped = words(&[0x51e6ee4f, 4]);
    let first = forwards(
        9,
        &[
            message_forward(31),
            story_forward(rich),
            story_forward(skipped),
            story_forward(empty_media),
        ],
        Some("p2"),
    );
    let second = forwards(9, &[story_forward(quiet)], Some("p3"));
    let third = forwards(9, &[], Some("p4"));
    let channel_id = channel_int();
    let message = json!(["message", channel_id, 31, "shared", channel_id]);
    let rich_value = json!(["story", channel_id, {
        "id": 1, "date": 101, "expires": 5001, "media": ["Ann", "123"], "alternatives": 0, "areas": 0, "text": "cap",
        "entities": [[0, 2]], "views": [40, 2, 3, [7], [["👍", 2]], true], "privacy": ["contacts", [7]],
        "flags": [true, false, true, false, true, true, true, true, true, true], "reaction": "🔥",
        "forward": ["known", channel_id, 3, true], "music": null, "author": 7, "folders": [6]
    }]);
    let quiet_value = json!(["story", channel_id, {
        "id": 2, "date": 102, "expires": 5002, "media": ["Ann", "123"], "alternatives": 0, "areas": 0, "text": "",
        "entities": [], "views": null, "privacy": null,
        "flags": [false, false, false, false, false, false, false, false, false, false], "reaction": null,
        "forward": ["unknown", "Ghost", false], "music": null, "author": null, "folders": null
    }]);
    let request = |offset: &str| {
        [
            words(&[0xa6437ef6]),
            channel_peer(),
            words(&[9]),
            text(offset),
            words(&[50]),
        ]
        .concat()
    };
    check(
        vec![
            channel(Some(2)),
            json!(["enqueue", STORY_FORWARDS, [first, second, third]]),
            json!(["forwards", "a", "story", CHANNEL, 9]),
            json!(["forwardsUntil", "a", false, 2]),
            json!(["more", "a"]),
            json!(["more", "a"]),
            json!(["forwardsUntil", "a", false, 3]),
            json!(["reload", "a"]),
            json!(["waitRequests", STORY_FORWARDS, 3]),
            json!(["settle", 0.3]),
            json!(["current", "a"]),
            json!(["more", "a"]),
            json!(["settle", 0.2]),
            json!(["current", "a"]),
        ],
        json!([
            [[message, rich_value], false, true, true, 9],
            [[message, rich_value, quiet_value], false, true, true, 9],
            [[message, rich_value, quiet_value], false, true, false, 3],
            [[message, rich_value, quiet_value], false, true, false, 3]
        ]),
        json!({(STORY_FORWARDS): [request(""), request("p2"), request("p3")]}),
    );
}

fn channel_int() -> i64 {
    (2i64 << 32) | 70
}

#[test]
fn message_forwards_use_the_stats_datacenter_and_end_on_errors_or_missing_peers() {
    let request = |offset: &str| {
        [
            words(&[0x5f150144]),
            input_channel(),
            words(&[5]),
            text(offset),
            words(&[50]),
        ]
        .concat()
    };
    let channel_id = channel_int();
    let message = json!(["message", channel_id, 31, "shared", channel_id]);
    check(
        vec![
            channel(Some(4)),
            json!([
                "enqueue",
                MESSAGE_FORWARDS,
                [forwards(1, &[message_forward(31)], None), "FIXTURE_DENIED"]
            ]),
            json!(["forwards", "a", "message", CHANNEL, 5]),
            json!(["forwardsUntil", "a", false, 1]),
            json!(["more", "a"]),
            json!(["waitRequests", MESSAGE_FORWARDS, 2]),
            json!(["forwardsUntil", "a", false, 1]),
            json!(["forwards", "b", "message", CHANNEL, 5]),
            json!(["forwardsUntil", "b", false, 0]),
            json!(["forwards", "c", "message", [2, 404], 5]),
            json!(["forwardsUntil", "c", false, 0]),
            json!(["users", [7]]),
            json!(["forwards", "d", "message", [0, 7], 5]),
            json!(["settle", 0.2]),
            json!(["current", "d"]),
            json!(["channel", {"peer": [2, 90]}]),
            json!(["forwards", "e", "story", [2, 90], 5]),
            json!(["settle", 0.2]),
            json!(["current", "e"]),
            json!(["release", "a"]),
        ],
        json!([
            [[message], false, true, false, 1],
            [[message], false, true, false, 1],
            [[], false, true, false, 0],
            [[], false, true, false, 0],
            [[], true, false, true, 0],
            [[], true, false, true, 0]
        ]),
        json!({(MESSAGE_FORWARDS): [request(""), request("")], (STORY_FORWARDS): []}),
    );
}

#[test]
fn story_statistics_use_the_main_connection_when_the_stats_datacenter_is_home() {
    let request = [words(&[0x374fef40, 0]), channel_peer(), words(&[13])].concat();
    check(
        vec![
            channel(Some(2)),
            json!([
                "enqueue",
                STORY,
                [pair(0x50cd067c, on_demand("views"), failed("NONE"))]
            ]),
            json!(["story", "home", CHANNEL, 13]),
            json!(["loaded", "home"]),
        ],
        json!([[["onDemand", "views"], 86400, ["failed", "NONE"]]]),
        json!({(STORY): [request]}),
    );
}
