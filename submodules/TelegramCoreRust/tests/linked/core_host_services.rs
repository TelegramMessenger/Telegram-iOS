use serde_json::{json, Value};

const DIFFERENCE: &str = "updates.getDifference";
const CHANNEL_DIFFERENCE: &str = "updates.getChannelDifference";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const MENTIONS: &str = "messages.getUnreadMentions";
const REACTIONS: &str = "messages.readReactions";
const FORUM_TOPICS: &str = "messages.getForumTopicsByID";
const APP_CONFIG: &str = "help.getAppConfig";
const TERMS: &str = "help.getTermsOfServiceUpdate";
const PROMO: &str = "help.getPromoData";
const RECENT: &str = "messages.getRecentReactions";
const AVAILABLE: &str = "messages.getAvailableReactions";
const REFRESHES: [&str; 5] = [APP_CONFIG, TERMS, PROMO, RECENT, AVAILABLE];
const VECTOR: u32 = 0x1cb5c415;
const GIFS: &str = "savedGifs";
const STICKERS: &str = "installedStickers";
const APP_LOG: &str = "appLog";
const NO_PEER: [u64; 2] = [0, 0];

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn ok(parts: &[u32]) -> Value {
    json!({"ok": words(parts)})
}

fn error(code: i32, text: &str) -> Value {
    json!({"error": [code, text]})
}

fn internal() -> Value {
    error(500, "INTERNAL")
}

fn empty_difference() -> Value {
    ok(&[0x5d75a138, 100, 1])
}

fn user(id: u32) -> [u32; 5] {
    [0xdde8a54c, id, 0, id + 1000, 0]
}

fn channel(id: u32) -> [u32; 5] {
    [0x27bcbbfc, id, 0, id + 1000, 0]
}

fn peer_dialogs(peers: &[[u32; 5]]) -> Vec<u8> {
    let mut parts = vec![0xe470bcfd, VECTOR, peers.len() as u32];
    for peer in peers {
        parts.push(0xfcaafeb7);
        parts.extend(peer);
    }
    words(&parts)
}

fn sent(method: &str, payloads: &[Vec<u8>]) -> Value {
    json!([method, payloads])
}

fn requests(method: &str) -> Value {
    json!({"op": "requests", "method": method})
}

fn wait_requests(method: &str, count: u64) -> Value {
    json!({"op": "waitRequests", "method": method, "count": count})
}

fn wait_log(event: &str, count: u64) -> Value {
    json!({"op": "waitLog", "event": event, "count": count})
}

fn count(method: &str) -> Value {
    json!({"op": "count", "method": method})
}

