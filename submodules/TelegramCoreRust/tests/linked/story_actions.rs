use crate::common::batch;
use serde_json::{json, Value};

const LIVE: &str = "stories.startLive";
const STEALTH: &str = "stories.activateStealthMode";
const GROUP_30: i64 = (1 << 32) + 30;
const SUPERGROUP_60: i64 = (2 << 32) + 60;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(number: i64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(records.len()).unwrap()]);
    bytes.extend(records.iter().flatten().copied());
    bytes
}

fn tl_string(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn user_peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xf211_58c6]), long(id), long(id + 1000)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bc_bbfc]), long(id), long(id + 2000)].concat()
}

fn input_self() -> Vec<u8> {
    words(&[0x7da0_7ec9])
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae_4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn story_update(story: &[u8]) -> Vec<u8> {
    [words(&[0x75b3_b798]), user_peer(7), story.to_vec()].concat()
}

fn live_media() -> Vec<u8> {
    [words(&[0xca5c_ab89, 0, 0xd8aa_840f]), long(5), long(6)].concat()
}

fn full_story() -> Vec<u8> {
    let flags =
        1 | 4 | 8 | 1 << 5 | 1 << 7 | 1 << 11 | 1 << 15 | 1 << 16 | 1 << 17 | 1 << 18 | 1 << 19;
    let views = [
        words(&[0x1f68_f201, 1 | 2 | 4 | 16, 9, 3, 2]),
        vector(&[long(8), long(99)]),
    ]
    .concat();
    [
        words(&[0x53a1_f8f1, flags, 42, 100]),
        user_peer(8),
        [words(&[0xb826_e150, 1 | 4]), user_peer(8), words(&[9])].concat(),
        words(&[2_100_000_000]),
        tl_string("on air"),
        live_media(),
        vector(&[
            words(&[0x6542_7b82]),
            [words(&[0xe462_1141]), vector(&[long(7)])].concat(),
        ]),
        views,
        [words(&[0x1b22_86b8]), tl_string("a")].concat(),
        vector(&[words(&[3])]),
    ]
    .concat()
}

fn empty_media_story() -> Vec<u8> {
    [words(&[
        0x53a1_f8f1,
        0,
        43,
        100,
        2_100_000_000,
        0x3ded_6320,
    ])]
    .concat()
}

fn start(flags: u32, peer: Vec<u8>, rules: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0xd069_ccde, flags]), peer, vector(rules)].concat()
}

fn assert_start(request: &Value, prefix: &[u8], tail: &[u8]) {
    let bytes: Vec<u8> = serde_json::from_value(request.clone()).unwrap();
    assert_eq!(&bytes[..prefix.len()], prefix);
    assert_eq!(&bytes[prefix.len() + 8..], tail);
}

fn user(id: i64) -> Value {
    json!(["user", id])
}

fn channel(id: i64) -> Value {
    json!(["channel", id])
}

fn peers() -> Value {
    json!(["peers", [
        {"id": user(7)},
        {"id": user(8)},
        {"id": user(9), "hashless": true},
        {"id": ["group", 30]},
        {"id": channel(50)},
        {"id": channel(60), "supergroup": true},
        {"id": channel(70)}
    ]])
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-story_actions", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn starting_a_livestream_encodes_audience_exclusions_and_maps_the_new_story() {
    let skipped = words(&[0xffad_c913, 0, 41, 100, 200]);
    let reply = updates(&[story_update(&skipped), story_update(&full_story())]);
    let trace = run(vec![
        peers(),
        json!(["enqueue", LIVE, [reply]]),
        json!(["live", channel(50), {
            "rtmp": true, "protected": true, "stars": 0, "base": 0,
            "include": [user(8), ["group", 30], channel(60), user(8)]
        }]),
        json!(["sent", LIVE]),
    ]);
    assert_eq!(
        trace[0],
        json!({
            "id": 42, "date": 100, "expires": 2_100_000_000_u32, "media": "liveStream", "text": "on air",
            "views": [9, 2, 3, [8], [], true], "privacy": [0, [7]],
            "flags": [true, false, true, false, false, false, false, false, true, true],
            "reaction": "a", "forward": ["known", 8, 9, false], "music": null, "author": 8,
            "folders": [3]
        })
    );
    let requests = trace[1].as_array().unwrap();
    assert_eq!(requests.len(), 1);
    let rules = [
        [words(&[0x9011_0467]), vector(&[input_user(8)])].concat(),
        [words(&[0xe94f_0f86]), vector(&[long(30), long(60)])].concat(),
        words(&[0x184b_35ce]),
    ];
    assert_start(
        &requests[0],
        &start(32 | 16 | 64, input_channel(50), &rules),
        &words(&[0xbc79_9737]),
    );
}

