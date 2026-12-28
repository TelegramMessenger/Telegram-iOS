use serde_json::{json, Value};

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        let count = row.as_array().unwrap().len();
        actions.extend(step);
        actions.push(json!(["take", count]));
        expected.push((actions.len(), row));
    }
    let out = crate::common::batch("linked-net_download", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, (position, expected))) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(
            unordered(row),
            unordered(expected),
            "step {index}: {}",
            actions[position.saturating_sub(2)]
        );
    }
}

fn unordered(row: &Value) -> Vec<String> {
    let entries = row.as_array().unwrap();
    let mut result: Vec<String> = entries.iter().map(Value::to_string).collect();
    if entries.iter().any(|entry| entry[0] == "session") {
        result.sort();
    }
    result
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn bytes(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}

fn get_file(offset: u32, limit: u32) -> Vec<u8> {
    let mut data = words(&[0xbe5335be, 0, 0xbad07584, 1, 0, 2, 0]);
    data.extend(bytes(&[3]));
    data.extend(bytes(&[]));
    data.extend(words(&[offset, 0, limit]));
    data
}

fn get_web_file(offset: u32, limit: u32) -> Vec<u8> {
    let mut data = words(&[0x24e6818d, 0xc239d686]);
    data.extend(bytes(b"u"));
    data.extend(words(&[2, 0, offset, limit]));
    data
}

fn file(content: &[u8]) -> Vec<u8> {
    let mut data = words(&[0x096a18d5, 0x007efe0e, 0]);
    data.extend(bytes(content));
    data
}

fn web_file(content: &[u8]) -> Vec<u8> {
    let mut data = words(&[0x21e753bc, content.len() as u32]);
    data.extend(bytes(b"a"));
    data.extend(words(&[0x007efe0e, 0]));
    data.extend(bytes(content));
    data
}

fn redirect() -> Vec<u8> {
    let mut data = words(&[0xf18cda44, 4]);
    data.extend(bytes(&[1]));
    data.extend(bytes(&[2]));
    data.extend(bytes(&[3]));
    data.extend(words(&[0x1cb5c415, 0]));
    data
}

fn save_part(index: u32, content: &[u8]) -> Vec<u8> {
    let mut data = words(&[0xb304a621, 9, 0, index]);
    data.extend(bytes(content));
    data
}

fn save_big_part(index: u32, total: u32, content: &[u8]) -> Vec<u8> {
    let mut data = words(&[0xde7b673d, 9, 0, index, total]);
    data.extend(bytes(content));
    data
}

fn accepted() -> Vec<u8> {
    words(&[0x997275b5])
}

fn state() -> Vec<u8> {
    words(&[0xa56c2a3e, 1, 2, 3, 4, 5])
}

fn get_state() -> Vec<u8> {
    words(&[0xedd4882a])
}

fn booted() -> (Vec<Value>, Value) {
    (
        vec![json!(["testing", {}])],
        json!([
            ["activate"],
            ["session", 1, 2, "main", null, true],
            ["paused", 1, true],
            ["online", 1, false]
        ]),
    )
}

fn worker() -> (Vec<Value>, Value) {
    (
        vec![json!(["worker", "w", {"kind": "download", "dc": 4, "media": false}])],
        json!([
            ["session", 2, 4, [2, false, false], [0, 1, 2, 3], false],
            ["paused", 2, true],
            ["online", 2, false],
            ["workerReady", "w"]
        ]),
    )
}

fn sent(index: usize, name: &str, payload: Vec<u8>, size: u32) -> Value {
    json!(["request", index, 2, name, payload, false, size, false])
}

fn one(action: Value, event: Value) -> (Vec<Value>, Value) {
    (vec![action], json!([event]))
}

fn quiet(action: Value) -> (Vec<Value>, Value) {
    (vec![action], json!([]))
}

fn row(action: Value, row: Value) -> (Vec<Value>, Value) {
    (vec![action], row)
}

fn delivered(action: Value, name: &str, content: &[u8]) -> (Vec<Value>, Value) {
    row(
        action,
        json!([["value", name, content], ["completed", name]]),
    )
}

#[test]
fn file_parts_round_the_limit_and_are_retried_until_they_answer() {
    let part = |name: &str, offset: u32, length: u32, index: usize, limit: u32| {
        one(
            json!(["part", "w", name, offset, length]),
            sent(index, "upload.getFile", get_file(offset, limit), length),
        )
    };
    run(vec![
        booted(),
        worker(),
        part("a", 0, 1, 0, 4096),
        delivered(json!(["reply", 0, file(&[7, 8])]), "a", &[7, 8]),
        part("b", 4096, 5000, 1, 8192),
        one(json!(["reply", 1, redirect()]), json!(["completed", "b"])),
        part("c", 0, 12000, 2, 16384),
        one(
            json!(["fail", 2, 400, "X"]),
            sent(3, "upload.getFile", get_file(0, 16384), 12000),
        ),
        one(
            json!(["mismatch", 3]),
            sent(4, "upload.getFile", get_file(0, 16384), 12000),
        ),
        one(json!(["dispose", "c"]), json!(["cancelled", 4])),
        part("d", 0, 4096, 5, 4096),
        one(json!(["reply", 5, [1, 2, 3, 4]]), json!(["unparsed", 5])),
    ]);
}

#[test]
fn web_file_parts_are_read_with_a_rounded_limit_and_retried() {
    let part = |name: &str, offset: u32, length: u32, index: usize, limit: u32| {
        one(
            json!(["webPart", "w", name, offset, length]),
            sent(
                index,
                "upload.getWebFile",
                get_web_file(offset, limit),
                length,
            ),
        )
    };
    run(vec![
        booted(),
        worker(),
        part("a", 8192, 12288, 0, 16384),
        delivered(json!(["reply", 0, web_file(&[5])]), "a", &[5]),
        part("b", 0, 4096, 1, 4096),
        one(
            json!(["fail", 1, 500, "X"]),
            sent(2, "upload.getWebFile", get_web_file(0, 4096), 4096),
        ),
        one(
            json!(["mismatch", 2]),
            sent(3, "upload.getWebFile", get_web_file(0, 4096), 4096),
        ),
        delivered(json!(["reply", 3, web_file(&[])]), "b", &[]),
        part("c", 0, 4096, 4, 4096),
        one(json!(["reply", 4, [1, 2, 3, 4]]), json!(["unparsed", 4])),
    ]);
}

#[test]
fn saved_parts_complete_or_name_why_the_server_refused_them() {
    let save = |name: &str, spec: Value, index: usize, method: &str, payload: Vec<u8>| {
        one(
            json!(["uploadPart", "w", name, spec]),
            sent(index, method, payload, 0),
        )
    };
    let small = |name: &str, index: usize| {
        save(
            name,
            json!({"index": 1, "data": [1, 2, 3], "big": false}),
            index,
            "upload.saveFilePart",
            save_part(1, &[1, 2, 3]),
        )
    };
    run(vec![
        booted(),
        worker(),
        small("a", 0),
        one(json!(["reply", 0, accepted()]), json!(["completed", "a"])),
        small("b", 1),
        one(
            json!(["fail", 1, 400, "FILE_PART_INVALID"]),
            json!(["error", "b", "invalidMedia"]),
        ),
        small("c", 2),
        row(
            json!(["continue", 2, {"seconds": 2, "text": "FLOOD_WAIT_2"}]),
            json!([["floodWait", "c", "FLOOD_WAIT_2"], ["continue", true]]),
        ),
        one(
            json!(["fail", 2, 500, "X"]),
            json!(["error", "c", "generic"]),
        ),
        save(
            "d",
            json!({"index": 2, "data": [4], "big": true}),
            3,
            "upload.saveBigFilePart",
            save_big_part(2, u32::MAX, &[4]),
        ),
        one(json!(["reply", 3, accepted()]), json!(["completed", "d"])),
        save(
            "e",
            json!({"index": 0, "data": [4], "big": true, "total": 6, "compress": true}),
            4,
            "upload.saveBigFilePart",
            save_big_part(0, 6, &[4]),
        ),
        one(json!(["reply", 4, [1, 2, 3, 4]]), json!(["unparsed", 4])),
    ]);
}

#[test]
fn a_compressible_part_is_sent_gzip_packed() {
    super::require_linked_backend();
    let out = crate::common::batch(
        "linked-net_download",
        &[json!({"actions": [
            ["testing", {}],
            ["take", 4],
            ["worker", "w", {"kind": "download", "dc": 4, "media": false}],
            ["take", 4],
            ["uploadPart", "w", "a", {"index": 0, "data": vec![0; 1024], "big": false, "compress": true}],
            ["take", 1]
        ]})],
    );
    let request = &out[0][2][0];
    assert_eq!(request[3], "upload.saveFilePart");
    let payload: Vec<u8> = serde_json::from_value(request[4].clone()).unwrap();
    assert_eq!(payload[..4], words(&[0x3072cfa1]));
    let length = payload[4] as usize;
    assert!(length < 253, "{length}");
    assert_eq!(payload[5..7], [0x1f, 0x8b]);
    assert_eq!(payload.len(), (length + 1 + 3) / 4 * 4 + 4);
}

#[test]
fn a_worker_request_reports_its_answer_with_the_server_time() {
    let request = |action: &str, name: &str, index: usize| {
        one(
            json!([action, "w", name]),
            sent(index, "updates.getState", get_state(), 0),
        )
    };
    run(vec![
        booted(),
        worker(),
        one(
            json!(["workerRequest", "w", "a", 100]),
            sent(0, "updates.getState", get_state(), 100),
        ),
        delivered(json!(["reply", 0, state()]), "a", &state()),
        request("workerRequest", "b", 1),
        one(
            json!(["mismatch", 1]),
            json!(["error", "b", 500, "TL_VERIFICATION_ERROR"]),
        ),
        request("workerRequest", "c", 2),
        one(
            json!(["fail", 2, 420, "Y"]),
            json!(["error", "c", 420, "Y"]),
        ),
        request("workerData", "d", 3),
        row(
            json!(["reply", 3, state(), {"timestamp": 123}]),
            json!([["value", "d", state(), 123], ["completed", "d"]]),
        ),
        request("workerData", "e", 4),
        one(
            json!(["mismatch", 4]),
            json!(["error", "e", 500, "TL_VERIFICATION_ERROR", 55]),
        ),
        request("workerData", "f", 5),
        one(
            json!(["fail", 5, 400, "Z"]),
            json!(["error", "f", 400, "Z", 77]),
        ),
        request("workerRaw", "g", 6),
        row(
            json!(["reply", 6, state(), {"timestamp": 5}]),
            json!([["value", "g", state(), 5, "wifi", 0], ["completed", "g"]]),
        ),
        request("workerRaw", "h", 7),
        row(
            json!(["reply", 7, state(), {"timestamp": 6, "networkType": 1, "duration": 1.5}]),
            json!([
                ["value", "h", state(), 6, "cellular", 1.5],
                ["completed", "h"]
            ]),
        ),
        request("workerRaw", "i", 8),
        one(
            json!(["fail", 8, 401, "W"]),
            json!(["error", "i", 401, "W", 77]),
        ),
        request("workerRequest", "j", 9),
        one(json!(["reply", 9, [1, 2, 3, 4]]), json!(["unparsed", 9])),
        request("workerData", "k", 10),
        one(json!(["reply", 10, [1, 2, 3, 4]]), json!(["unparsed", 10])),
        request("workerRaw", "l", 11),
        one(json!(["reply", 11, [1, 2, 3, 4]]), json!(["unparsed", 11])),
    ]);
}

#[test]
fn a_released_worker_is_stopped_only_after_its_pending_request_is_dropped() {
    run(vec![
        booted(),
        worker(),
        one(
            json!(["workerRequest", "w", "a"]),
            sent(0, "updates.getState", get_state(), 0),
        ),
        quiet(json!(["releaseWorker", "w"])),
        row(
            json!(["dispose", "a"]),
            json!([["cancelled", 0], ["stop", 2]]),
        ),
    ]);
}

#[test]
fn shared_upload_workers_are_made_per_datacenter_and_reused() {
    let upload = |name: &str, spec: Value| json!(["multiplexedUpload", name, spec]);
    let request = |index: usize, method: &str, payload: Vec<u8>| {
        json!(["request", index, 2, method, payload, false, 0, false])
    };
    run(vec![
        booted(),
        row(
            upload("a", json!({"dc": 2, "index": 0, "data": [1], "big": false})),
            json!([
                ["session", 2, 2, [2, true, false], [0, 1, 2, 3], false],
                ["paused", 2, true],
                ["online", 2, false],
                request(0, "upload.saveFilePart", save_part(0, &[1]))
            ]),
        ),
        one(json!(["reply", 0, accepted()]), json!(["completed", "a"])),
        one(
            upload(
                "b",
                json!({"dc": 2, "index": 1, "data": [2], "big": true, "total": 0}),
            ),
            request(
                1,
                "upload.saveBigFilePart",
                save_big_part(1, u32::MAX, &[2]),
            ),
        ),
        one(
            json!(["fail", 1, 400, "X"]),
            json!(["error", "b", "invalidMedia"]),
        ),
        one(
            upload(
                "c",
                json!({"dc": 2, "index": 2, "data": [3], "big": true, "total": 5}),
            ),
            request(2, "upload.saveBigFilePart", save_big_part(2, 5, &[3])),
        ),
        one(
            json!(["fail", 2, 500, "X"]),
            json!(["error", "c", "generic"]),
        ),
        quiet(upload(
            "d",
            json!({"dc": 0, "index": 0, "data": [1], "big": false}),
        )),
    ]);
}
