use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_state", &[json!({"steps":inputs})]);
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

fn pushed(updates: &[Vec<u8>]) -> (Value, Value) {
    let bytes = [
        word(0x74ae4240),
        vector(updates),
        vector(&[]),
        vector(&[]),
        word(DATE),
        word(0),
    ]
    .concat();
    done(json!({"op":"updates","bytes":bytes}))
}

fn difference_empty() -> (Value, Value) {
    let bytes = [word(0x5d75a138), word(2), word(0)].concat();
    done(json!({"op":"reply","method":"updates.getDifference","replies":[bytes]}))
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

fn service_notification(popup: bool, kind: &str, text: &str) -> Vec<u8> {
    [
        word(0xebe46819),
        word(popup as u32),
        string(kind),
        string(text),
        word(0x3ded6320),
        vector(&[]),
    ]
    .concat()
}

#[test]
fn a_reset_launches_the_account_and_finishes_one_poll_cycle() {
    run(vec![
        done(json!({"op":"authorize"})),
        difference_empty(),
        watch(&[
            "updating",
            "updatingChatList",
            "launched",
            "significant",
            "terms",
            "appUpdate",
            "birthdays",
        ]),
        events(json!([
            ["updating", true],
            ["updatingChatList", true],
            ["launched", false],
            ["terms", null],
            ["appUpdate", null],
            ["birthdays", []]
        ])),
        done(json!({"op":"reset"})),
        events(json!([
            ["launched", true],
            ["updating", false],
            ["updatingChatList", false],
            ["significant"]
        ])),
        (json!({"op":"state"}), json!([1, 0, 2, 0])),
        (
            json!({"op":"requestCount","method":"updates.getDifference"}),
            json!(1),
        ),
    ]);
}

#[test]
fn pushed_updates_without_pts_publish_their_events_in_dispatch_order() {
    let mut steps = launch(&[
        "reaction",
        "alert",
        "dismiss",
        "join",
        "external",
        "authorizations",
        "deleted",
        "notification",
        "stars",
        "ton",
        "revenue",
        "threadRead",
        "sentScheduled",
    ]);
    steps.insert(
        0,
        done(json!({"op":"seed","users":[41, 43],"channels":[5],"groups":[6]})),
    );
    let join = [
        word(0xbdac7e70),
        word(0x59511722),
        long(41),
        long(42),
        word(0xae152a69),
    ]
    .concat();
    let stars = [word(0x4e80a379), word(0xbbb6b4a3), long(150), word(5)].concat();
    let ton = [word(0x4e80a379), word(0x74aee3e0), long(7_000)].concat();
    let amount = |value: i64| [word(0xbbb6b4a3), long(value), word(0)].concat();
    let revenue = [
        word(0xa584b019),
        word(0x59511722),
        long(43),
        word(0xfebe5491),
        word(3),
        amount(1),
        amount(2),
        amount(3),
        word(99),
    ]
    .concat();
    steps.push(pushed(&[
        service_notification(true, "AUTH_KEY_DROP_DUPLICATE", "bye"),
        service_notification(true, "INFO", "hello"),
        [word(0x1592b79d), long(77)].concat(),
        join,
        [word(0x635b4c09), long(5)].concat(),
        [word(0xf89a6a4e), long(6)].concat(),
        [word(0x8951abef), word(0), long(9)].concat(),
        stars,
        ton,
        revenue,
        [word(0x695c9e7c), long(5), word(3), word(8)].concat(),
    ]));
    steps.push(done(json!({"op":"pause"})));
    steps.push((
        json!({"op":"requestCount","method":"updates.getDifference"}),
        json!(1),
    ));
    steps.push((
        json!({"op":"requestCount","method":"updates.getChannelDifference"}),
        json!(0),
    ));
    steps.push(events(json!([
        ["reaction", []],
        ["alert", [["bye", true], ["hello", false]]],
        ["dismiss", [77]],
        ["join", [[[0, 41], 42, "approved"]]],
        ["external", [[1, 6], [2, 5]]],
        ["notification", []],
        ["stars", [[1000, 150, 5]]],
        ["ton", [[1000, 7000, 0]]],
        ["revenue", [[43, 1, 2, 3, true, 99]]],
        ["threadRead", [], [[2, 5, 3, 8]]]
    ])));
    run(steps);
}

fn get_difference(date: u32) -> Vec<u8> {
    [
        word(0x19c2f763),
        word(1),
        word(1),
        word(10_000),
        word(date),
        word(0),
    ]
    .concat()
}

fn extension_difference(pts: u32) -> Vec<u8> {
    [
        word(0x19c2f763),
        word(1),
        word(pts),
        word(10_000),
        word(i32::MAX as u32),
        word(0),
    ]
    .concat()
}

fn user_peer(id: i64) -> Vec<u8> {
    [word(0x59511722), long(id)].concat()
}

#[test]
fn payment_call_and_story_updates_publish_after_the_notification_step() {
    let mut steps = launch(&[
        "notification",
        "tonConnect",
        "walletState",
        "agent",
        "auction",
        "myAuction",
        "participants",
        "callMessages",
        "story",
        "sentScheduled",
    ]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    let call = [word(0xd8aa840f), long(1000), long(1)].concat();
    let finished = [word(0x972dabbf), word(0), word(1), word(2), long(500)].concat();
    let user_state = [
        word(0x2eeed1c4),
        word(1),
        long(300),
        word(5),
        long(100),
        user_peer(41),
        word(2),
    ]
    .concat();
    let group_message = [
        word(0x1a8afc7e),
        word(0),
        word(1),
        user_peer(41),
        word(DATE),
        word(0x751f3146),
        string("hi"),
        vector(&[]),
    ]
    .concat();
    steps.push(pushed(&[
        [word(0x48e246c2), long(11), finished].concat(),
        [word(0xdc58f31e), long(11), user_state].concat(),
        [word(0xfb9c547a), word(0x59e65335)].concat(),
        [word(0x6ac3f2aa), word(0x9cb9b2ec), word(0)].concat(),
        [word(0xd1ee8199), vector(&[long(7), long(8)])].concat(),
        [word(0xba97db77), word(0x41ff3dd7), word(0), vector(&[])].concat(),
        [
            word(0xf2a71983),
            word(1),
            user_peer(41),
            vector(&[word(3)]),
            vector(&[word(9)]),
        ]
        .concat(),
        [word(0xf2ebdb4e), call.clone(), vector(&[]), word(2)].concat(),
        [word(0xd8326f0d), call, group_message].concat(),
        [word(0x75b3b798), user_peer(41), word(0x51e6ee4f), word(4)].concat(),
        [word(0xab0f6b1e), word(0x5366c915), long(55)].concat(),
        [word(0x2661bf09), long(55), string("abc")].concat(),
    ]));
    steps.push(events(json!([
        ["notification", []],
        ["tonConnect", [["pending", [7, 8]]]],
        ["walletState"],
        ["agent"],
        ["auction", [11]],
        ["myAuction", [[11, 300, 2]]],
        ["participants", [1000]],
        ["callMessages", 1],
        ["story", [["deleted", [0, 41], 4]]],
        ["sentScheduled", [[0, 41, 0, 9]]]
    ])));
    for name in ["auction", "myAuction"] {
        steps.push(done(json!({"op":"unwatch","name":name})));
    }
    run(steps);
}

#[test]
fn messages_deletions_and_webpages_arrive_through_pts_updates() {
    let mut steps = launch(&["notification", "deleted", "stars", "ton", "revenue"]);
    steps.insert(0, done(json!({"op":"seed","users":[41]})));
    steps.push(done(json!({"op":"watchWebpage","id":500,"name":"page"})));
    let dialogs = [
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
    .concat();
    steps.push(done(
        json!({"op":"reply","method":"messages.getPeerDialogs","replies":[dialogs]}),
    ));
    let message = [
        word(0xf901a47e),
        word(0),
        word(0),
        word(10),
        user_peer(41),
        word(DATE),
        string("hey"),
    ]
    .concat();
    let pending = [word(0xb0d13e47), word(0), long(500), word(DATE)].concat();
    steps.push(pushed(&[
        [word(0x1f2b0afd), message, word(2), word(1)].concat()
    ]));
    steps.push(events(json!([[
        "notification",
        [[[[0, 41, 0, 10]], true, null]]
    ]])));
    steps.push(pushed(&[
        [word(0xa20db0e5), vector(&[word(10)]), word(3), word(1)].concat(),
        [word(0x7f891213), pending, word(4), word(1)].concat(),
    ]));
    steps.push(events(json!([
        ["deleted", [["global", 10]]],
        ["notification", []],
        ["page", ["pending", 500, DATE, null]]
    ])));
    steps.push((
        json!({"op":"deletedLookup","ids":[{"peer":41,"id":10},{"peer":41,"id":11},{"peer":5,"kind":"channel","id":10}]}),
        json!([[[0, 41, 0, 10]], [[0, 41, 0, 10]]]),
    ));
    steps.push((json!({"op":"state"}), json!([4, 0, 2, 0])));
    for name in ["page", "stars", "ton", "revenue"] {
        steps.push(done(json!({"op":"unwatch","name":name})));
    }
    run(steps);
}

#[test]
fn a_standalone_poll_reports_whether_the_difference_chain_is_done() {
    let slice = [
        word(0x07c52f53),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(5),
        word(0),
        word(3),
        word(0),
        word(0),
    ]
    .concat();
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"reply","method":"updates.getDifference","replies":[slice]})),
        done(json!({"op":"standalonePoll","name":"first"})),
        (
            json!({"op":"results","name":"first","count":2}),
            json!([false, "completed"]),
        ),
        (json!({"op":"state"}), json!([5, 0, 1, 0])),
        difference_empty(),
        done(json!({"op":"standalonePoll","name":"second"})),
        (
            json!({"op":"results","name":"second","count":2}),
            json!([true, "completed"]),
        ),
        (
            json!({"op":"requests","method":"updates.getDifference","count":2}),
            json!([extension_difference(1), extension_difference(5)]),
        ),
    ]);
}

