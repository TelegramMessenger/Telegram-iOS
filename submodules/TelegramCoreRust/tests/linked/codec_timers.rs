#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_timers";
const VIEW_ONCE: i32 = 0x7fffffff;

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn recoded(kind: &str, cases: &[(Rec, Rec)]) -> Value {
    super::require_linked_backend();
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Rec> = cases.iter().map(|x| x.1.clone()).collect();
    let out = observe(SUITE, kind, &inputs, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&expected), "{kind}");
    out["probe"].clone()
}

fn timer(timeout: i32, countdown: Option<i32>) -> Rec {
    vec![("t", i(timeout)), ("c", countdown.map_or(V::Nil, i))]
}

#[test]
fn autoremove_timers_expire_after_the_countdown_and_saturate() {
    let cases = [
        timer(30, Some(100)),
        timer(30, None),
        timer(VIEW_ONCE, Some(100)),
    ];
    let pairs: Vec<(Rec, Rec)> = cases.iter().map(|x| (x.clone(), x.clone())).collect();
    let probe = recoded("autoremove", &pairs);
    assert_eq!(probe, json!([[0, 130], null, [0, i32::MAX]]));
    let probe = recoded("autoremove", &[(vec![], timer(0, None))]);
    assert_eq!(probe, json!([null]));
}

#[test]
fn autoclear_timers_keep_the_opening_time_when_viewed_once() {
    let cases = [
        timer(30, Some(100)),
        timer(VIEW_ONCE, Some(100)),
        timer(30, None),
        timer(i32::MAX - 1, Some(100)),
    ];
    let pairs: Vec<(Rec, Rec)> = cases.iter().map(|x| (x.clone(), x.clone())).collect();
    let probe = recoded("autoclear", &pairs);
    assert_eq!(probe, json!([[1, 130], [1, 100], null, [1, i32::MAX]]));
    let probe = recoded("autoclear", &[(vec![], timer(0, None))]);
    assert_eq!(probe, json!([null]));
}

#[test]
fn opening_raises_a_media_timer_to_the_media_duration() {
    let out = call(json!({"openings": [
        [10, 25.7],
        [30, 25.0],
        [30, 30.0],
        [VIEW_ONCE, 5.0],
        [10, null],
        [10, 3000000000.0],
    ]}));
    assert_eq!(out, json!([25, 30, 30, VIEW_ONCE, 10, 10]));
}

fn attribute(fields: Rec) -> (&'static str, Rec) {
    ("TelegramMediaFileAttribute", fields)
}

fn video(duration: f64) -> (&'static str, Rec) {
    attribute(vec![
        ("t", i(4)),
        ("dur", real(duration)),
        ("w", i(2)),
        ("h", i(2)),
        ("f", i(0)),
    ])
}

fn audio(voice: i32) -> (&'static str, Rec) {
    attribute(vec![("t", i(5)), ("iv", i(voice)), ("du", i(90))])
}

