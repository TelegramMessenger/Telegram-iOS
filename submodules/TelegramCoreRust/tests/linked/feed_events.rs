use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const CHANNEL: [i64; 2] = [2, 70];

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

#[derive(Clone, Default)]
struct Event {
    peer: Bytes,
    id: u32,
    action: &'static str,
    kind: Option<&'static str>,
    surface: &'static str,
    recommendation: Option<(i64, u32)>,
    role: Option<&'static str>,
    duration: Option<u32>,
    time: u32,
    random: i64,
}

fn wire(event: &Event) -> Bytes {
    let mut flags = (1 << 5) | (1 << 6);
    if event.recommendation.is_some() {
        flags |= 0b11;
    }
    if event.role.is_some() {
        flags |= 1 << 2;
    }
    if event.kind.is_some() {
        flags |= 1 << 3;
    }
    if event.duration.is_some() {
        flags |= 1 << 4;
    }
    let mut data = words(&[0x6f89170e]);
    data.extend(&event.peer);
    data.extend(words(&[event.id]));
    data.extend(text(event.action));
    data.extend(text(event.surface));
    data.extend(words(&[flags]));
    if let Some((id, rank)) = event.recommendation {
        data.extend(id.to_le_bytes());
        data.extend(words(&[rank]));
    }
    if let Some(role) = event.role {
        data.extend(text(role));
    }
    if let Some(kind) = event.kind {
        data.extend(text(kind));
    }
    if let Some(duration) = event.duration {
        data.extend(words(&[duration]));
    }
    data.extend(words(&[event.time]));
    data.extend(event.random.to_le_bytes());
    data
}

fn batch(events: &[&Event]) -> Bytes {
    let mut data = words(&[0xe4a2d5d0, VECTOR, events.len() as u32]);
    for event in events {
        data.extend(wire(event));
    }
    data
}

fn myself() -> Bytes {
    words(&[0x7da07ec9])
}

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-feed_events", &[json!({"actions": actions})]).remove(0)
}

fn spec(id: u32, random: i64, time: u32) -> Value {
    json!({"peer": CHANNEL, "id": id, "action": ["openPost"], "surface": "feed", "time": time, "random": random})
}

fn held(id: u32, random: i64, time: u32) -> Value {
    let mut value = spec(id, random, time);
    value["held"] = json!(true);
    value
}

fn opened(id: u32, random: i64, time: u32) -> Event {
    Event {
        peer: myself(),
        id,
        action: "open_post",
        surface: "feed",
        time,
        random,
        ..Event::default()
    }
}

fn line(id: u32, random: i64, time: u32, duration: Option<u32>) -> String {
    let measured = duration.map(|d| format!(" {d}ms")).unwrap_or_default();
    format!("open_post 70:{id} feed -#0 -{measured} @{time} rid={random}")
}

fn row(id: u32, random: i64, time: u32, duration: Value, held: Value, refusals: Value) -> Value {
    let measured = duration.as_u64().map(|d| d as u32);
    json!([
        random,
        id,
        "open_post",
        null,
        "feed",
        null,
        0,
        null,
        duration,
        time,
        held,
        refusals,
        line(id, random, time, measured)
    ])
}

#[test]
fn outbox_orders_batches_halves_refusals_and_drops_an_event_refused_alone_thrice() {
    let time = 99000;
    let events: Vec<_> = (1..=4).map(|id| opened(id, id as i64 * 11, time)).collect();
    let all: Vec<_> = events.iter().collect();
    let mut actions = vec![
        json!(["corrupt"]),
        json!([
            "reply",
            [
                "BAD_EVENT",
                "BAD_EVENT",
                "BAD_EVENT",
                "BAD_EVENT",
                "BAD_EVENT",
                words(&[YES]),
                "ACCESS_DENIED"
            ]
        ]),
        json!(["start", 0.3, 0.05]),
    ];
    actions.extend((1..=4).map(|id| json!(["enqueue", spec(id, id as i64 * 11, time)])));
    actions.extend([
        json!(["waitRequests", 7]),
        json!(["outboxUntil", 0]),
        json!(["count"]),
    ]);
    let output = run(actions);
    assert_eq!(output["trace"], json!([[], 7, {"ids": []}]));
    assert_eq!(
        output["requests"],
        json!([
            batch(&all),
            batch(&all[..2]),
            batch(&all[..1]),
            batch(&all[..1]),
            batch(&all[..1]),
            batch(&all[1..2]),
            batch(&all[2..])
        ])
    );
}