#[test]
fn custom_operations_and_poll_barriers_run_in_queue_order() {
    run(vec![
        done(json!({"op":"reply","method":"help.test","replies":[word(0x997275b5)]})),
        done(json!({"op":"poll","name":"idle"})),
        (
            json!({"op":"results","name":"idle","count":2}),
            json!([[], "completed"]),
        ),
        done(json!({"op":"custom","name":"values"})),
        (
            json!({"op":"results","name":"values","count":3}),
            json!([1, 2, "completed"]),
        ),
        done(json!({"op":"customError","name":"failing"})),
        (
            json!({"op":"results","name":"failing","count":2}),
            json!([3, "custom failure"]),
        ),
        done(json!({"op":"authorize"})),
        done(json!({"op":"reset"})),
        (
            json!({"op":"requests","method":"updates.getDifference","count":1}),
            json!([get_difference(1)]),
        ),
        done(json!({"op":"custom","name":"blocked"})),
        done(json!({"op":"poll","name":"waiting"})),
        done(json!({"op":"poll","name":"dropped"})),
        done(json!({"op":"dispose","name":"dropped"})),
        done(json!({"op":"pause"})),
        (
            json!({"op":"results","name":"blocked","count":0}),
            json!([]),
        ),
        (
            json!({"op":"results","name":"waiting","count":0}),
            json!([]),
        ),
        (json!({"op":"requestCount","method":"help.test"}), json!(1)),
    ]);
}