fn file(attributes: Vec<(&'static str, Rec)>) -> Value {
    json!(["file", hex(&with(&file_record(1), "at", oa(attributes)))])
}

fn image() -> Value {
    json!(["image", hex(&image_record(2))])
}

fn dice() -> Value {
    json!(["dice", hex(&vec![("e", s("x"))])])
}

#[test]
fn a_view_timer_is_short_or_view_once_or_matches_the_first_file_duration() {
    let long = || file(vec![video(90.9)]);
    let check = |timeout: i32, countdown: Option<i32>, media: Vec<Value>| {
        json!({"timeout": timeout, "countdown": countdown, "media": media})
    };
    let out = call(json!({"viewTimers": [
        check(VIEW_ONCE, None, vec![]),
        check(60, None, vec![]),
        check(61, None, vec![]),
        check(90, Some(5), vec![long()]),
        check(90, Some(0), vec![long()]),
        check(90, None, vec![long()]),
        check(91, Some(5), vec![long()]),
        check(90, Some(5), vec![image(), long()]),
        check(90, Some(5), vec![dice(), long()]),
        check(90, Some(5), vec![dice()]),
        check(90, Some(5), vec![file(vec![])]),
    ]}));
    assert_eq!(
        out,
        json!([true, true, false, true, false, false, false, false, true, false, false])
    );
}

fn part(kind: &str, record: Rec) -> Value {
    json!([kind, hex(&record)])
}

fn message(attributes: Vec<Value>, media: Vec<Value>) -> Value {
    json!({"attributes": attributes, "media": media})
}

#[test]
fn message_timers_report_the_shortest_timeout_and_view_once_wins() {
    let remove = |t: i32| part("autoremove", timer(t, None));
    let clear = |t: i32| part("autoclear", timer(t, None));
    let out = call(json!({"messages": [
        message(vec![], vec![]),
        message(vec![remove(100), clear(30)], vec![]),
        message(vec![clear(100), remove(30)], vec![]),
        message(vec![remove(30), clear(100)], vec![]),
        message(vec![remove(100), remove(200)], vec![]),
        message(vec![remove(100), remove(VIEW_ONCE)], vec![]),
        message(vec![clear(100), clear(VIEW_ONCE)], vec![]),
    ]}));
    let facts: Vec<Value> = out
        .as_array()
        .unwrap()
        .iter()
        .map(|x| {
            json!([
                x["autoremove"],
                x["autoclear"],
                x["shortest"],
                x["viewTimer"],
                x["expiring"],
                x["secret"]
            ])
        })
        .collect();
    assert_eq!(
        json!(facts),
        json!([
            [null, null, null, false, false, false],
            [100, 30, 30, true, true, false],
            [30, 100, 30, true, true, false],
            [30, 100, 30, true, true, false],
            [100, null, 100, false, true, false],
            [100, null, VIEW_ONCE, true, true, false],
            [null, 100, VIEW_ONCE, true, true, false]
        ])
    );
}

#[test]
fn timed_photos_videos_and_voice_are_secret_media() {
    let clear = || vec![part("autoclear", timer(30, None))];
    let out = call(json!({"messages": [
        message(clear(), vec![image()]),
        message(clear(), vec![file(vec![video(5.0)])]),
        message(clear(), vec![file(vec![attribute(vec![("t", i(3))])])]),
        message(clear(), vec![file(vec![audio(1)])]),
        message(clear(), vec![file(vec![audio(0)])]),
        message(clear(), vec![file(vec![])]),
        message(clear(), vec![dice()]),
        message(clear(), vec![dice(), image()]),
        message(vec![part("autoremove", timer(3600, None))], vec![image()]),
    ]}));
    let secret: Vec<Value> = out
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["secret"].clone())
        .collect();
    assert_eq!(
        json!(secret),
        json!([true, true, true, true, true, false, false, true, false])
    );
}

#[test]
fn message_edit_and_schedule_facts_come_from_the_first_matching_attribute() {
    let edited = |date: i32, hidden: i32| vec![("d", i(date)), ("h", i(hidden))];
    let schedule = |time: i32, repeat: V| vec![("t", i(time)), ("rp", repeat)];
    let repeat = |period: i32| vec![("rp", i(period))];
    let out = call(json!({"messages": [
        message(vec![
            part("edited", edited(10, 1)),
            part("edited", edited(20, 0)),
            part("edited", edited(30, 0)),
        ], vec![]),
        message(vec![
            part("edited", edited(10, 1)),
            part("schedule", schedule(500, V::Nil)),
            part("repeat", repeat(7)),
        ], vec![]),
        message(vec![
            part("repeat", repeat(7)),
            part("schedule", schedule(600, i(8))),
        ], vec![]),
    ]}));
    let facts: Vec<Value> = out
        .as_array()
        .unwrap()
        .iter()
        .map(|x| json!([x["edited"], x["scheduled"], x["repeat"]]))
        .collect();
    assert_eq!(
        json!(facts),
        json!([[20, null, null], [null, 500, null], [null, 600, 7]])
    );
    let records = [edited(1, 0), edited(2, 1)];
    let pairs: Vec<(Rec, Rec)> = records.iter().map(|x| (x.clone(), x.clone())).collect();
    recoded("edited", &pairs);
    recoded("edited", &[(vec![], edited(0, 0))]);
}