#[test]
fn unanswered_batches_are_retried_unchanged_and_server_waits_are_honoured() {
    let time = 99000;
    let first = opened(1, 101, time);
    let second = opened(2, 102, time);
    let both = batch(&[&first, &second]);
    let output = run(vec![
        json!([
            "reply",
            [
                words(&[NO]),
                [500, "INTERNAL"],
                [420, "FLOOD_WAIT_1"],
                [420, "FLOOD_WAIT"]
            ]
        ]),
        json!(["start", 0.3, 0.05]),
        json!(["enqueue", spec(1, 101, time)]),
        json!(["enqueue", spec(2, 102, time)]),
        json!(["waitRequests", 3]),
        json!(["outbox"]),
        json!(["waitRequests", 5]),
        json!(["settle", 0.3]),
        json!(["outbox"]),
        json!(["count"]),
    ]);
    let kept = |refusals: Value| {
        json!([
            row(1, 101, time, json!(null), json!(null), refusals),
            row(2, 102, time, json!(null), json!(null), json!(null))
        ])
    };
    assert_eq!(
        output["trace"],
        json!([kept(json!(null)), kept(json!(null)), 5, {"ids": []}])
    );
    assert_eq!(
        output["requests"],
        json!([both, both, both, both, batch(&[&first])])
    );
}

#[test]
fn restart_sends_saved_holds_untimed_and_expires_events_older_than_an_hour() {
    let expired = 100000 - 3600;
    let fresh = opened(2, 22, expired + 1);
    let held_back = opened(3, 33, 99000);
    let mut measured = spec(4, 44, expired - 5);
    measured["duration"] = json!(6000);
    let mut timed = opened(4, 44, expired - 5);
    timed.duration = Some(6000);
    let output = run(vec![
        json!([
            "save",
            [
                spec(1, 11, expired),
                spec(2, 22, expired + 1),
                held(3, 33, 99000),
                measured
            ]
        ]),
        json!(["reply", [words(&[YES])]]),
        json!(["start", 0.05, 0.05]),
        json!(["waitRequests", 1]),
        json!(["outboxUntil", 0]),
        json!(["count"]),
    ]);
    assert_eq!(output["trace"], json!([[], 1, {"ids": []}]));
    assert_eq!(
        output["requests"],
        json!([batch(&[&fresh, &held_back, &timed])])
    );
}

#[test]
fn held_events_wait_for_release_drop_or_the_hour_limit() {
    let mut released = opened(2, 22, 99000);
    released.duration = Some(750);
    let mut untimed = opened(3, 33, 99000);
    untimed.duration = None;
    let plain = opened(4, 44, 99000);
    let mut ended = opened(5, 55, 96400);
    ended.duration = Some(3_600_000);
    let mut ticking = opened(6, 66, 96402);
    ticking.duration = Some(3_600_000);
    let output = run(vec![
        json!([
            "reply",
            [words(&[YES]), words(&[YES]), words(&[YES]), words(&[YES])]
        ]),
        json!(["start", 0.5, 0.05]),
        json!(["enqueue", held(1, 11, 99000)]),
        json!(["enqueue", held(2, 22, 99000)]),
        json!(["enqueue", held(3, 33, 99000)]),
        json!(["enqueue", spec(4, 44, 99000)]),
        json!(["waitRequests", 1]),
        json!(["outboxUntil", 3]),
        json!(["drop", 11]),
        json!(["drop", 44]),
        json!(["release", 99, 1]),
        json!(["release", 22, 750]),
        json!(["release", 33, null]),
        json!(["release", 22, 1]),
        json!(["waitRequests", 2]),
        json!(["outboxUntil", 0]),
        json!(["enqueue", held(5, 55, 96400)]),
        json!(["enqueue", held(6, 66, 96402)]),
        json!(["waitRequests", 3]),
        json!(["outboxUntil", 1]),
        json!(["clock", 100002]),
        json!(["waitRequests", 4]),
        json!(["outboxUntil", 0]),
        json!(["count"]),
    ]);
    let waiting = |id: u32, random: i64, time: u32| {
        row(id, random, time, json!(null), json!(true), json!(null))
    };
    assert_eq!(
        output["trace"],
        json!([
            [waiting(1, 11, 99000), waiting(2, 22, 99000), waiting(3, 33, 99000)],
            [],
            [waiting(6, 66, 96402)],
            [],
            4,
            {"ids": []}
        ])
    );
    assert_eq!(
        output["requests"],
        json!([
            batch(&[&plain]),
            batch(&[&released, &untimed]),
            batch(&[&ended]),
            batch(&[&ticking])
        ])
    );
}