#[test]
fn injected_events_reach_their_subscribers_and_unchanged_values_stay_quiet() {
    let inject = |mut step: Value, expected: Value| -> Vec<(Value, Value)> {
        step["op"] = json!("inject");
        vec![done(step), events(expected)]
    };
    let mut steps = vec![
        watch(&[
            "story",
            "stickersArchived",
            "botPreview",
            "forceStars",
            "forcePaid",
            "commitPaid",
            "incomingRead",
            "deleted",
            "terms",
            "appUpdate",
            "birthdays",
            "starRef",
        ]),
        events(json!([
            ["terms", null],
            ["appUpdate", null],
            ["birthdays", []]
        ])),
    ];
    for part in [
        inject(
            json!({"kind_":"stories","peer":41}),
            json!([["story", [["read", [0, 41], 4], ["deleted", [0, 41], 2]]]]),
        ),
        inject(
            json!({"kind_":"stickersArchived","count":3}),
            json!([["stickersArchived", 3]]),
        ),
        inject(
            json!({"kind_":"botPreview","peer":41}),
            json!([["botPreview", [["deleted", [0, 41], "en", [[1, 8]]]]]]),
        ),
        inject(
            json!({"kind_":"forceStars","peer":41,"id":5}),
            json!([["forceStars", [0, 41, 0, 5]]]),
        ),
        inject(
            json!({"kind_":"forcePaid","peer":41}),
            json!([["forcePaid", [0, 41]]]),
        ),
        inject(
            json!({"kind_":"commitPaid","peer":41,"id":6}),
            json!([["commitPaid", [0, 41, 0, 6]]]),
        ),
        inject(
            json!({"kind_":"incomingRead","peer":41,"id":7}),
            json!([["incomingRead", [[0, 41, 0, 7]]]]),
        ),
        inject(
            json!({"kind_":"deleted","peer":41,"id":8}),
            json!([["deleted", [["message", 0, 41, 0, 8]]]]),
        ),
        inject(
            json!({"kind_":"terms","id":"t1"}),
            json!([["terms", ["t1", "terms", 18]]]),
        ),
        inject(json!({"kind_":"terms","id":"t1"}), json!([])),
        inject(json!({"kind_":"terms"}), json!([["terms", null]])),
        inject(
            json!({"kind_":"appUpdate","version":"9.1"}),
            json!([["appUpdate", [true, "9.1", "update"]]]),
        ),
        inject(json!({"kind_":"appUpdate","version":"9.1"}), json!([])),
        inject(
            json!({"kind_":"birthdays","peer":41,"day":5}),
            json!([["birthdays", [[41, 5, 2, null]]]]),
        ),
        inject(json!({"kind_":"birthdays","peer":41,"day":5}), json!([])),
        inject(
            json!({"kind_":"birthdays","peer":41}),
            json!([["birthdays", []]]),
        ),
        inject(
            json!({"kind_":"starRef","peer":41}),
            json!([["starRef", [0, 41], "https://t.me/x"]]),
        ),
    ] {
        steps.extend(part);
    }
    steps.push((
        json!({"op":"corePathOnly"}),
        json!([false, "none", 0, false, true, true, null, null, false]),
    ));
    run(steps);
}