fn sleep(ms: u64) -> Value {
    json!({"op": "sleep", "ms": ms})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn mark(name: &str) -> Value {
    json!({"op": "mark", "name": name})
}

fn log_count(tag: &str) -> Value {
    json!({"op": "logCount", "tag": tag, "peer": NO_PEER})
}

fn outbox(tag: &str, entries: Value) -> Value {
    json!({"op": "outbox", "tag": tag, "peer": NO_PEER, "entries": entries})
}

fn stop_outbox(tag: &str) -> Value {
    json!({"op": "stopOutbox", "tag": tag})
}

fn log(tag: &str, count: u64) -> Value {
    json!({"tag": tag, "peer": NO_PEER, "count": count})
}

fn connected(value: bool) -> Value {
    json!({"op": "connected", "value": value})
}

fn foreground(value: bool) -> Value {
    json!({"op": "foreground", "value": value})
}

fn ids(name: &str, ids: &[u64]) -> Value {
    json!({"op": name, "ids": ids})
}

fn counters(keys: &[[u64; 3]]) -> Value {
    json!({"op": "counters", "id": 1, "keys": keys})
}

fn context_counters(id: u64, keys: Value) -> Value {
    json!({"op": "counters", "id": id, "keys": keys})
}

fn refresh() -> Value {
    json!({"op": "refresh", "entries": [
        "appConfiguration", "termsOfService", "promoData", "recentReactions", "availableReactions"
    ]})
}

fn refresh_due(entry: &str) -> Value {
    json!({"op": "refreshDue", "entry": entry})
}

fn refresh_counts() -> Vec<Value> {
    REFRESHES.iter().map(|method| count(method)).collect()
}

fn refreshed(counts: [u64; 5]) -> Vec<Value> {
    REFRESHES
        .iter()
        .zip(counts)
        .map(|(method, count)| json!(format!("{method}:{count}")))
        .collect()
}

fn check_hosts(mut spec: Value, actions: Vec<Value>, expected: [Value; 2]) {
    super::require_linked_backend();
    spec["actions"] = Value::Array(actions);
    let inputs = [false, true].map(|single| {
        let mut input = spec.clone();
        input["single"] = json!(single);
        input
    });
    let outputs = crate::common::batch("linked-core_host_services", &inputs);
    for ((single, output), expected) in [false, true].into_iter().zip(outputs).zip(expected) {
        assert_eq!(output, expected, "single machine {single}");
    }
}

fn check(spec: Value, actions: Vec<Value>, expected: Value) {
    check_hosts(spec, actions, [expected.clone(), expected]);
}

#[test]
fn an_outbox_entry_leaves_the_log_when_done_or_refused_and_a_transient_error_runs_it_again() {
    let entry = |index: u64| outbox(GIFS, json!([{"index": index}]));
    check(
        json!({
            "outcomes": ["ok", "definite", "transient", "ok"],
            "seed": {"log": [log(GIFS, 3)]}
        }),
        vec![
            log_count(GIFS),
            op("startOthers"),
            entry(0),
            wait_log("run:[0]", 1),
            sleep(200),
            log_count(GIFS),
            entry(1),
            wait_log("run:[1]", 1),
            sleep(200),
            log_count(GIFS),
            entry(2),
            wait_log("run:[2]", 2),
            sleep(200),
            log_count(GIFS),
        ],
        json!([
            ["log", [0, 1, 2]],
            "run:[0]",
            ["log", [1, 2]],
            "run:[1]",
            ["log", [2]],
            "run:[2]",
            "run:[2]",
            ["log", []]
        ]),
    );
}

#[test]
fn a_hung_run_is_cancelled_with_its_entry_or_feed_and_an_app_log_waits_for_a_flush() {
    check(
        json!({
            "cap": 100,
            "replies": {DIFFERENCE: [empty_difference()]},
            "outcomes": ["hang", "hang", "hang"],
            "seed": {"log": [log(GIFS, 2), log(APP_LOG, 1)]}
        }),
        vec![
            op("startOthers"),
            outbox(GIFS, json!([{"index": 0}])),
            wait_log("run:[0]", 1),
            sleep(100),
            outbox(GIFS, json!([])),
            wait_log("cancelled", 1),
            outbox(GIFS, json!([{"index": 1}])),
            wait_log("run:[1]", 1),
            sleep(100),
            stop_outbox(GIFS),
            wait_log("cancelled", 2),
            mark("app log"),
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            sleep(500),
            outbox(APP_LOG, json!([{"index": 0}])),
            sleep(300),
            mark("flush"),
            json!({"op": "outbox", "tag": APP_LOG, "peer": NO_PEER, "entries": [{"index": 0}], "flush": true}),
            wait_log("run:[0]", 2),
            sleep(100),
            stop_outbox(APP_LOG),
            wait_log("cancelled", 3),
        ],
        json!([
            "run:[0]",
            "cancelled",
            "run:[1]",
            "cancelled",
            "mark:app log",
            "mark:flush",
            "run:[0]",
            "cancelled"
        ]),
    );
}

#[test]
fn a_catch_up_releases_a_pull_at_the_cap_and_other_entries_only_once_idle() {
    let pull = |index: u64| outbox(GIFS, json!([{"index": index, "pull": true}]));
    check(
        json!({
            "cap": 400,
            "replies": {DIFFERENCE: [internal(), internal(), internal(), empty_difference()]},
            "seed": {"log": [log(GIFS, 2), log(STICKERS, 1)]}
        }),
        vec![
            op("startOthers"),
            pull(0),
            sleep(200),
            mark("held"),
            outbox(GIFS, json!([])),
            sleep(100),
            pull(1),
            sleep(200),
            mark("launch"),
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            wait_log("run:[1]", 1),
            count(DIFFERENCE),
            outbox(STICKERS, json!([{"index": 0}])),
            sleep(100),
            mark("catching up"),
            wait_log("run:[0]", 1),
            count(DIFFERENCE),
        ],
        json!([
            "mark:held",
            "mark:launch",
            "run:[1]",
            "updates.getDifference:2",
            "mark:catching up",
            "run:[0]",
            "updates.getDifference:4"
        ]),
    );
}

#[test]
fn an_owed_reset_is_asked_once_a_named_one_every_time_and_a_pushed_gap_polls_the_channel() {
    let private = || error(400, "CHANNEL_PRIVATE");
    check(
        json!({
            "cap": 200,
            "replies": {
                DIFFERENCE: [empty_difference(), empty_difference()],
                PEER_DIALOGS: [private(), private(), private()]
            },
            "seed": {"channels": [
                {"peer": [2, 9], "pts": 5, "owed": 7},
                {"peer": [2, 10], "pts": 5},
                {"peer": [2, 12], "pts": 5}
            ]}
        }),
        vec![
            op("launch"),
            wait_requests(PEER_DIALOGS, 1),
            op("settle"),
            ids("owed", &[9, 10]),
            wait_requests(PEER_DIALOGS, 2),
            op("settle"),
            ids("owed", &[10]),
            ids("resetNow", &[]),
            ids("resetNow", &[12]),
            wait_requests(PEER_DIALOGS, 3),
            op("settle"),
            json!({"op": "pushed", "groups": [{"kind": "channelPts", "channel": 10, "pts": 9, "count": 1}]}),
            wait_requests(CHANNEL_DIFFERENCE, 1),
            sleep(200),
            requests(PEER_DIALOGS),
            requests(CHANNEL_DIFFERENCE),
            json!({"op": "channelState", "peer": [2, 10]}),
        ],
        json!([
            "settled",
            "settled",
            "settled",
            sent(
                PEER_DIALOGS,
                &[
                    peer_dialogs(&[channel(9)]),
                    peer_dialogs(&[channel(10)]),
                    peer_dialogs(&[channel(12)])
                ]
            ),
            sent(
                CHANNEL_DIFFERENCE,
                &[words(&[
                    0x03173d78, 0, 0xf35aec28, 10, 0, 1010, 0, 0x94d42ee7, 5, 2
                ])]
            ),
            "channelPts:5"
        ]),
    );
}

#[test]
fn resets_on_the_first_page_are_asked_while_catching_up() {
    check(
        json!({
            "cap": 1500,
            "replies": {DIFFERENCE: [internal()]},
            "seed": {"channels": [{"peer": [2, 9], "pts": 5}, {"peer": [2, 10], "pts": 5}]}
        }),
        vec![
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            ids("resetNow", &[9]),
            json!({"op": "askResets", "ids": [10, 10], "tops": [{"id": 10, "message": 50, "date": 500}]}),
            wait_requests(PEER_DIALOGS, 1),
            sleep(200),
            op("priority"),
            count(PEER_DIALOGS),
            wait_requests(PEER_DIALOGS, 2),
            op("priority"),
            requests(PEER_DIALOGS),
        ],
        json!([
            "held:true phase:catchingUp caps:0",
            "messages.getPeerDialogs:2",
            "held:true phase:catchingUp caps:0",
            sent(
                PEER_DIALOGS,
                &[peer_dialogs(&[channel(9)]), peer_dialogs(&[channel(10)])]
            )
        ]),
    );
}

#[test]
fn named_resets_past_the_first_twenty_wait_for_the_release() {
    let named: Vec<u64> = (101..123).collect();
    let channels: Vec<Value> = named
        .iter()
        .map(|id| json!({"peer": [2, id], "pts": 5}))
        .collect();
    let tops: Vec<Value> = named
        .iter()
        .map(|id| json!({"id": id, "message": 1, "date": 1000 - id}))
        .collect();
    let payloads: Vec<Vec<u8>> = (101..123).map(|id| peer_dialogs(&[channel(id)])).collect();
    check(
        json!({
            "cap": 2000,
            "replies": {
                DIFFERENCE: [internal()],
                PEER_DIALOGS: vec![error(400, "CHANNEL_PRIVATE"); 22]
            },
            "seed": {"channels": channels}
        }),
        vec![
            op("launch"),
            wait_requests(DIFFERENCE, 2),
            json!({"op": "askResets", "ids": named, "tops": tops}),
            wait_requests(PEER_DIALOGS, 20),
            sleep(500),
            count(PEER_DIALOGS),
            op("priority"),
            wait_requests(PEER_DIALOGS, 22),
            op("priority"),
            requests(PEER_DIALOGS),
        ],
        json!([
            "messages.getPeerDialogs:20",
            "held:true phase:catchingUp caps:0",
            "held:false phase:catchingUp caps:1",
            sent(PEER_DIALOGS, &payloads)
        ]),
    );
}

#[test]
fn counters_confirm_in_a_batch_then_singly_and_fills_and_read_alls_retry_transient_errors() {
    let read_alls = || json!({"op": "readAlls", "kind": 2, "entries": [{"key": [0, 8, 2], "index": 0, "version": 1}]});
    let mentions = words(&[
        0xf107e790, 0, 0xdde8a54c, 7, 0, 1007, 0, 1, 0xffffff9c, 100, 101, 0,
    ]);
    let reactions = words(&[0x9ec44f93, 0, 0xdde8a54c, 8, 0, 1008, 0]);
    let both = peer_dialogs(&[user(7), user(8)]);
    check(
        json!({
            "seed": {
                "users": [7, 8],
                "counterHoles": [{"key": [0, 7, 1], "upper": 100, "count": 3}],
                "readAllLog": [{"peer": [0, 8], "maxId": 50, "version": 1}]
            },
            "replies": {
                PEER_DIALOGS: [internal(), error(400, "PEER_ID_INVALID")],
                MENTIONS: [internal(), ok(&[0x1d73e7ea, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0])],
                REACTIONS: [internal(), ok(&[0xb45c69d1, 20, 1, 0])]
            }
        }),
        vec![
            op("startOthers"),
            counters(&[[0, 7, 1], [0, 8, 2]]),
            wait_requests(PEER_DIALOGS, 4),
            json!({"op": "fill", "id": 1, "key": [0, 7, 1], "range": [1, 100]}),
            wait_log("filled:1", 1),
            count(MENTIONS),
            read_alls(),
            wait_requests(REACTIONS, 2),
            sleep(300),
            read_alls(),
            sleep(300),
            counters(&[]),
            sleep(100),
            op("stop"),
            requests(PEER_DIALOGS),
            requests(MENTIONS),
            requests(REACTIONS),
        ],
        json!([
            "filled:1",
            "messages.getUnreadMentions:2",
            sent(
                PEER_DIALOGS,
                &[
                    both.clone(),
                    both,
                    peer_dialogs(&[user(7)]),
                    peer_dialogs(&[user(8)])
                ]
            ),
            sent(MENTIONS, &[mentions.clone(), mentions]),
            sent(REACTIONS, &[reactions.clone(), reactions])
        ]),
    );
}

#[test]
fn four_refreshes_run_at_once_and_a_fifth_waits_for_a_lease_to_run_out() {
    let mut actions = vec![
        refresh(),
        op("launch"),
        wait_requests(APP_CONFIG, 1),
        sleep(100),
    ];
    actions.extend(refresh_counts());
    actions.push(wait_requests(RECENT, 1));
    actions.extend(refresh_counts());
    let mut expected = refreshed([1, 1, 1, 0, 1]);
    expected.extend(refreshed([1, 1, 1, 1, 1]));
    check(
        json!({
            "cap": 200,
            "refreshScale": 0.02,
            "replies": {DIFFERENCE: [empty_difference(), empty_difference()]}
        }),
        actions,
        Value::Array(expected),
    );
}

#[test]
fn a_refresh_lease_does_not_run_out_while_offline() {
    let mut actions = vec![
        refresh(),
        op("launch"),
        wait_requests(APP_CONFIG, 1),
        sleep(100),
        connected(false),
        sleep(1000),
    ];
    actions.extend(refresh_counts());
    actions.push(connected(true));
    actions.push(wait_requests(RECENT, 1));
    actions.extend(refresh_counts());
    let mut expected = refreshed([1, 1, 1, 0, 1]);
    expected.extend(refreshed([1, 1, 1, 1, 1]));
    check(
        json!({
            "cap": 100,
            "refreshScale": 0.02,
            "replies": {DIFFERENCE: [empty_difference()]}
        }),
        actions,
        Value::Array(expected),
    );
}

#[test]
fn a_return_to_foreground_after_the_wall_clock_passed_ends_leases_only_on_the_separate_host() {
    let mut actions = vec![
        refresh(),
        op("launch"),
        wait_requests(APP_CONFIG, 1),
        sleep(100),
        foreground(true),
        sleep(100),
        json!({"op": "advance", "seconds": 100}),
        sleep(200),
    ];
    actions.extend(refresh_counts());
    actions.extend([foreground(false), foreground(true), sleep(800)]);
    actions.extend(refresh_counts());
    let expected = [[1, 1, 1, 1, 1], [1, 1, 1, 0, 1]].map(|after| {
        let mut events = refreshed([1, 1, 1, 0, 1]);
        events.extend(refreshed(after));
        Value::Array(events)
    });
    check_hosts(
        json!({"cap": 300, "replies": {DIFFERENCE: [empty_difference()]}}),
        actions,
        expected,
    );
}

#[test]
fn a_refused_refresh_frees_its_slot_and_due_again_waits_for_one() {
    let mut actions = vec![
        refresh(),
        op("launch"),
        wait_requests(RECENT, 1),
        sleep(100),
    ];
    actions.extend(refresh_counts());
    actions.extend([refresh_due("appConfiguration"), sleep(100)]);
    actions.extend(refresh_counts());
    actions.push(wait_requests(APP_CONFIG, 2));
    actions.extend(refresh_counts());
    actions.push(requests(APP_CONFIG));
    let mut expected = refreshed([1, 1, 1, 1, 1]);
    expected.extend(refreshed([1, 1, 1, 1, 1]));
    expected.extend(refreshed([2, 1, 1, 1, 1]));
    expected.push(sent(
        APP_CONFIG,
        &[words(&[0x61e3f854, 0]), words(&[0x61e3f854, 0])],
    ));
    check(
        json!({
            "cap": 100,
            "refreshScale": 0.1,
            "replies": {DIFFERENCE: [empty_difference()], APP_CONFIG: [error(400, "REFUSED")]}
        }),
        actions,
        Value::Array(expected),
    );
}

#[test]
fn an_extension_runs_no_outbox_or_counters_and_ends_a_counter_fill_at_once() {
    check(
        json!({
            "extension": true,
            "seed": {
                "users": [7],
                "log": [log(GIFS, 1)],
                "counterHoles": [{"key": [0, 7, 1], "upper": 100, "count": 3}]
            }
        }),
        vec![
            op("startOthers"),
            outbox(GIFS, json!([{"index": 0}])),
            stop_outbox(GIFS),
            counters(&[[0, 7, 1]]),
            json!({"op": "fill", "id": 2, "key": [0, 7, 1], "range": [1, 100]}),
            mark("filled"),
            json!({"op": "readAlls", "kind": 2, "entries": [{"key": [0, 7, 2], "index": 0, "version": 1}]}),
            sleep(300),
            log_count(GIFS),
            count(PEER_DIALOGS),
            count(MENTIONS),
            count(REACTIONS),
        ],
        json!([
            "filled:2",
            "mark:filled",
            ["log", [0]],
            "messages.getPeerDialogs:0",
            "messages.getUnreadMentions:0",
            "messages.readReactions:0"
        ]),
    );
}

#[test]
fn a_chat_confirmation_waits_for_a_running_topic_confirmation_of_the_same_forum() {
    let mut page = ok(&[
        0xa9ce6e95, 0, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0, 1,
    ]);
    page["delay"] = json!(500);
    let by_id = words(&[0xaf0a4a08, 0x27bcbbfc, 11, 0, 1011, 0, VECTOR, 1, 30]);
    let start = |replies: Vec<Value>, rest: Vec<Value>, expected: Value| {
        let mut actions = vec![
            op("startOthers"),
            context_counters(1, json!([[2, 11, 1, 30]])),
            wait_requests(FORUM_TOPICS, 1),
            context_counters(2, json!([[2, 11, 1]])),
            sleep(200),
            count(PEER_DIALOGS),
        ];
        actions.extend(rest);
        actions.push(requests(FORUM_TOPICS));
        check(
            json!({
                "seed": {"channels": [{"peer": [2, 11], "pts": 3, "forum": true}]},
                "replies": {FORUM_TOPICS: replies}
            }),
            actions,
            expected,
        );
    };
    start(
        vec![page],
        vec![wait_requests(PEER_DIALOGS, 1), requests(PEER_DIALOGS)],
        json!([
            "messages.getPeerDialogs:0",
            sent(PEER_DIALOGS, &[peer_dialogs(&[channel(11)])]),
            sent(FORUM_TOPICS, std::slice::from_ref(&by_id))
        ]),
    );
    start(
        Vec::new(),
        vec![
            context_counters(1, json!([])),
            sleep(500),
            count(PEER_DIALOGS),
        ],
        json!([
            "messages.getPeerDialogs:0",
            "messages.getPeerDialogs:0",
            sent(FORUM_TOPICS, std::slice::from_ref(&by_id))
        ]),
    );
}

#[test]
fn a_read_all_that_ends_sends_the_next_one_still_in_the_log() {
    let history = || ok(&[0xb45c69d1, 20, 1, 0]);
    let request = words(&[0x9ec44f93, 0, 0xdde8a54c, 8, 0, 1008, 0]);
    check(
        json!({
            "seed": {"users": [8], "readAllLog": [
                {"peer": [0, 8], "maxId": 50, "version": 1},
                {"peer": [0, 8], "maxId": 60, "version": 2}
            ]},
            "replies": {REACTIONS: [history(), history()]}
        }),
        vec![
            op("startOthers"),
            json!({"op": "readAlls", "kind": 2, "entries": [{"key": [0, 8, 2], "index": 0, "version": 1}]}),
            wait_requests(REACTIONS, 2),
            sleep(300),
            requests(REACTIONS),
        ],
        json!([sent(REACTIONS, &[request.clone(), request])]),
    );
}

#[test]
fn a_push_before_the_first_state_is_dropped_while_an_owed_reset_is_kept_and_retried() {
    check(
        json!({
            "early": [
                {"op": "owed", "ids": [9]},
                {"op": "pushed", "groups": [{"kind": "channelPts", "channel": 9, "pts": 9, "count": 1}]}
            ],
            "replies": {PEER_DIALOGS: [internal(), error(400, "CHANNEL_PRIVATE")]},
            "seed": {"channels": [{"peer": [2, 9], "pts": 5}]}
        }),
        vec![
            wait_requests(PEER_DIALOGS, 2),
            sleep(300),
            count(CHANNEL_DIFFERENCE),
            requests(PEER_DIALOGS),
        ],
        json!([
            "updates.getChannelDifference:0",
            sent(
                PEER_DIALOGS,
                &[peer_dialogs(&[channel(9)]), peer_dialogs(&[channel(9)])]
            )
        ]),
    );
}