#[test]
fn unreadable_or_unwritable_outbox_delays_delivery_without_losing_events() {
    let time = 99000;
    let first = opened(1, 101, time);
    let second = opened(2, 102, time);
    let output = run(vec![
        json!(["directory"]),
        json!(["reply", [words(&[YES])]]),
        json!(["start", 0.05, 0.05]),
        json!(["enqueue", spec(1, 101, time)]),
        json!(["settle", 0.3]),
        json!(["count"]),
        json!(["restore"]),
        json!(["waitRequests", 1]),
        json!(["outboxUntil", 0]),
        json!(["stop"]),
        json!(["missingParent"]),
        json!(["reply", [words(&[YES])]]),
        json!(["start", 0.05, 0.05]),
        json!(["enqueue", spec(2, 102, time)]),
        json!(["settle", 0.3]),
        json!(["count"]),
        json!(["createParent"]),
        json!(["waitRequests", 2]),
        json!(["outboxUntil", 0]),
    ]);
    assert_eq!(output["trace"], json!([0, [], 1, [], {"ids": []}]));
    assert_eq!(
        output["requests"],
        json!([batch(&[&first]), batch(&[&second])])
    );
}

#[test]
fn every_action_and_attribution_has_its_own_wire_fields_and_log_line() {
    let time = 99000;
    let actions: [(&[&str], &str, Option<&str>); 9] = [
        (&["forward", "copy_link"], "forward", Some("copy_link")),
        (&["openLink", "in_app"], "open_link", Some("in_app")),
        (&["openMedia", "round"], "open_media", Some("round")),
        (&["hideChannel"], "hide_channel", None),
        (&["openChannel"], "open_channel", None),
        (&["openPost"], "open_post", None),
        (&["openInstantView"], "open_iv", None),
        (&["expand"], "expand", None),
        (&["listView"], "list_view", None),
    ];
    let mut steps = vec![];
    let mut specs = vec![];
    let mut events = vec![];
    let mut lines = vec![];
    for (index, (input, name, kind)) in actions.iter().enumerate() {
        let id = if index == 3 || index == 4 {
            0
        } else {
            index as u32 + 1
        };
        let random = index as i64 + 500;
        let rich = index == 0;
        let attribution = if rich {
            json!([9_007_199_254_740_997i64, 3, "neighbour"])
        } else if index == 1 {
            json!([null, 4, "cut"])
        } else {
            json!(null)
        };
        specs.push(json!({"peer": CHANNEL, "id": id, "action": input, "surface": "channel_rec", "time": time, "random": random, "attribution": attribution, "duration": if rich { json!(1500) } else { json!(null) }, "held": true}));
        events.push(Event {
            peer: myself(),
            id,
            action: name,
            kind: *kind,
            surface: "channel_rec",
            recommendation: rich.then_some((9_007_199_254_740_997, 3)),
            role: match index {
                0 => Some("neighbour"),
                1 => Some("cut"),
                _ => None,
            },
            duration: rich.then_some(1500),
            time,
            random,
        });
        let slate = if rich { "9007199254740997#3" } else { "-#0" };
        let role = match index {
            0 => "neighbour",
            1 => "cut",
            _ => "-",
        };
        let shown = kind.map(|k| format!("({k})")).unwrap_or_default();
        let measured = if rich { " 1500ms" } else { "" };
        lines.push(format!(
            "{name}{shown} 70:{id} channel_rec {slate} {role}{measured} @{time} rid={random}"
        ));
    }
    let invalid = |id: i32, action: &[&str], random: i64| json!(["valid", {"peer": CHANNEL, "id": id, "action": action, "surface": "feed", "time": time, "random": random}]);
    steps.extend([
        invalid(0, &["openPost"], 1),
        invalid(-1, &["hideChannel"], 1),
        invalid(1, &["openPost"], 0),
        invalid(0, &["openChannel"], 1),
    ]);
    steps.push(json!(["save", specs]));
    steps.push(json!(["reply", [words(&[YES])]]));
    steps.push(json!(["start", 0.05, 0.05]));
    steps.push(json!(["waitRequests", 1]));
    steps.push(json!(["available"]));
    steps.push(json!(["offset"]));
    steps.push(json!([
        "once",
        ["forward", "external"],
        [false, true, true]
    ]));
    steps.push(json!(["once", ["expand"], [false, false]]));
    steps.push(json!([
        "mediaKinds",
        ["image", "location", "sticker", "voice", "round", "gif", "video", "document"]
    ]));
    let output = run(steps);
    let sent: Vec<_> = events.iter().collect();
    assert_eq!(output["requests"], json!([batch(&sent)]));
    assert_eq!(lines.len(), 9);
    assert_eq!(
        output["trace"],
        json!([
            false,
            false,
            false,
            true,
            true,
            0,
            ["forward(TelegramCore.EngineFeedForwardKind.external)"],
            [],
            ["photo", null, null, "voice", "round", "gif", "video", "document"],
            {"ids": []}
        ])
    );
}

