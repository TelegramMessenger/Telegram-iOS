use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_sync", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Vec<u8> {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut result = [word(0x1cb5c415), word(items.len() as u32)].concat();
    for item in items {
        result.extend_from_slice(item);
    }
    result
}

const DATE: u32 = 2_000_000_000;

fn pushed_with_users(updates: &[Vec<u8>], users: &[Vec<u8>]) -> (Value, Value) {
    let bytes = [
        word(0x74ae4240),
        vector(updates),
        vector(users),
        vector(&[]),
        word(DATE),
        word(0),
    ]
    .concat();
    done(json!({"op":"updates","bytes":bytes}))
}

fn pushed(updates: &[Vec<u8>]) -> (Value, Value) {
    pushed_with_users(updates, &[])
}

fn reply(method: &str, bytes: Vec<u8>) -> (Value, Value) {
    done(json!({"op":"reply","method":method,"replies":[bytes]}))
}

fn refuse(method: &str) -> (Value, Value) {
    done(json!({"op":"reply","method":method,"replies":["REFUSED"]}))
}

fn difference_empty() -> (Value, Value) {
    reply(
        "updates.getDifference",
        [word(0x5d75a138), word(2), word(0)].concat(),
    )
}

fn difference(other: &[Vec<u8>], qts: u32) -> Vec<u8> {
    [
        word(0xb78fca40),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(other),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(1),
        word(qts),
        word(DATE),
        word(0),
        word(0),
    ]
    .concat()
}

fn no_dialogs() -> Vec<u8> {
    [
        word(0xa749f3e5),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(1),
        word(0),
        word(2),
        word(0),
        word(0),
    ]
    .concat()
}

fn events(expected: Value) -> (Value, Value) {
    let count = expected.as_array().expect("event list").len();
    (json!({"op":"events","count":count}), expected)
}

fn watch(signals: &[&str]) -> (Value, Value) {
    done(json!({"op":"watch","signals":signals}))
}

fn launch(signals: &[&str]) -> Vec<(Value, Value)> {
    vec![
        done(json!({"op":"authorize"})),
        difference_empty(),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
        watch(signals),
    ]
}

fn requests(method: &str, payloads: Vec<Vec<u8>>) -> (Value, Value) {
    (
        json!({"op":"requests","method":method,"count":payloads.len()}),
        json!(payloads),
    )
}

fn dialogs_request(channel: i64) -> Vec<u8> {
    [
        word(0xe470bcfd),
        vector(&[[
            word(0xfcaafeb7),
            word(0x27bcbbfc),
            long(channel),
            long(channel + 2000),
        ]
        .concat()]),
    ]
    .concat()
}

fn difference_request(pts: u32, date: u32) -> Vec<u8> {
    [
        word(0x19c2f763),
        word(1),
        word(pts),
        word(10_000),
        word(date),
        word(0),
    ]
    .concat()
}

fn count(method: &str, wanted: usize) -> (Value, Value) {
    (json!({"op":"requestCount","method":method}), json!(wanted))
}

fn results(name: &str, expected: Value) -> (Value, Value) {
    let count = expected.as_array().expect("result list").len();
    (json!({"op":"results","name":name,"count":count}), expected)
}

fn user_peer(id: i64) -> Vec<u8> {
    [word(0x59511722), long(id)].concat()
}

struct Message<'a> {
    flags: u32,
    flags2: u32,
    id: u32,
    peer: i64,
    reply: Option<(u32, u32)>,
    text: &'a str,
    reaction: Option<&'a str>,
    report_until: Option<u32>,
}

fn message(value: Message) -> Vec<u8> {
    let mut result = [
        word(0xf901a47e),
        word(value.flags),
        word(value.flags2),
        word(value.id),
        user_peer(value.peer),
    ]
    .concat();
    if let Some((message_id, top_id)) = value.reply {
        result.extend([word(0xddb5ab75), word(0x12), word(message_id), word(top_id)].concat());
    }
    result.extend([word(DATE), string(value.text)].concat());
    if let Some(emoji) = value.reaction {
        result.extend(
            [
                word(0x0a339f0b),
                word(0),
                vector(&[[
                    word(0xa3d1cb80),
                    word(0),
                    word(0x1b2286b8),
                    string(emoji),
                    word(1),
                ]
                .concat()]),
            ]
            .concat(),
        );
    }
    if let Some(until) = value.report_until {
        result.extend(word(until));
    }
    result
}

fn plain(id: u32, peer: i64) -> Message<'static> {
    Message {
        flags: 0,
        flags2: 0,
        id,
        peer,
        reply: None,
        text: "hi",
        reaction: None,
        report_until: None,
    }
}

fn new_message(message: Vec<u8>, pts: u32) -> Vec<u8> {
    [word(0x1f2b0afd), message, word(pts), word(1)].concat()
}

