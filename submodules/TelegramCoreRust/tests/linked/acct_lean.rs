use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_lean", &[json!({"steps":inputs})]);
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

fn reply(method: &str, bytes: Vec<u8>) -> (Value, Value) {
    done(json!({"op":"reply","method":method,"replies":[bytes]}))
}

fn difference_empty() -> (Value, Value) {
    reply(
        "updates.getDifference",
        [word(0x5d75a138), word(2), word(0)].concat(),
    )
}

fn channel_unchanged(pts: u32, timeout: u32) -> (Value, Value) {
    reply(
        "updates.getChannelDifference",
        [word(0x3e11affb), word(3), word(pts), word(timeout)].concat(),
    )
}

fn count(method: &str, wanted: usize) -> (Value, Value) {
    (json!({"op":"requestCount","method":method}), json!(wanted))
}

fn requests(method: &str, payloads: Vec<Vec<u8>>) -> (Value, Value) {
    (
        json!({"op":"requests","method":method,"count":payloads.len()}),
        json!(payloads),
    )
}

fn difference_request(date: u32) -> Vec<u8> {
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

fn results(name: &str, expected: Value) -> (Value, Value) {
    let count = expected.as_array().expect("result list").len();
    (json!({"op":"results","name":name,"count":count}), expected)
}

fn events(expected: Value) -> (Value, Value) {
    let count = expected.as_array().expect("event list").len();
    (json!({"op":"events","count":count}), expected)
}

fn prepare(one_machine: bool) -> Vec<(Value, Value)> {
    vec![
        done(json!({"op":"seed","users":[42],"channels":[5]})),
        done(json!({"op":"authorize"})),
        done(json!({"op":"channelState","peer":5,"pts":10})),
        done(json!({"op":"leanManager","oneMachine":one_machine})),
    ]
}

fn launched(mut steps: Vec<(Value, Value)>) -> Vec<(Value, Value)> {
    steps.extend([
        difference_empty(),
        done(json!({"op":"watch","signals":["significant"]})),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
    ]);
    steps
}

#[test]
fn a_connected_lean_core_launches_and_finishes_its_first_difference() {
    let mut steps = prepare(false);
    steps.push(done(json!({"op":"connected"})));
    let mut steps = launched(steps);
    steps.push(requests(
        "updates.getDifference",
        vec![difference_request(1)],
    ));
    steps.push((json!({"op":"state"}), json!([1, 0, 2, 0])));
    run(steps);
}

#[test]
fn a_channel_polled_outside_the_lean_machine_is_replayed_by_it() {
    let mut steps = launched(prepare(false));
    steps.push(channel_unchanged(15, 9));
    steps.push(done(json!({"op":"watch","signals":["channelPolls"]})));
    steps.push(done(json!({"op":"pollOnce","name":"once","peer":5})));
    steps.push(results("once", json!([9, "completed"])));
    steps.push((json!({"op":"channelState","peer":5}), json!(15)));
    steps.push(events(json!([])));
    run(steps);
}

#[test]
fn the_lean_extension_polls_one_channel_until_its_work_settles() {
    let mut steps = prepare(false);
    steps.push(channel_unchanged(12, 7));
    steps.push(done(json!({"op":"channelPoll","name":"poll","peer":5})));
    steps.push(results("poll", json!(["completed"])));
    steps.push((json!({"op":"channelState","peer":5}), json!(12)));
    steps.push(count("updates.getChannelDifference", 1));
    run(steps);
}

#[test]
fn a_lean_extension_poll_abandoned_midway_does_not_block_the_next_one() {
    let mut steps = prepare(false);
    steps.push(done(json!({"op":"standalonePoll","name":"abandoned"})));
    steps.push(requests(
        "updates.getDifference",
        vec![difference_request(i32::MAX as u32)],
    ));
    steps.push(done(json!({"op":"dispose","name":"abandoned"})));
    steps.push(difference_empty());
    steps.push(done(json!({"op":"standalonePoll","name":"next"})));
    steps.push(results("next", json!([true, "completed"])));
    steps.push((json!({"op":"state"}), json!([1, 0, 1, 0])));
    steps.push(count("updates.getDifference", 2));
    run(steps);
}

#[test]
fn abandoning_one_of_two_overlapping_lean_extension_polls_leaves_the_other_running() {
    let channel_answer = [word(0x3e11affb), word(3), word(12), word(7)].concat();
    let difference_answer = [word(0x5d75a138), word(2), word(0)].concat();
    let mut steps = prepare(false);
    steps.push(done(json!({
        "op":"hold",
        "name":"channel",
        "method":"updates.getChannelDifference",
        "reply":channel_answer
    })));
    steps.push(done(json!({
        "op":"hold",
        "name":"difference",
        "method":"updates.getDifference",
        "reply":difference_answer
    })));
    steps.push(done(
        json!({"op":"channelPoll","name":"abandoned","peer":5}),
    ));
    steps.push(requests(
        "updates.getChannelDifference",
        vec![[
            word(0x03173d78),
            word(0),
            word(0xf35aec28),
            long(5),
            long(2005),
            word(0x94d42ee7),
            word(10),
            word(2),
        ]
        .concat()],
    ));
    steps.push(done(json!({"op":"standalonePoll","name":"kept"})));
    steps.push(requests(
        "updates.getDifference",
        vec![difference_request(i32::MAX as u32)],
    ));
    steps.push(done(json!({"op":"dispose","name":"abandoned"})));
    steps.push(done(json!({"op":"release","name":"difference"})));
    steps.push(done(json!({"op":"release","name":"channel"})));
    steps.push(results("kept", json!([true, "completed"])));
    steps.push((json!({"op":"channelState","peer":5}), json!(12)));
    steps.push(count("updates.getDifference", 1));
    steps.push(count("updates.getChannelDifference", 1));
    run(steps);
}

#[test]
fn the_single_machine_variant_serves_the_extension_poll_too() {
    let mut steps = prepare(true);
    steps.push(difference_empty());
    steps.push(done(json!({"op":"standalonePoll","name":"poll"})));
    steps.push(results("poll", json!([true, "completed"])));
    steps.push((json!({"op":"state"}), json!([1, 0, 1, 0])));
    steps.push(count("updates.getDifference", 1));
    run(steps);
}

#[test]
fn a_requested_call_without_a_call_manager_completes_with_nothing() {
    let call = [
        word(0x14b0ed0c),
        word(0),
        long(77),
        long(78),
        word(DATE),
        long(42),
        long(1000),
        string("hash"),
        word(0xfc878fc8),
        word(3),
        word(65),
        word(92),
        vector(&[]),
    ]
    .concat();
    let user = [
        word(0xb1b8cc83),
        word(3),
        word(0),
        long(42),
        long(9),
        string("Caller"),
    ]
    .concat();
    let updates = [
        word(0x74ae4240),
        vector(&[[word(0xab0f6b1e), call].concat()]),
        vector(&[user]),
        vector(&[]),
        word(DATE),
        word(0),
    ]
    .concat();
    let mut steps = prepare(false);
    steps.push((
        json!({"op":"incomingCall","bytes":updates}),
        json!([[77, 78, DATE, [0, 42], false, false], [null]]),
    ));
    run(steps);
}