fn random_of(request: &Value, events: &[Event]) -> Bytes {
    let bytes: Vec<u8> = serde_json::from_value(request.clone()).unwrap();
    let mut expected = words(&[0xe4a2d5d0, VECTOR, events.len() as u32]);
    let mut events = events.to_vec();
    for event in &mut events {
        let length = wire(event).len();
        let end = expected.len() + length;
        event.random = i64::from_le_bytes(bytes[end - 8..end].try_into().unwrap());
        assert_ne!(event.random, 0);
        expected.extend(wire(event));
    }
    expected
}

fn now() -> u32 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as u32
}

fn channel_peer(id: u32) -> Bytes {
    words(&[0x27bcbbfc, id, 0, id + 2000, 0])
}

#[test]
fn account_outbox_resolves_peers_and_forwarded_posts_name_their_source_channel() {
    let time = now();
    let group: [i64; 2] = [2, 80];
    let bare: [i64; 2] = [2, 90];
    let source = |post: u32| json!([CHANNEL, post]);
    let chat: [i64; 2] = [0, 7];
    let forward = |id: u32, origin: Value, message: Value| json!({"id": [chat, id], "forward": {"source": origin, "message": message}});
    let mut via_report =
        json!({"peer": bare, "id": 6, "action": ["openPost"], "surface": "story", "time": time});
    via_report["via"] = json!([chat, 5]);
    let output = run(vec![
        json!(["users", [7]]),
        json!(["channels", [{"peer": CHANNEL, "hash": 2070}, {"peer": group, "hash": 2080, "group": true}, {"peer": bare}]]),
        json!([
            "messages",
            [
                forward(1, json!(null), source(41)),
                forward(2, json!(CHANNEL), source(42)),
                forward(3, json!(null), json!([group, 43])),
                forward(4, json!(null), json!([chat, 44])),
                forward(5, json!(null), json!([bare, 45])),
                forward(6, json!(null), json!([CHANNEL, 46, 1])),
                forward(7, json!(null), json!(null)),
                forward(8, json!(group), source(48)),
                forward(9, json!(null), json!([[2, 404], 49]))
            ]
        ]),
        json!(["forwarded", [chat, 1], ["openPost"], "chat"]),
        json!(["forwarded", [chat, 2], ["expand"], "saved"]),
        json!(["forwarded", [chat, 3], ["openPost"], "bot"]),
        json!(["forwarded", [chat, 4], ["openPost"], "group"]),
        json!(["forwarded", [chat, 6], ["openPost"], "discussion"]),
        json!(["forwarded", [chat, 7], ["openPost"], "chat"]),
        json!(["forwarded", [chat, 8], ["openPost"], "chat"]),
        json!(["forwarded", [chat, 9], ["openPost"], "chat"]),
        json!(["forwarded", [chat, 404], ["openPost"], "chat"]),
        json!(["forwarded", [chat, 1], ["openPost"], "feed"]),
        json!(["report", {"peer": CHANNEL, "id": 0, "action": ["openPost"], "surface": "feed", "time": time}]),
        json!(["report", via_report]),
        json!(["reply", [words(&[YES])]]),
        json!(["waitRequests", 1]),
        json!(["accountOutboxUntil", 0]),
        json!(["count"]),
    ]);
    let event = |peer: Bytes, id: u32, action: &'static str, surface: &'static str| Event {
        peer,
        id,
        action,
        surface,
        time,
        ..Event::default()
    };
    let from_message = [
        words(&[0xbd2a0840]),
        words(&[0xdde8a54c, 7, 0, 1007, 0]),
        words(&[5, 90, 0]),
    ]
    .concat();
    let ids = output["trace"].as_array().unwrap().last().unwrap()["ids"].clone();
    assert_eq!(ids[0], json!(null));
    assert!(ids[1].as_i64().unwrap() > 0);
    assert_eq!(output["trace"][0], json!([]));
    assert_eq!(output["trace"][1], json!(1));
    let bytes: Vec<u8> = serde_json::from_value(output["requests"][0].clone()).unwrap();
    let mut story = event(from_message, 6, "open_post", "story");
    story.random = ids[1].as_i64().unwrap();
    let mut first = event(channel_peer(70), 41, "open_post", "chat");
    let mut second = event(channel_peer(70), 42, "expand", "saved");
    let mut end = 12;
    for forwarded in [&mut first, &mut second] {
        end += wire(forwarded).len();
        forwarded.time = u32::from_le_bytes(bytes[end - 12..end - 8].try_into().unwrap());
        assert!(forwarded.time >= time && forwarded.time <= now());
        forwarded.random = i64::from_le_bytes(bytes[end - 8..end].try_into().unwrap());
        assert_ne!(forwarded.random, 0);
    }
    assert_eq!(bytes, batch(&[&first, &second, &story]));
}

