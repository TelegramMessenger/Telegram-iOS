use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_poll", &[json!({"steps":inputs})]);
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

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut result = [word(0x1cb5c415), word(items.len() as u32)].concat();
    for item in items {
        result.extend_from_slice(item);
    }
    result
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

const DATE: u32 = 2_000_000_000;

fn difference_with_qts(qts: u32) -> (Value, Value) {
    let bytes = [
        word(0xb78fca40),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(1),
        word(qts),
        word(DATE),
        word(0),
        word(0),
    ]
    .concat();
    done(json!({"op":"reply","method":"updates.getDifference","replies":[bytes]}))
}

fn received_queue(qts: &[u32]) -> (Value, Value) {
    let expected: Vec<Vec<u8>> = qts
        .iter()
        .map(|value| [word(0x55a5bb66), word(*value)].concat())
        .collect();
    (
        json!({"op":"requests","method":"messages.receivedQueue","count":qts.len()}),
        json!(expected),
    )
}

fn online(value: bool) -> (Value, Value) {
    done(json!({"op":"online","value":value}))
}

fn caught_up_to(qts: u32) -> Vec<(Value, Value)> {
    vec![
        difference_with_qts(qts),
        done(json!({"op":"updates","bytes":word(0xe317af7e)})),
        events(json!([["significant"]])),
    ]
}

#[test]
fn applied_secret_queue_positions_are_acknowledged_only_while_online() {
    let acknowledged = vector(&[]);
    let mut steps = vec![
        done(json!({"op":"authorize"})),
        done(
            json!({"op":"reply","method":"messages.receivedQueue","replies":[acknowledged, "QTS_INVALID"]}),
        ),
        watch(&["significant"]),
        online(true),
        difference_with_qts(3),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
    ];
    steps.push(received_queue(&[3]));
    steps.extend(caught_up_to(5));
    steps.push(received_queue(&[3, 5]));
    steps.push(online(false));
    steps.extend(caught_up_to(7));
    steps.push(done(json!({"op":"pause"})));
    steps.push(received_queue(&[3, 5]));
    steps.push(online(true));
    steps.push(received_queue(&[3, 5, 7]));
    run(steps);
}

#[test]
fn an_extension_leaves_an_account_reset_to_the_app() {
    let too_long = [word(0x4afe8f6d), word(900)].concat();
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"reply","method":"updates.getDifference","replies":[too_long]})),
        done(json!({"op":"standalonePoll","name":"poll"})),
        (
            json!({"op":"results","name":"poll","count":2}),
            json!([true, "completed"]),
        ),
        (json!({"op":"state"}), json!([1, 0, 1, 0])),
    ]);
}

#[test]
fn only_the_app_bootstraps_a_login_that_has_no_update_state_yet() {
    let state = [
        word(0xa56c2a3e),
        word(40),
        word(2),
        word(DATE),
        word(6),
        word(0),
    ]
    .concat();
    let first_difference = [
        word(0x19c2f763),
        word(1),
        word(40),
        word(10_000),
        word(DATE),
        word(2),
    ]
    .concat();
    run(vec![
        done(json!({"op":"authorize","noState":true})),
        done(json!({"op":"standalonePoll","name":"poll"})),
        (
            json!({"op":"results","name":"poll","count":2}),
            json!([true, "completed"]),
        ),
        (
            json!({"op":"requestCount","method":"updates.getState"}),
            json!(0),
        ),
        done(json!({"op":"reply","method":"updates.getState","replies":[state]})),
        difference_empty(),
        watch(&["significant"]),
        done(json!({"op":"reset"})),
        events(json!([["significant"]])),
        (
            json!({"op":"requests","method":"updates.getState","count":1}),
            json!([word(0xedd4882a)]),
        ),
        (
            json!({"op":"requests","method":"updates.getDifference","count":1}),
            json!([first_difference]),
        ),
        (json!({"op":"state"}), json!([40, 2, 2, 0])),
    ]);
}