#[test]
fn a_poll_cycle_stays_open_until_the_recorded_channel_reset_is_answered() {
    let mut steps = vec![
        done(json!({"op":"seed","channels":[5]})),
        done(json!({"op":"authorize","invalid":[[5,10,0]]})),
        difference_empty(),
        done(
            json!({"op":"hold","name":"dialogs","method":"messages.getPeerDialogs","reply":no_dialogs()}),
        ),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
    ];
    steps.push(requests(
        "messages.getPeerDialogs",
        vec![dialogs_request(5)],
    ));
    steps.push(count("messages.getPeerDialogs", 1));
    steps.push(events(json!([])));
    steps.push(done(json!({"op":"release","name":"dialogs"})));
    steps.push(events(json!([["significant"]])));
    steps.push((json!({"op":"invalidated"}), json!([])));
    steps.push(count("updates.getDifference", 1));
    run(steps);
}

#[test]
fn a_channel_reported_too_long_by_a_difference_is_reset_from_its_dialog() {
    let too_long = [word(0x54dec275), word(1), long(5), word(30)].concat();
    let mut steps = vec![
        done(json!({"op":"seed","channels":[5]})),
        done(json!({"op":"authorize"})),
        reply("updates.getDifference", difference(&[too_long], 0)),
        refuse("messages.getPeerDialogs"),
        refuse("messages.getPeerDialogs"),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
    ];
    steps.push(requests(
        "messages.getPeerDialogs",
        vec![dialogs_request(5), dialogs_request(5)],
    ));
    steps.push((json!({"op":"invalidated"}), json!([])));
    steps.push(count("updates.getChannelDifference", 0));
    run(steps);
}

#[test]
fn with_parallel_resets_off_only_the_refused_replay_records_are_reset_inline() {
    let mut steps = vec![
        done(json!({"op":"seed","channels":[5,6]})),
        done(json!({"op":"appConfig","keys":["ios_disable_parallel_channel_reset_v2"]})),
        done(json!({"op":"authorize","invalid":[[5,10,0],[6,null,7]]})),
        difference_empty(),
        refuse("messages.getPeerDialogs"),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
    ];
    steps.push(requests(
        "messages.getPeerDialogs",
        vec![dialogs_request(5)],
    ));
    steps.push(count("messages.getPeerDialogs", 1));
    steps.push((json!({"op":"invalidated"}), json!([[6, null, false]])));
    run(steps);
}

#[test]
fn a_gap_in_pushed_pts_is_waited_for_and_then_fetched_by_difference() {
    let mut steps = launch(&[]);
    steps.push(difference_empty());
    steps.push(pushed(&[[
        word(0xa20db0e5),
        vector(&[word(3)]),
        word(50),
        word(1),
    ]
    .concat()]));
    steps.push(count("updates.getDifference", 1));
    steps.push(requests(
        "updates.getDifference",
        vec![difference_request(1, 1), difference_request(1, 2)],
    ));
    steps.push((json!({"op":"state"}), json!([1, 0, 2, 0])));
    run(steps);
}

#[test]
fn one_channel_poll_applies_the_answer_and_reports_the_server_timeout() {
    let empty =
        |pts: u32, timeout: u32| [word(0x3e11affb), word(3), word(pts), word(timeout)].concat();
    run(vec![
        done(json!({"op":"seed","channels":[5]})),
        done(json!({"op":"authorize"})),
        done(json!({"op":"channelState","peer":5,"pts":10})),
        reply("updates.getChannelDifference", empty(12, 7)),
        done(json!({"op":"channelPoll","name":"poll","peer":5})),
        results("poll", json!(["completed"])),
        (json!({"op":"channelState","peer":5}), json!(12)),
        reply("updates.getChannelDifference", empty(15, 9)),
        done(json!({"op":"pollOnce","name":"once","peer":5})),
        results("once", json!([9, "completed"])),
        (json!({"op":"channelState","peer":5}), json!(15)),
        done(json!({"op":"channelPoll","name":"unknown","peer":8})),
        results("unknown", json!(["completed"])),
        count("updates.getChannelDifference", 2),
    ]);
}

