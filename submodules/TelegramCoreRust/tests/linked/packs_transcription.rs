use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const MODELS: &str = "messages.getTranscriptionModels";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_transcription", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn model(id: i64, languages: &[&str], version: u32) -> Bytes {
    let document = if id == 0 {
        [words(&[0x36f8c871]), long(0)].concat()
    } else {
        [
            words(&[0x8fd4c4d8, 0]),
            long(id),
            long(id + 2),
            text(""),
            words(&[7]),
            text("application/octet-stream"),
            long(1),
            words(&[2]),
            vector(&[]),
        ]
        .concat()
    };
    let languages: Vec<Bytes> = languages.iter().map(|l| text(l)).collect();
    [
        words(&[0x00c16f15]),
        document,
        vector(&languages),
        words(&[version]),
    ]
    .concat()
}
fn request(version: u32) -> Bytes {
    words(&[0x81f6321, version])
}
fn client(version: i64, build: &str) -> Value {
    json!({"op":"client","version":version,"build":build})
}
fn entry(id: i64, languages: &[&str], version: i64) -> Value {
    json!({"id":id,"languages":languages,"version":version})
}
fn op(name: &str) -> Value {
    json!({"op":name})
}
fn once(enabled: bool) -> Value {
    json!({"op":"once","enabled":enabled})
}
fn waited(value: &Value, milliseconds: i64) {
    let actual = value.as_i64().unwrap();
    assert!(
        actual <= milliseconds && actual > milliseconds - 6000,
        "{actual} is not just under {milliseconds}"
    );
}

#[test]
fn the_next_request_follows_the_schedule() {
    let stored = |fetched: i64, models: usize, build: &str| {
        let models: Vec<Value> = (0..models).map(|i| entry(i as i64 + 1, &[], 1)).collect();
        json!({"client":3,"models":models,"fetchedAt":fetched,"build":build})
    };
    let next = |stored: Value, last: Value, failed: bool, refresh: bool| json!({"op":"next","stored":stored,"version":3,"build":"b1","last":last,"failed":failed,"refresh":refresh});
    let none = Value::Null;
    let output = run(
        json!({}),
        vec![
            next(none.clone(), none.clone(), false, false),
            next(none.clone(), json!(1000), false, false),
            next(stored(5000, 1, "b1"), none.clone(), false, false),
            next(stored(5000, 0, "b1"), none.clone(), false, false),
            next(stored(5000, 1, "b1"), json!(5000), false, false),
            next(stored(5000, 1, "b0"), json!(5000), false, false),
            json!({"op":"next","stored":stored(5000, 1, "b1"),"version":4,"build":"b1","last":null,"failed":false,"refresh":false}),
            next(stored(5000, 1, "b1"), json!(5000), false, true),
            next(stored(5000, 1, "b1"), json!(2000), true, false),
            next(stored(5000, 1, "b1"), json!(2000), true, true),
            next(stored(5000, 1, "b1"), none.clone(), true, false),
        ],
    );
    let expected: Vec<Value> = [
        0, 1060, 91400, 8600, 91400, 5060, 0, 5060, 5600, 2060, 91400,
    ]
    .iter()
    .map(|n| json!(n))
    .collect();
    assert_eq!(output, expected);
}