fn call_updates(update: Vec<u8>) -> Vec<u8> {
    let user = [
        word(0xb1b8cc83),
        word(3),
        word(0),
        long(41),
        long(9),
        string("Ann"),
    ]
    .concat();
    [
        word(0x74ae4240),
        vector(&[update]),
        vector(&[user]),
        vector(&[]),
        word(DATE),
        word(0),
    ]
    .concat()
}

fn requested_call(id: i64, admin: i64) -> Vec<u8> {
    [
        word(0xab0f6b1e),
        word(0x14b0ed0c),
        word(1 << 6),
        long(id),
        long(88),
        word(DATE),
        long(admin),
        long(1000),
        string("g"),
        word(0xfc878fc8),
        word(3),
        word(65),
        word(92),
        vector(&[string("9.0.0")]),
    ]
    .concat()
}

#[test]
fn a_pushed_call_payload_rings_once_and_is_described_only_with_its_caller() {
    let ringing = |admin: i64| json!([null, [[[0, admin], true]]]);
    run(vec![
        (
            json!({"op":"incomingCall","bytes":call_updates(requested_call(77, 42))}),
            ringing(42),
        ),
        (
            json!({"op":"incomingCall","bytes":call_updates(requested_call(77, 42))}),
            json!([null, [null]]),
        ),
        (
            json!({"op":"incomingCall","bytes":word(0xe317af7e)}),
            json!([null, [null]]),
        ),
        (
            json!({"op":"incomingCall","bytes":[1, 2, 3, 4]}),
            json!([null, [null]]),
        ),
        (
            json!({"op":"incomingCall","bytes":call_updates(requested_call(78, 41))}),
            json!([[78, 88, DATE, [0, 41], true, false], [[[0, 41], true]]]),
        ),
    ]);
}

#[test]
fn repeated_resets_in_one_poll_cycle_back_off_to_a_minute() {
    run(vec![(
        json!({"op":"resetDelays","attempts":[0,1,2,3,4,7,8,9,40]}),
        json!([0, 0, 1, 2, 4, 32, 60, 60, 60]),
    )]);
}

fn stored_gzip(data: &[u8]) -> Vec<u8> {
    let mut crc = u32::MAX;
    for byte in data {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = if crc & 1 == 1 {
                (crc >> 1) ^ 0xedb88320
            } else {
                crc >> 1
            };
        }
    }
    let length = data.len() as u16;
    let mut result = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff, 1];
    result.extend_from_slice(&length.to_le_bytes());
    result.extend_from_slice(&(!length).to_le_bytes());
    result.extend_from_slice(data);
    result.extend(word(!crc));
    result.extend(word(data.len() as u32));
    result
}

fn gzip_packed(data: &[u8]) -> Vec<u8> {
    let packed = stored_gzip(data);
    let mut result = word(0x3072cfa1);
    if packed.len() < 254 {
        result.push(packed.len() as u8);
    } else {
        result.push(254);
        result.extend_from_slice(&(packed.len() as u32).to_le_bytes()[..3]);
    }
    result.extend_from_slice(&packed);
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

#[test]
fn a_gzip_packed_call_payload_is_unpacked_before_it_is_parsed() {
    run(vec![(
        json!({"op":"incomingCall","bytes":gzip_packed(&call_updates(requested_call(90, 42)))}),
        json!([null, [[[0, 42], true]]]),
    )]);
}