#[test]
fn a_channel_poll_keeps_the_preview_bytes_that_came_inside_a_message() {
    let photo = [
        word(0xfb197a65),
        word(0),
        long(321),
        long(9),
        word(0),
        word(DATE),
        vector(&[[
            word(0x021e1ad6),
            string("s"),
            word(90),
            word(60),
            string("abc"),
        ]
        .concat()]),
        word(2),
    ]
    .concat();
    let posted = [
        word(0xf901a47e),
        word((1 << 14) | (1 << 9)),
        word(0),
        word(3),
        [word(0xa2a5371e), long(5)].concat(),
        word(DATE),
        string("photo"),
        word(0xe216eb63),
        word(1),
        photo,
    ]
    .concat();
    let answer = [
        word(0xd29de13d),
        word(1),
        word(12),
        vector(&[posted]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    run(vec![
        done(json!({"op":"seed","channels":[5]})),
        done(json!({"op":"authorize"})),
        done(json!({"op":"channelState","peer":5,"pts":10})),
        reply("updates.getChannelDifference", answer),
        reply("messages.getPeerDialogs", no_dialogs()),
        done(json!({"op":"channelPoll","name":"poll","peer":5})),
        results("poll", json!(["completed"])),
        (json!({"op":"channelState","peer":5}), json!(12)),
        (json!({"op":"cachedPhoto","photo":321}), json!([97, 98, 99])),
    ]);
}

#[test]
fn a_completion_barrier_is_retried_when_updates_arrive_during_its_round_trip() {
    let accepted = word(0x997275b5);
    let mut steps = launch(&[]);
    steps.push(done(
        json!({"op":"hold","name":"first","method":"help.test","reply":accepted}),
    ));
    steps.push(done(json!({"op":"poll","name":"barrier"})));
    steps.push(requests("help.test", vec![word(0xc0e202f7)]));
    steps.push(pushed(&[[word(0x1592b79d), long(77)].concat()]));
    steps.push(reply("help.test", accepted.clone()));
    steps.push(done(json!({"op":"release","name":"first"})));
    steps.push(results("barrier", json!([[], "completed"])));
    steps.push(count("help.test", 2));
    run(steps);
}

#[test]
fn a_confirmed_message_marked_possibly_delivered_is_deleted_for_everyone() {
    let mapped = |id: u32, random: i64| [word(0x4e90bfd6), word(id), long(random)].concat();
    let mut steps = launch(&["deleted"]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(done(
        json!({"op":"seedMessage","peer":41,"id":10,"date":DATE}),
    ));
    steps.push(done(
        json!({"op":"seedMessage","peer":41,"id":11,"date":DATE}),
    ));
    steps.push(done(
        json!({"op":"possiblyDelivered","peer":41,"random":999}),
    ));
    steps.push(pushed(&[mapped(10, 999), mapped(11, 1000)]));
    steps.push(done(
        json!({"op":"stored","peer":41,"id":10,"present":false}),
    ));
    steps.push(done(
        json!({"op":"stored","peer":41,"id":11,"present":true}),
    ));
    run(steps);
}

#[test]
fn call_extraction_ignores_updates_without_a_requested_phone_call() {
    let updates = |items: &[Vec<u8>]| {
        [
            word(0x74ae4240),
            vector(items),
            vector(&[]),
            vector(&[]),
            word(DATE),
            word(0),
        ]
        .concat()
    };
    let empty_call = [word(0xab0f6b1e), word(0x5366c915), long(1)].concat();
    run(vec![
        done(json!({"op":"authorize"})),
        (
            json!({"op":"incomingCall","bytes":updates(&[empty_call])}),
            json!([null, [null]]),
        ),
        (
            json!({"op":"incomingCall","bytes":updates(&[[word(0x20529438), long(5)].concat()])}),
            json!([null, [null]]),
        ),
    ]);
}

#[test]
fn outside_the_sync_core_the_fill_requests_answer_at_once_without_network() {
    run(vec![
        done(json!({"op":"authorize"})),
        (json!({"op":"fallbacks"}), json!([true, true, 0])),
    ]);
}

#[test]
fn an_extension_poll_waits_for_the_account_to_be_authorized() {
    run(vec![
        done(json!({"op":"unauthorized"})),
        done(json!({"op":"standalonePoll","name":"poll"})),
        count("updates.getDifference", 0),
        (json!({"op":"results","name":"poll","count":0}), json!([])),
        difference_empty(),
        done(json!({"op":"authorize"})),
        results("poll", json!([true, "completed"])),
        count("updates.getDifference", 1),
    ]);
}

#[test]
fn a_secret_queue_position_that_returns_to_zero_is_not_acknowledged() {
    let mut steps = vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"online","value":true})),
        reply("updates.getDifference", difference(&[], 2)),
        reply("messages.receivedQueue", vector(&[])),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
        requests(
            "messages.receivedQueue",
            vec![[word(0x55a5bb66), word(2)].concat()],
        ),
    ];
    steps.push(reply("updates.getDifference", difference(&[], 0)));
    steps.push(done(json!({"op":"updates","bytes":word(0xe317af7e)})));
    steps.push(events(json!([["significant"]])));
    steps.push((json!({"op":"state"}), json!([1, 0, DATE, 0])));
    steps.push(count("messages.receivedQueue", 1));
    run(steps);
}