#[test]
fn the_stored_list_round_trips_and_older_entries_are_due_at_once() {
    let list = json!({"client":3,"build":"b1","ago":10,"models":[
        entry(11, &["en", "de"], 2),
        entry(12, &[], 1)
    ]});
    let undated = json!({"client":2,"build":"","fetchedAt":0,"models":[]});
    let output = run(
        json!({}),
        vec![
            op("cached"),
            json!({"op":"store","list":list}),
            op("cached"),
            op("rewrite"),
            op("cached"),
            json!({"op":"store","list":undated}),
            op("cached"),
            json!({"op":"legacy","client":7}),
            op("cached"),
            json!({"op":"keep","stored":null}),
            json!({"op":"keep","stored":list}),
        ],
    );
    let stored = json!([3, [[11, ["en", "de"], 2], [12, [], 1]], "b1", true]);
    let expected = vec![
        Value::Null,
        stored.clone(),
        stored.clone(),
        json!([2, [], "", null]),
        json!([7, [], "", null]),
        Value::Null,
        stored,
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_refresh_stores_the_usable_models_and_a_failure_keeps_the_old_list() {
    let answer = vector(&[
        model(21, &["ru"], 4),
        model(0, &["xx"], 4),
        model(22, &["en", "es"], 5),
    ]);
    let output = run(
        json!({(MODELS): [answer, {"code":500,"text":"INTERNAL"}, vector(&[])]}),
        vec![
            op("refresh"),
            op("requests"),
            client(6, "app-1"),
            json!({"op":"request","version":6,"build":"app-1"}),
            op("cached"),
            json!({"op":"request","version":6,"build":"app-2"}),
            op("cached"),
            op("refresh"),
            op("cached"),
            op("requests"),
        ],
    );
    let stored = json!([6, [[21, ["ru"], 4], [22, ["en", "es"], 5]], "app-1", true]);
    let expected = vec![
        json!(true),
        json!([]),
        json!(6),
        json!(true),
        stored.clone(),
        json!(false),
        stored,
        json!(true),
        json!([6, [], "app-1", true]),
        json!([request(6), request(6), request(6)]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn one_refresh_pass_reports_how_long_to_wait_for_the_next() {
    let output = run(
        json!({(MODELS): [vector(&[model(31, &["en"], 1)])]}),
        vec![
            once(false),
            once(true),
            client(8, "app"),
            once(true),
            once(true),
            op("wantRefresh"),
            once(true),
            op("requests"),
        ],
    );
    assert_eq!(output[0], Value::Null);
    assert_eq!(output[1], json!(60_000));
    assert_eq!(output[2], json!(8));
    waited(&output[3], 86_400_000);
    waited(&output[4], 86_400_000);
    waited(&output[5], 60_000);
    assert_eq!(output[6], json!([request(8)]));
}

#[test]
fn a_failed_refresh_pass_waits_an_hour_unless_asked_again() {
    let output = run(
        json!({(MODELS): [{"code":500,"text":"INTERNAL"}]}),
        vec![
            client(8, "app"),
            once(true),
            once(true),
            op("wantRefresh"),
            once(true),
            op("cached"),
            op("requests"),
        ],
    );
    waited(&output[1], 3_600_000);
    waited(&output[2], 3_600_000);
    waited(&output[3], 60_000);
    assert_eq!(output[4], Value::Null);
    assert_eq!(output[5], json!([request(8)]));
}

#[test]
fn the_background_refresh_waits_for_the_library_and_wakes_on_request() {
    let output = run(
        json!({(MODELS): [vector(&[model(41, &["fr"], 1)])]}),
        vec![
            op("start"),
            op("settle"),
            client(9, "app"),
            op("settle"),
            op("poke"),
            json!({"op":"await","count":1}),
            op("settle"),
            op("cached"),
            op("stop"),
        ],
    );
    let expected = vec![
        json!(0),
        json!(9),
        json!(0),
        json!(1),
        json!(1),
        json!([9, [[41, ["fr"], 1]], "app", true]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn the_background_refresh_asks_again_when_the_stored_list_falls_due() {
    let hourly = json!({"client":9,"build":"app","ago":3_597,"models":[]});
    let daily = json!({"client":9,"build":"app","ago":86_397,"models":[entry(1, &[], 1)]});
    for list in [daily, hourly] {
        let output = run(
            json!({}),
            vec![
                client(9, "app"),
                json!({"op":"store","list":list}),
                op("start"),
                op("settle"),
                json!({"op":"await","count":1}),
                op("stop"),
            ],
        );
        assert_eq!(output, vec![json!(9), json!(0), json!(1)]);
    }
}

#[test]
fn the_background_refresh_never_overlaps_or_repeats_within_a_minute() {
    let pending = run(
        json!({}),
        vec![
            client(9, "app"),
            op("start"),
            json!({"op":"await","count":1}),
            op("poke"),
            op("settle"),
            op("stop"),
        ],
    );
    assert_eq!(pending, vec![json!(9), json!(1), json!(1)]);
    let failed = run(
        json!({(MODELS): [{"code":500,"text":"INTERNAL"}]}),
        vec![
            client(9, "app"),
            op("start"),
            json!({"op":"await","count":1}),
            op("settle"),
            op("poke"),
            op("settle"),
            op("stop"),
        ],
    );
    assert_eq!(failed, vec![json!(9), json!(1), json!(1), json!(1)]);
}

#[test]
fn watchers_of_the_stored_list_hear_only_real_changes() {
    let list = |fetched: i64| json!({"client":3,"build":"b1","fetchedAt":fetched,"models":[entry(11, &["en"], 2)]});
    let store = |fetched: i64| json!({"op":"store","list":list(fetched)});
    let output = run(
        json!({}),
        vec![
            op("watch"),
            store(1000),
            store(1000),
            store(2000),
            op("watched"),
        ],
    );
    let row = json!([3, [[11, ["en"], 2]], "b1", false]);
    assert_eq!(output, vec![json!([null, row, row])]);
}
