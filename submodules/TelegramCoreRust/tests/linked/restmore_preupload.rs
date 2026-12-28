use crate::common::batch;
use serde_json::{json, Value};

fn run(replies: Value, steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    batch(
        "linked-restmore_preupload",
        &[json!({ "replies": replies, "steps": steps })],
    )
    .pop()
    .unwrap()
}

fn part(file_id: &[u8], index: u32, start: usize, length: usize) -> Vec<u8> {
    let mut out = 0xb304a621_u32.to_le_bytes().to_vec();
    out.extend_from_slice(file_id);
    out.extend_from_slice(&index.to_le_bytes());
    if length < 254 {
        out.push(length as u8);
    } else {
        out.push(0xfe);
        out.extend_from_slice(&(length as u32).to_le_bytes()[..3]);
    }
    out.extend((start..start + length).map(|x| (x % 251) as u8));
    out.resize((out.len() + 3) & !3, 0);
    out
}

#[test]
fn every_interested_party_shares_one_upload_and_late_ones_get_its_current_state() {
    let output = run(
        json!(["ok", "ok", "held", "ok"]),
        vec![
            json!(["add", "composer", 7]),
            json!(["add", "editor", 7]),
            json!(["upload", "first", 7]),
            json!(["data", 40000]),
            json!(["awaitEvents", "first", 2]),
            json!(["upload", "second", 7]),
            json!(["awaitEvents", "second", 1]),
            json!(["observe"]),
            json!(["release"]),
            json!(["awaitEvents", "first", 5]),
            json!(["awaitEvents", "second", 4]),
            json!(["upload", "third", 7]),
            json!(["awaitEvents", "third", 3]),
            json!(["observe"]),
            json!(["uploadStored", "direct", 100]),
            json!(["awaitEvents", "direct", 3]),
            json!(["observe"]),
        ],
    );
    let progress = |value: u32| json!(["progress", value]);
    let file = json!(["file", 3, "file.jpg", ""]);
    let done = json!(["done"]);
    assert_eq!(
        output["trace"],
        json!([
            [
                {"first": [progress(4096), progress(8192)], "second": [progress(8192)]},
                [],
                [1, 0],
                3
            ],
            [
                {
                    "first": [progress(4096), progress(8192), progress(10000), file, done],
                    "second": [progress(8192), progress(10000), file, done],
                    "third": [progress(10000), file, done],
                },
                ["composer"],
                [1, 1],
                3
            ],
            [
                {
                    "first": [progress(4096), progress(8192), progress(10000), file, done],
                    "second": [progress(8192), progress(10000), file, done],
                    "third": [progress(10000), file, done],
                    "direct": [progress(10000), ["file", 1, "file.jpg", ""], done],
                },
                ["composer"],
                [1, 1],
                4
            ],
        ])
    );
    let requests: Vec<Vec<u8>> = serde_json::from_value(output["requests"].clone()).unwrap();
    let file_id = &requests[0][4..12];
    assert_eq!(
        requests,
        vec![
            part(file_id, 0, 0, 16384),
            part(file_id, 1, 16384, 16384),
            part(file_id, 2, 32768, 7232),
            part(&requests[3][4..12], 0, 0, 100),
        ]
    );
}

#[test]
fn an_upload_nobody_wants_is_cancelled_after_a_grace_period_and_restarts_when_wanted_again() {
    let output = run(
        json!([]),
        vec![
            json!(["add", "a", 7]),
            json!(["awaitSources", 1, 0]),
            json!(["drop", "a"]),
            json!(["add", "b", 7]),
            json!(["quiet", 1800]),
            json!(["observe"]),
            json!(["drop", "b"]),
            json!(["awaitSources", 1, 1]),
            json!(["add", "c", 7]),
            json!(["awaitSources", 2, 1]),
            json!(["upload", "waiting", 7]),
            json!(["drop", "c"]),
            json!(["quiet", 1800]),
            json!(["observe"]),
            json!(["cancel", "waiting"]),
            json!(["awaitSources", 2, 2]),
            json!(["observe"]),
        ],
    );
    assert_eq!(
        output["trace"],
        json!([
            [{}, [], [1, 0], 0],
            [{}, [], [2, 1], 0],
            [{}, [], [2, 2], 0],
        ])
    );
}

#[test]
fn releasing_the_manager_cancels_its_uploads_and_later_releases_do_nothing() {
    let output = run(
        json!([]),
        vec![
            json!(["add", "a", 7]),
            json!(["add", "other", 8]),
            json!(["awaitSources", 2, 0]),
            json!(["releaseManager"]),
            json!(["awaitSources", 2, 2]),
            json!(["drop", "a"]),
            json!(["drop", "other"]),
            json!(["observe"]),
        ],
    );
    assert_eq!(output["trace"], json!([[{}, [], [2, 2], 0]]));
}