#[test]
fn livestream_audiences_follow_the_base_choice_and_replies_without_media_yield_nothing() {
    let trace = run(vec![
        peers(),
        json!([
            "enqueue",
            LIVE,
            [
                updates(&[story_update(&empty_media_story())]),
                updates(&[]),
                "FIXTURE_DOWN",
                updates(&[])
            ]
        ]),
        json!(["live", channel(51), {"messages": true, "base": 2, "include": [user(7)]}]),
        json!(["live", user(7), {"stars": 7, "base": 3, "include": []}]),
        json!(["live", channel(50), {"base": 1, "include": [["group", 30]]}]),
        json!(["live", channel(50), {"base": 3, "include": [user(7), ["group", 30]]}]),
        json!(["sent", LIVE]),
    ]);
    assert_eq!(
        trace[..4],
        [json!(null), json!(null), json!(null), json!(null)]
    );
    let requests = trace[4].as_array().unwrap();
    assert_eq!(requests.len(), 4);
    let allow_users = |users: Vec<u8>| [words(&[0x131c_c67f]), users].concat();
    let chats = |kind: u32| [words(&[kind]), vector(&[long(30)])].concat();
    assert_start(
        &requests[0],
        &start(
            64,
            input_self(),
            &[allow_users(vector(&[input_user(7)])), words(&[0x2f45_3e49])],
        ),
        &words(&[0x9972_75b5]),
    );
    assert_start(
        &requests[1],
        &start(
            64 | 128,
            input_self(),
            &[allow_users(vector(&[words(&[0xf7c1_b13f])]))],
        ),
        &[words(&[0xbc79_9737]), long(7)].concat(),
    );
    assert_start(
        &requests[2],
        &start(
            64,
            input_channel(50),
            &[chats(0xe94f_0f86), words(&[0x0d09_e07b])],
        ),
        &words(&[0xbc79_9737]),
    );
    assert_start(
        &requests[3],
        &start(
            64,
            input_channel(50),
            &[allow_users(vector(&[input_user(7)])), chats(0x8406_49cf)],
        ),
        &words(&[0xbc79_9737]),
    );
}

#[test]
fn an_unresolvable_audience_member_stops_the_livestream_before_any_request() {
    let trace = run(vec![
        peers(),
        json!(["live", user(7), {"base": 0, "include": [channel(70)]}]),
        json!(["live", user(7), {"base": 0, "include": [user(99)]}]),
        json!(["live", user(7), {"base": 0, "include": [user(9)]}]),
        json!(["live", user(7), {"base": 0, "include": [["group", 30], user(99)]}]),
        json!(["sent", LIVE]),
    ]);
    assert_eq!(
        trace,
        [
            json!(null),
            json!(null),
            json!(null),
            json!(null),
            json!([])
        ]
    );
}

#[test]
fn stealth_mode_is_recorded_from_configured_periods_even_when_the_request_fails() {
    let trace = run(vec![
        json!(["stealthState"]),
        json!([
            "enqueue",
            STEALTH,
            [updates(&[]), updates(&[]), "FIXTURE_DOWN", updates(&[])]
        ]),
        json!(["stealth"]),
        json!(["appConfig", {"stories_stealth_future_period": 120.0}]),
        json!(["stealth"]),
        json!(["appConfig", {"stories_stealth_future_period": 120.0, "stories_stealth_cooldown_period": 600.0}]),
        json!(["stealth"]),
        json!(["appConfig", {"stories_stealth_future_period": 30.0, "stories_stealth_cooldown_period": 40.0}]),
        json!(["stealth"]),
        json!(["sent", STEALTH]),
    ]);
    assert_eq!(trace[0], json!([null, null]));
    assert_eq!(trace[1][1], json!([null, null]));
    assert_eq!(trace[2][1], json!([null, null]));
    for (row, active, cooldown) in [(&trace[3], 120, 600), (&trace[4], 30, 40)] {
        let start = row[0].as_i64().unwrap();
        let end = row[2].as_i64().unwrap();
        assert!((start..=end).contains(&(row[1][0].as_i64().unwrap() - active)));
        assert!((start..=end).contains(&(row[1][1].as_i64().unwrap() - cooldown)));
    }
    let request = words(&[0x57bb_d166, 3]);
    assert_eq!(trace[5], json!([request, request, request, request]));
}

#[test]
fn elapsed_stealth_deadlines_are_cleared_independently() {
    let future = 2_100_000_000_u32;
    let trace = run(vec![json!([
        "actualized",
        [
            [1, 1],
            [future, future + 1],
            [null, null],
            [1, future],
            [future, 1]
        ]
    ])]);
    assert_eq!(
        trace[0],
        json!([
            [null, null],
            [future, future + 1],
            [null, null],
            [null, future],
            [future, null]
        ])
    );
}
