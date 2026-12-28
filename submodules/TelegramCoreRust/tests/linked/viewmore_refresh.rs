use serde_json::{json, Value};

const ANNA: i64 = 5;
const BORIS: i64 = 6;
const UNKNOWN: i64 = 77;
const GROUP: i64 = (1_i64 << 32) | 9;
const STORIES: &str = "stories.getStoriesByID";
const GROUP_CALL: &str = "phone.getGroupCall";
const MAX_IDS: &str = "stories.getPeerMaxIDs";
const REQUIREMENTS: &str = "users.getRequirementsToContact";

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let methods = [STORIES, GROUP_CALL, MAX_IDS, REQUIREMENTS];
    let inputs = [json!({"steps": steps, "replies": replies, "methods": methods})];
    let actual = crate::common::batch("linked-viewmore_refresh", &inputs)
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

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn users(constructor: u32, method: u32, ids: &[i64]) -> Vec<u8> {
    let mut bytes = words(&[method, 0x1cb5c415, ids.len() as u32]);
    for id in ids {
        bytes.extend([words(&[constructor]), long(*id), long(id + 1000)].concat());
    }
    bytes
}

fn idle(counts: [usize; 4]) -> (Value, Value) {
    (json!({"op":"idle","seconds":0.6}), json!(counts))
}

fn requested(method: &str) -> (Value, Value) {
    (json!({"op":"await","method":method,"count":1}), json!(true))
}

#[test]
fn messages_without_a_story_or_a_call_refresh_nothing() {
    run(
        json!({}),
        vec![
            done(json!({"op":"users","ids":[ANNA]})),
            done(json!({"op":"text","peer":ANNA,"ids":[1, 2]})),
            done(json!({"op":"stories","peer":ANNA,"ids":[1, 2]})),
            done(json!({"op":"calls","peer":ANNA,"ids":[1, 2]})),
            idle([0, 0, 0, 0]),
        ],
    );
}

#[test]
fn unknown_peers_are_not_asked_about() {
    run(
        json!({}),
        vec![
            done(json!({"op":"storyStats","batches":[[UNKNOWN]]})),
            done(json!({"op":"canSend","batches":[[UNKNOWN]]})),
            idle([0, 0, 0, 0]),
        ],
    );
}

#[test]
fn story_maximums_asked_together_are_one_request_and_a_failure_keeps_the_stored_one() {
    let requests = run(
        json!({MAX_IDS: ["PEER_ID_INVALID"]}),
        vec![
            done(json!({"op":"users","ids":[ANNA, BORIS]})),
            done(json!({"op":"maxStory","peer":ANNA})),
            (json!({"op":"storyState","peer":ANNA}), json!([1, 1, 1])),
            done(json!({"op":"storyStats","batches":[[ANNA], [BORIS]]})),
            requested(MAX_IDS),
            idle([0, 0, 1, 0]),
            (json!({"op":"storyState","peer":ANNA}), json!([1, 1, 1])),
            done(json!({"op":"storyStats","batches":[[ANNA, BORIS]]})),
            idle([0, 0, 1, 0]),
        ],
    );
    assert_eq!(
        requests[MAX_IDS],
        json!([users(0xdde8a54c, 0x78499170, &[ANNA, BORIS])])
    );
}

#[test]
fn contact_requirements_that_fail_leave_the_cached_data_absent() {
    let requests = run(
        json!({REQUIREMENTS: ["USER_ID_INVALID"]}),
        vec![
            done(json!({"op":"users","ids":[ANNA, BORIS]})),
            done(json!({"op":"canSend","batches":[[ANNA], [BORIS]]})),
            requested(REQUIREMENTS),
            idle([0, 0, 0, 1]),
            (json!({"op":"cached","peer":ANNA}), json!("none")),
            done(json!({"op":"canSend","batches":[[BORIS]]})),
            idle([0, 0, 0, 1]),
        ],
    );
    assert_eq!(
        requests[REQUIREMENTS],
        json!([users(0xf21158c6, 0xd89a83a3, &[ANNA, BORIS])])
    );
}

#[test]
fn only_users_contribute_premium_requirements_to_the_chat_list() {
    let expected = json!([[ANNA, [true, false]], [GROUP, null]]);
    run(
        json!({}),
        vec![
            done(json!({"op":"users","ids":[ANNA]})),
            done(json!({"op":"group","peer":GROUP})),
            done(json!({"op":"listed","peer":ANNA,"premium":true})),
            done(json!({"op":"listed","peer":GROUP,"premium":false})),
            (
                json!({"op":"chats","premium":true,"until":expected}),
                expected,
            ),
        ],
    );
}
