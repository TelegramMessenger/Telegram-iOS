use serde_json::{json, Value};

const GET: &str = "upload.getFile";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_fetch_box", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let size = (value.len() as u32).to_le_bytes();
        vec![254, size[0], size[1], size[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn file(byte: u8, count: usize) -> Vec<u8> {
    [
        words(&[0x096a18d5, 0x40bc6f52, 0]),
        blob(&vec![byte; count]),
    ]
    .concat()
}

fn get(id: i64, offset: i64, limit: u32) -> Vec<u8> {
    [
        words(&[0xbe5335be, 0, 0xbad07584]),
        long(id),
        long(5),
        blob(&[1]),
        blob(&[]),
        long(offset),
        words(&[limit]),
    ]
    .concat()
}

fn reply(replies: Vec<Vec<u8>>) -> Value {
    json!(["reply", GET, replies])
}

#[test]
fn a_whole_file_is_downloaded_into_the_media_box() {
    let trace = run(vec![
        reply(vec![file(4, 10)]),
        json!(["fetch", {"in": "gif", "file": 30}]),
        json!(["data", 30]),
        json!(["requests", GET]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(["remote", "completed"]),
            json!([4, 4, 4, 4, 4, 4, 4, 4, 4, 4]),
            json!([get(30, 0, 131072)]),
        ]
    );
}

#[test]
fn a_range_covering_everything_is_fetched_as_a_whole_file() {
    let trace = run(vec![
        reply(vec![file(4, 3)]),
        json!(["fetch", {"in": "standalone", "file": 30, "ranges": [[0, null]]}]),
        json!(["data", 30]),
    ]);
    assert_eq!(
        trace,
        vec![json!(["remote", "completed"]), json!([4, 4, 4])]
    );
}

#[test]
fn explicit_ranges_report_only_that_they_are_local() {
    let trace = run(vec![
        reply(vec![file(1, 4096)]),
        json!(["fetch", {"in": "standalone", "file": 30, "ranges": [[0, 4096]]}]),
        json!(["requests", GET]),
    ]);
    assert_eq!(
        trace,
        vec![json!(["local", "completed"]), json!([get(30, 0, 4096)])]
    );
}

#[test]
fn a_middle_range_is_read_in_place_except_for_secret_files() {
    let spec = |id: i64, secret: bool| {
        let mut spec = json!({"in": "gif", "file": id, "range": [8192, 12288]});
        if secret {
            spec["secret"] = json!(true);
        }
        spec
    };
    let plain = run(vec![
        reply(vec![file(1, 4096)]),
        json!(["fetch", spec(30, false)]),
        json!(["requests", GET]),
    ]);
    assert_eq!(
        plain,
        vec![json!(["local", "completed"]), json!([get(30, 8192, 4096)])]
    );
    let secret = run(vec![
        reply(vec![file(1, 8192), file(2, 4096)]),
        json!(["fetch", spec(31, true)]),
        json!(["requests", GET]),
    ]);
    assert_eq!(
        secret,
        vec![
            json!(["local", "completed"]),
            json!([get(31, 0, 8192), get(31, 8192, 4096)])
        ]
    );
}

#[test]
fn a_download_is_filed_under_its_message_or_the_callers_peer() {
    let place = |kind: &str, location: Value| json!(["place", {"in": kind, "file": 1, "location": location}]);
    let trace = run(vec![
        place("message", json!(null)),
        place("message", json!(77)),
        place("lost", json!(77)),
        place("standalone", json!(77)),
        place("lost", json!(null)),
        place("standalone", json!(null)),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([55, 8]),
            json!([55, 8]),
            json!([77, null]),
            json!([77, null]),
            json!(null),
            json!(null),
        ]
    );
}

#[test]
fn a_resource_is_found_by_id_anywhere_inside_a_medium() {
    let cases = [
        (json!({"kind": "image", "image": 1, "video": 2}), 1, true),
        (json!({"kind": "image", "image": 1, "video": 2}), 2, true),
        (json!({"kind": "image", "image": 1}), 3, false),
        (json!({"kind": "file", "file": 4}), 4, true),
        (json!({"kind": "file", "file": 4, "preview": 5}), 5, true),
        (
            json!({"kind": "file", "file": 4, "alternative": 6}),
            6,
            true,
        ),
        (json!({"kind": "file", "file": 4}), 7, false),
        (json!({"kind": "web", "image": 8, "file": 9}), 8, true),
        (json!({"kind": "web", "image": 8, "file": 9}), 9, true),
        (json!({"kind": "web", "page": {"file": 10}}), 10, true),
        (json!({"kind": "web", "page": {"file": 10}}), 11, false),
        (json!({"kind": "game", "image": 12, "file": 13}), 12, true),
        (json!({"kind": "game", "image": 12, "file": 13}), 13, true),
        (json!({"kind": "game"}), 13, false),
        (json!({"kind": "updated", "image": 14}), 14, true),
        (json!({"kind": "updated"}), 14, false),
        (json!({"kind": "suggested", "image": 15}), 15, true),
        (json!({"kind": "suggested", "image": 15}), 16, false),
        (json!({"kind": "action"}), 15, false),
        (json!({"kind": "contact"}), 15, false),
    ];
    let actions = cases
        .iter()
        .map(|(media, id, _)| json!(["find", media, id]))
        .collect();
    let expected: Vec<Value> = cases
        .iter()
        .map(|(_, id, found)| {
            if *found {
                json!(format!("telegram-cloud-document-2-{id}"))
            } else {
                Value::Null
            }
        })
        .collect();
    assert_eq!(run(actions), expected);
}

#[test]
fn a_resource_is_found_by_id_in_a_messages_media() {
    let trace = run(vec![
        json!(["findInMessage", {"kind": "file", "file": 4}, 4]),
        json!(["findInMessage", {"kind": "file", "file": 4}, 5]),
    ]);
    assert_eq!(
        trace,
        vec![json!("telegram-cloud-document-2-4"), Value::Null]
    );
}

#[test]
fn a_sticker_is_referenced_through_its_pack_when_it_names_one() {
    let trace = run(vec![
        json!(["pack", true]),
        json!(["pack", false]),
        json!(["pack", null]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(["pack", 600]),
            json!("standalone"),
            json!("standalone")
        ]
    );
}