#[test]
fn saved_account_outbox_is_resumed_and_an_unknown_peer_is_refused_without_sending() {
    let time = now();
    let saved = json!({"peer": CHANNEL, "id": 3, "action": ["openPost"], "surface": "feed", "time": time, "random": 77, "held": true});
    let unknown = json!({"peer": [2, 404], "id": 4, "action": ["openPost"], "surface": "feed", "time": time, "random": 78});
    let output = run(vec![
        json!(["channels", [{"peer": CHANNEL, "hash": 2070}]]),
        json!(["saveAccount", [saved, unknown]]),
        json!(["reply", [words(&[YES])]]),
        json!(["resume"]),
        json!(["waitRequests", 1]),
        json!(["accountOutboxUntil", 0]),
        json!(["count"]),
    ]);
    let mut event = opened(3, 77, time);
    event.peer = channel_peer(70);
    assert_eq!(output["requests"], json!([batch(&[&event])]));
    assert_eq!(output["trace"], json!([[], 1, {"ids": []}]));
}

#[test]
fn timed_actions_measure_only_a_prompt_cover_and_dropped_ones_are_never_sent() {
    let time = now();
    let timed = |name: &str, id: u32| json!(["timed", name, {"peer": CHANNEL, "id": id, "action": ["openPost"], "surface": "added", "time": time}]);
    let output = run(vec![
        json!(["channels", [{"peer": CHANNEL, "hash": 2070}]]),
        json!(["reply", [words(&[YES]), words(&[YES])]]),
        timed("invalid", 0),
        timed("late", 5),
        timed("never", 1),
        timed("covered", 2),
        timed("dropped", 3),
        timed("closed", 4),
        json!(["uncover", "never"]),
        json!(["end", "never"]),
        json!(["end", "never"]),
        json!(["dropTimed", "never"]),
        json!(["cover", "covered"]),
        json!(["cover", "covered"]),
        json!(["uncover", "covered"]),
        json!(["dropTimed", "dropped"]),
        json!(["end", "dropped"]),
        json!(["cover", "closed"]),
        json!(["end", "closed"]),
        json!(["report", {"peer": CHANNEL, "id": 8, "action": ["openPost"], "surface": "added", "time": time, "held": true}]),
        json!(["report", {"peer": CHANNEL, "id": 9, "action": ["openPost"], "surface": "added", "time": time, "held": true}]),
        json!(["dropEvent", 0]),
        json!(["releaseEvent", 1, 25]),
        json!(["settle", 2.1]),
        json!(["cover", "late"]),
        json!(["waitRequests", 2]),
        json!(["accountOutboxUntil", 0]),
        json!(["count"]),
    ]);
    let trace = output["trace"].as_array().unwrap();
    assert_eq!(
        trace[..6],
        [false, true, true, true, true, true].map(|x| json!(x))
    );
    assert_eq!(trace[6], json!([]));
    assert_eq!(trace[7], json!(2));
    let bytes: Vec<u8> = serde_json::from_value(output["requests"][0].clone()).unwrap();
    let event = |id: u32, duration: Option<u32>| Event {
        peer: channel_peer(70),
        id,
        action: "open_post",
        surface: "added",
        duration,
        time,
        ..Event::default()
    };
    let mut events = vec![
        event(1, None),
        event(2, Some(0)),
        event(4, Some(0)),
        event(9, Some(25)),
    ];
    let mut end = 12;
    for (index, event) in events.iter_mut().enumerate() {
        end += wire(event).len();
        if index == 1 || index == 2 {
            let measured = u32::from_le_bytes(bytes[end - 16..end - 12].try_into().unwrap());
            assert!(measured < 2000);
            event.duration = Some(measured);
        }
    }
    assert_eq!(bytes, random_of(&output["requests"][0], &events));
    assert_eq!(
        serde_json::from_value::<Vec<u8>>(output["requests"][1].clone()).unwrap(),
        random_of(&output["requests"][1], &[event(5, None)])
    );
}

#[test]
fn chat_list_views_report_each_post_once_per_account_after_two_still_seconds() {
    let a = json!([CHANNEL, 1]);
    let b = json!([CHANNEL, 2]);
    let before = now();
    let output = run(vec![json!([
        "viewTracker",
        4100,
        [
            [0, [a], 10.0],
            [0, [a], 11.0],
            [0, [b], 11.5],
            [0, null, 13.5],
            [0, [], 14.0],
            [0, [a, b], 20.0],
            [0, null, 23.25],
            [1, [b], 30.0],
            [1, null, 32.0]
        ]
    ])]);
    let after = now();
    let trace = output["trace"].as_array().unwrap();
    for index in [0, 1, 2, 4, 5] {
        assert_eq!(trace[index], json!([]));
    }
    let time = |index: usize| {
        let value = trace[index][0][3].as_u64().unwrap() as u32;
        assert!(value >= before && value <= after);
        value
    };
    assert_eq!(trace[3], json!([[70, 2, 2000, time(3)]]));
    assert_eq!(trace[6], json!([[70, 1, 3250, time(6)]]));
    assert_eq!(trace[7], json!([]));
    assert_eq!(trace[8], json!([["other", 2, 2000]]));
}
