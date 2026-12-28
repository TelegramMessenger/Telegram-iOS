use serde_json::{json, Value};

const SELF: i64 = 1000;
const GROUP: i64 = (1_i64 << 32) | 9;
const CHANNEL: i64 = (2_i64 << 32) | 50;
const TOPIC: i64 = 30;
const REPLIES: &str = "messages.getReplies";

fn run(cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "methods": [REPLIES]})];
    let actual = crate::common::batch("linked-viewmore_threads", &inputs)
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

fn group_topic(read: [i64; 4]) -> Vec<(Value, Value)> {
    vec![
        done(json!({"op":"peers","groups":[GROUP]})),
        done(json!({"op":"seed","peer":GROUP,"thread":TOPIC,"ids":(1..=20).collect::<Vec<_>>()})),
        done(json!({"op":"thread","peer":GROUP,"thread":TOPIC,"read":read})),
    ]
}

fn open(peer: i64, thread: i64, count: i64) -> (Value, Value) {
    done(json!({"op":"interest","name":"a","peer":peer,"thread":thread,"count":count}))
}

fn shows(name: &str, peer: i64, snapshot: Value) -> (Value, Value) {
    (
        json!({"op":"view","name":name,"peer":peer,"until":snapshot}),
        snapshot,
    )
}

fn snapshot(anchor: Value, ids: Vec<i64>, fixed: Value, transient: Value) -> Value {
    json!({"anchor":anchor,"ids":ids,"fixed":fixed,"transient":transient})
}

fn opened_topic(read: [i64; 4], anchor: Value, ids: Vec<i64>) {
    let mut cases = group_topic(read);
    let state = json!([read[0], read[1], read[2], read[3], 0]);
    cases.push(open(GROUP, TOPIC, 6));
    cases.push(shows(
        "a",
        GROUP,
        snapshot(anchor, ids, state.clone(), state),
    ));
    run(cases);
}

#[test]
fn a_topic_read_up_to_its_first_message_opens_at_that_message() {
    opened_topic([1, 4, 20, 19], json!(1), (1..=7).collect());
    opened_topic([0, 0, 20, 0], json!(1), (1..=7).collect());
}

#[test]
fn a_topic_with_unread_messages_opens_at_the_last_read_one() {
    opened_topic([10, 4, 20, 10], json!(10), (5..=16).collect());
}

#[test]
fn a_fully_read_topic_opens_at_its_end() {
    opened_topic([10, 4, 20, 0], json!("upper"), vec![15, 16, 17, 18, 19, 20]);
}

#[test]
fn a_topic_without_thread_information_falls_back_to_the_chat_position() {
    run(vec![
        done(json!({"op":"peers","groups":[GROUP]})),
        done(json!({"op":"seed","peer":GROUP,"thread":TOPIC,"ids":(1..=20).collect::<Vec<_>>()})),
        open(GROUP, TOPIC, 6),
        shows(
            "a",
            GROUP,
            snapshot(
                json!("upper"),
                vec![15, 16, 17, 18, 19, 20],
                Value::Null,
                Value::Null,
            ),
        ),
    ]);
}

#[test]
fn a_saved_messages_chat_restores_its_scroll_position_and_counts_as_read() {
    let read = json!([2147483646_i64, 2147483646_i64, 2147483646_i64, 0, 0]);
    let unread = json!([0, 0, 0, 0, 0]);
    let seeded = json!({"op":"seed","peer":SELF,"thread":TOPIC,"ids":(1..=20).collect::<Vec<_>>()});
    run(vec![
        done(json!({"op":"peers","users":[SELF]})),
        done(seeded.clone()),
        open(SELF, TOPIC, 6),
        shows(
            "a",
            SELF,
            snapshot(
                json!("upper"),
                vec![15, 16, 17, 18, 19, 20],
                read.clone(),
                unread.clone(),
            ),
        ),
    ]);
    run(vec![
        done(json!({"op":"peers","users":[SELF]})),
        done(seeded),
        done(json!({"op":"scroll","peer":SELF,"thread":TOPIC,"id":7})),
        open(SELF, TOPIC, 6),
        shows(
            "a",
            SELF,
            snapshot(json!(7), (2..=13).collect(), read, unread),
        ),
    ]);
}

#[test]
fn the_first_thread_read_state_stays_fixed_while_the_current_one_follows_updates() {
    let first = json!([10, 4, 20, 10, 0]);
    let second = json!([15, 6, 20, 5, 0]);
    let mut cases = group_topic([10, 4, 20, 10]);
    cases.push(open(GROUP, TOPIC, 6));
    cases.push(shows(
        "a",
        GROUP,
        snapshot(json!(10), (5..=16).collect(), first.clone(), first.clone()),
    ));
    cases.push(done(
        json!({"op":"thread","peer":GROUP,"thread":TOPIC,"read":[15, 6, 20, 5]}),
    ));
    cases.push(shows(
        "a",
        GROUP,
        snapshot(json!(10), (5..=16).collect(), first, second),
    ));
    run(cases);
}

#[test]
fn a_supplied_read_state_wins_over_the_thread_one_as_the_fixed_state() {
    let mut cases = group_topic([10, 4, 20, 10]);
    cases.push(done(
        json!({"op":"pinned","name":"a","peer":GROUP,"thread":TOPIC,"count":6,"fixed":[3, 2, 1, 7]}),
    ));
    cases.push(shows(
        "a",
        GROUP,
        snapshot(
            json!("upper"),
            vec![15, 16, 17, 18, 19, 20],
            json!([3, 2, 1, 7, 0]),
            json!([10, 4, 20, 10, 0]),
        ),
    ));
    run(cases);
}

#[test]
fn a_thread_location_of_a_channel_revalidates_messages_older_than_the_channel_state() {
    let mut cases = vec![
        done(json!({"op":"peers","channels":[CHANNEL]})),
        done(json!({"op":"list","peer":CHANNEL})),
        done(json!({"op":"seed","peer":CHANNEL,"thread":TOPIC,"ids":[31, 32],"pts":2})),
        done(json!({"op":"channelState","peer":CHANNEL,"pts":10,"invalidated":5})),
        done(json!({"op":"external","name":"a","peer":CHANNEL,"thread":TOPIC,"count":6})),
    ];
    cases.push(shows(
        "a",
        CHANNEL,
        snapshot(json!("upper"), vec![31, 32], Value::Null, Value::Null),
    ));
    cases.push((json!({"op":"await","method":REPLIES}), json!(1)));
    cases.push(done(json!({"op":"dispose","name":"a"})));
    let requests = run(cases);
    let request = [
        words(&[0x22ddd30c, 0x27bcbbfc]),
        long(50),
        long(77),
        words(&[TOPIC as u32, 32, 0, u32::MAX, 2, 33, 30]),
        long(1808219550830531158_i64),
    ]
    .concat();
    assert_eq!(requests[REPLIES], json!([request]));
}

#[test]
fn a_finished_history_passes_through_custom_contents_and_channels() {
    let shown = json!([[[1, 2]], true]);
    run(vec![
        (
            json!({"op":"custom","ids":[1, 2],"author":SELF}),
            shown.clone(),
        ),
        done(json!({"op":"peers","channels":[CHANNEL]})),
        done(json!({"op":"list","peer":CHANNEL})),
        (
            json!({"op":"finished","peer":CHANNEL,"ids":[1, 2],"author":CHANNEL}),
            shown,
        ),
    ]);
}