#[test]
fn a_scheduled_message_that_went_out_is_notified_with_its_thread() {
    let sent = message(Message {
        flags: (1 << 1) | (1 << 3) | (1 << 18),
        reply: Some((5, 5)),
        ..plain(10, 41)
    });
    let mut steps = launch(&["notification"]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(reply("messages.getPeerDialogs", no_dialogs()));
    steps.push(refuse("messages.getMessages"));
    steps.push(pushed(&[new_message(sent, 2)]));
    steps.push(events(json!([[
        "notification",
        [[[[0, 41, 0, 10]], true, null]]
    ]])));
    run(steps);
}

#[test]
fn an_auth_service_notification_refreshes_the_authorization_list() {
    let notification = [
        word(0xebe46819),
        word(2),
        word(DATE),
        string("auth123"),
        string("new login"),
        word(0x3ded6320),
        vector(&[]),
    ]
    .concat();
    let mut steps = launch(&["authorizations", "configRequested"]);
    steps.push(pushed(&[notification, word(0xa229dd06)]));
    steps.push(events(json!([["authorizations"], ["configRequested"]])));
    run(steps);
}

#[test]
fn a_change_of_the_own_premium_flag_is_announced_once() {
    let own = |premium: bool| {
        let flags = 1 | 2 | (1 << 10) | if premium { 1 << 28 } else { 0 };
        [
            word(0xb1b8cc83),
            word(flags),
            word(0),
            long(1000),
            long(9),
            string("Me"),
        ]
        .concat()
    };
    let mut steps = launch(&["premium"]);
    steps.insert(0, done(json!({"op":"seed","users":[1000]})));
    steps.push(pushed_with_users(&[], &[own(true)]));
    steps.push(events(json!([["premium"]])));
    steps.push(pushed_with_users(&[], &[own(true)]));
    steps.push(events(json!([])));
    run(steps);
}

#[test]
fn an_incoming_message_that_asks_for_delivery_is_reported_to_the_server() {
    let incoming = message(Message {
        flags2: 1 << 5,
        report_until: Some(DATE),
        ..plain(10, 41)
    });
    let mut steps = launch(&[]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(reply("messages.getPeerDialogs", no_dialogs()));
    steps.push(reply("messages.reportMessagesDelivery", word(0x997275b5)));
    steps.push(pushed(&[new_message(incoming, 2)]));
    steps.push(requests(
        "messages.reportMessagesDelivery",
        vec![[
            word(0x5a6d7395),
            word(0),
            word(0xdde8a54c),
            long(41),
            long(1041),
            vector(&[word(10)]),
        ]
        .concat()],
    ));
    run(steps);
}

#[test]
fn an_incoming_conference_call_message_is_stored_and_notified() {
    let call = [
        word(0x7a800e0a),
        word(0),
        word(10),
        user_peer(41),
        word(DATE),
        word(0x2ffe2f7a),
        word(0),
        long(700),
    ]
    .concat();
    let mut steps = launch(&[]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(reply("messages.getPeerDialogs", no_dialogs()));
    steps.push(pushed(&[new_message(call, 2)]));
    steps.push(done(
        json!({"op":"stored","peer":41,"id":10,"present":true}),
    ));
    run(steps);
}

#[test]
fn a_reaction_added_by_the_other_side_to_an_own_message_is_announced() {
    let edited = message(Message {
        flags: (1 << 1) | (1 << 20),
        reaction: Some("+"),
        ..plain(10, 41)
    });
    let mut steps = launch(&["reactionEvents"]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(done(
        json!({"op":"seedMessage","peer":41,"id":10,"date":DATE}),
    ));
    steps.push(pushed(&[
        [word(0xe40370a3), edited, word(2), word(1)].concat()
    ]));
    steps.push(events(json!([[
        "reactionEvents",
        [[[0, 41], [0, 41, 0, 10], "+"]]
    ]])));
    run(steps);
}

#[test]
fn a_second_watcher_of_a_web_preview_shares_the_first_subscription() {
    let mut steps = launch(&[]);
    steps.push(done(json!({"op":"watchWebpage","id":500,"name":"first"})));
    steps.push(done(json!({"op":"watchWebpage","id":500,"name":"second"})));
    steps.push(events(json!([])));
    run(steps);
}

#[cfg(target_os = "macos")]
#[cfg_attr(telegram_core_simulator, ignore = "macOS transcription API")]
#[test]
fn a_pushed_transcription_is_published_on_the_desktop() {
    assert_eq!(super::reference_platform(), "macos");
    let update = [word(0xc989bb31), word(0), long(88), string("words")].concat();
    let mut steps = launch(&["transcription"]);
    steps.push(pushed(&[update]));
    steps.push(events(json!([["transcription", 88, "words", false]])));
    run(steps);
}
