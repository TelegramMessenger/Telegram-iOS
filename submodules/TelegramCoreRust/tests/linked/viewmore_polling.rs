use serde_json::{json, Value};

const CHANNEL: i64 = (2_i64 << 32) | 50;
const OTHER: i64 = (2_i64 << 32) | 51;
const COMMUNITY: i64 = (2_i64 << 32) | 60;

fn run(core: bool, replies: Vec<Vec<u8>>, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "replies": replies, "core": core})];
    let actual = crate::common::batch("linked-viewmore_polling", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    actual["requests"].clone()
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn yes(step: Value) -> (Value, Value) {
    (step, Value::Bool(true))
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn empty_difference(pts: u32, timeout: u32) -> Vec<u8> {
    words(&[0x3e11affb, 3, pts, timeout])
}

fn difference_request(pts: u32, limit: u32) -> Vec<u8> {
    [
        words(&[0x03173d78, 0, 0xf35aec28]),
        long(50),
        long(77),
        words(&[0x94d42ee7, pts, limit]),
    ]
    .concat()
}

fn channel() -> (Value, Value) {
    done(json!({"op":"channel","peer":CHANNEL}))
}

fn stored() -> (Value, Value) {
    done(json!({"op":"stored","peer":CHANNEL,"pts":100}))
}

fn poll() -> (Value, Value) {
    done(json!({"op":"poll","name":"watch","peer":CHANNEL}))
}

fn requested(count: usize) -> (Value, Value) {
    yes(json!({"op":"await","count":count}))
}

fn applied(pts: u32) -> (Value, Value) {
    yes(json!({"op":"pts","peer":CHANNEL,"value":pts}))
}

fn idle(seconds: f64, count: usize) -> (Value, Value) {
    (json!({"op":"idle","seconds":seconds}), json!(count))
}

fn open(peer: i64) -> (Value, Value) {
    yes(json!({"op":"open","name":format!("history-{peer}"),"peer":peer}))
}

fn forgotten(peers: Value) -> (Value, Value) {
    (json!({"op":"forgotten"}), peers)
}

#[test]
fn a_watched_channel_is_polled_again_after_each_answered_timeout_until_it_is_released() {
    let requests = run(
        false,
        vec![empty_difference(101, 1), empty_difference(102, 1)],
        vec![
            channel(),
            stored(),
            poll(),
            requested(1),
            applied(101),
            requested(2),
            applied(102),
            requested(3),
            done(json!({"op":"dispose","name":"watch"})),
            idle(2.5, 3),
        ],
    );
    assert_eq!(
        requests,
        json!([
            difference_request(100, 2),
            difference_request(101, 2),
            difference_request(102, 2),
        ])
    );
}

#[test]
fn an_answered_poll_keeps_a_later_opening_from_forgetting_the_history() {
    let requests = run(
        false,
        vec![empty_difference(101, 60)],
        vec![
            channel(),
            poll(),
            requested(1),
            applied(101),
            idle(0.5, 1),
            open(CHANNEL),
            forgotten(json!([])),
        ],
    );
    assert_eq!(requests, json!([difference_request(1, 2)]));
}

#[test]
fn a_channel_hidden_by_a_collapsed_community_is_not_reset_when_opened() {
    run(
        false,
        vec![],
        vec![
            done(
                json!({"op":"channel","peer":CHANNEL,"left":true,"community":COMMUNITY,"collapsed":true}),
            ),
            done(json!({"op":"channel","peer":OTHER,"left":true})),
            open(CHANNEL),
            forgotten(json!([])),
            open(OTHER),
            forgotten(json!([OTHER])),
        ],
    );
}

#[test]
fn the_lean_core_polls_a_watched_channel_and_marks_it_current_until_the_answered_timeout() {
    let requests = run(
        true,
        vec![empty_difference(101, 60)],
        vec![
            channel(),
            stored(),
            poll(),
            requested(1),
            applied(101),
            idle(0.5, 1),
            open(CHANNEL),
            forgotten(json!([])),
            done(json!({"op":"dispose","name":"watch"})),
        ],
    );
    assert_eq!(requests, json!([difference_request(100, 2)]));
}

#[test]
fn the_lean_core_stops_polling_a_channel_once_it_is_no_longer_watched() {
    let requests = run(
        true,
        vec![empty_difference(101, 1), empty_difference(102, 1)],
        vec![
            channel(),
            stored(),
            poll(),
            requested(1),
            applied(101),
            requested(2),
            applied(102),
            requested(3),
            done(json!({"op":"dispose","name":"watch"})),
            idle(2.5, 3),
        ],
    );
    assert_eq!(
        requests,
        json!([
            difference_request(100, 2),
            difference_request(101, 2),
            difference_request(102, 2),
        ])
    );
}
