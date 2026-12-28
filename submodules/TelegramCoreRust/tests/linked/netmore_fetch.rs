use serde_json::{json, Value};

const GET: &str = "upload.getFile";
const CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const REUPLOAD: &str = "upload.reuploadCdnFile";
const KB: usize = 1024;
const PART: usize = 128 * 1024;
const BIG: usize = 512 * 1024;

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-netmore_fetch", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn filled(head: Vec<u8>, byte: u8, count: usize) -> Value {
    let mut reply: Vec<Value> = head.into_iter().map(Value::from).collect();
    let prefix = if count < 254 {
        reply.push(json!(count));
        1
    } else {
        let size = (count as u32).to_le_bytes();
        reply.extend([254, size[0], size[1], size[2]].map(Value::from));
        4
    };
    if count > 0 {
        reply.push(json!([byte, count]));
    }
    for _ in 0..(4 - (prefix + count) % 4) % 4 {
        reply.push(json!(0));
    }
    Value::from(reply)
}

fn file(byte: u8, count: usize) -> Value {
    filled(words(&[0x096a18d5, 0x40bc6f52, 0]), byte, count)
}

fn cdn_zeros(count: usize) -> Value {
    filled(words(&[0xa99fca4f]), 0, count)
}

fn reupload_needed() -> Value {
    json!([words(&[0xeea8e46e]), blob(&[7, 7])].concat())
}

fn redirect() -> Value {
    let key: Vec<u8> = (0..32).collect();
    let iv: Vec<u8> = (100..116).collect();
    json!([
        words(&[0xf18cda44, 4]),
        blob(&[1, 2, 3, 4]),
        blob(&key),
        blob(&iv),
        words(&[0x1cb5c415, 0])
    ]
    .concat())
}

fn hashes(entries: &[(i64, u32)]) -> Value {
    let mut data = words(&[0x1cb5c415, entries.len() as u32]);
    for (offset, limit) in entries {
        data.extend(words(&[0xf39b035c]));
        data.extend(offset.to_le_bytes());
        data.extend(words(&[*limit]));
        data.extend(blob(&[0; 32]));
    }
    json!(data)
}

fn start(size: Value, intervals: Value, extra: Value) -> Value {
    let mut spec = json!({"size": size, "intervals": intervals});
    for (key, value) in extra.as_object().unwrap() {
        spec[key] = value.clone();
    }
    json!(["start", spec])
}

fn all() -> Value {
    json!([[0, null, 1]])
}

fn wait(method: &str, count: usize) -> Value {
    json!(["await", method, count])
}

fn reply(method: &str, indices: &[usize], data: Value) -> Value {
    json!(["reply", method, indices, data])
}

fn settle() -> Value {
    json!(["settle"])
}

fn events() -> Value {
    json!(["events"])
}

fn count(method: &str) -> Value {
    json!(["count", method])
}

fn delay(milliseconds: u32) -> Value {
    json!(["serverDelay", milliseconds])
}

fn size(value: usize) -> Value {
    json!(["size", value])
}

fn data(offset: usize, byte: u8, length: usize) -> Value {
    json!(["data", offset, length, [[byte, length]]])
}

#[test]
fn only_a_premium_flood_wait_on_a_part_of_a_message_reports_the_speed_limit() {
    let trace = run(vec![
        start(json!(4096), all(), json!({"message": [55, 9]})),
        wait(GET, 1),
        json!(["flood", GET, 0, 5, "FLOOD_WAIT_5"]),
        json!(["flood", GET, 0, 5, "FLOOD_PREMIUM_WAIT_5"]),
        json!(["awaitEvents", 2]),
        settle(),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(true),
            json!(true),
            json!([size(4096), ["speed", "download", 55, 9]])
        ]
    );
}

#[test]
fn a_resource_without_a_server_location_is_never_requested() {
    let trace = run(vec![
        start(json!(4096), all(), json!({"resource": "local"})),
        settle(),
        settle(),
        events(),
        count(GET),
    ]);
    assert_eq!(trace, vec![json!([size(4096)]), json!(0)]);
}

#[test]
fn a_secret_part_that_is_not_whole_cipher_blocks_is_delivered_as_zeros() {
    let key: Vec<u8> = (0..32).collect();
    let iv: Vec<u8> = (100..132).collect();
    let trace = run(vec![
        start(
            json!(4096),
            all(),
            json!({"key": key, "iv": iv, "decryptedSize": 4095}),
        ),
        wait(GET, 1),
        reply(GET, &[0], file(9, 4095)),
        json!(["awaitEvents", 4]),
        settle(),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![json!([["reset"], size(4096), size(4095), data(0, 0, 4095)])]
    );
}

#[test]
fn separate_ranges_of_one_priority_are_requested_separately() {
    let trace = run(vec![
        start(
            json!(2048 * KB),
            json!([[0, 4096, 1], [1024 * KB, 1028 * KB, 1]]),
            json!({}),
        ),
        wait(GET, 2),
        json!(["parts", GET]),
        reply(GET, &[1], file(2, 4096)),
        reply(GET, &[0], file(1, 4096)),
        json!(["awaitEvents", 3]),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([[0, 4096], [1024 * KB, 4096]]),
            json!([size(2048 * KB), data(1024 * KB, 2, 4096), data(0, 1, 4096)])
        ]
    );
}

#[test]
fn an_empty_reply_ends_a_file_of_unknown_size_without_data() {
    let trace = run(vec![
        start(Value::Null, all(), json!({})),
        wait(GET, 1),
        reply(GET, &[0], file(0, 0)),
        json!(["awaitEvents", 2]),
        settle(),
        events(),
        count(GET),
    ]);
    assert_eq!(trace, vec![json!([size(0), size(0)]), json!(1)]);
}

#[test]
fn a_part_slower_than_two_seconds_halves_the_window() {
    let trace = run(vec![
        start(json!(8192 * KB), all(), json!({})),
        wait(GET, 6),
        settle(),
        count(GET),
        delay(3000),
        reply(GET, &[0, 1, 2], file(1, PART)),
        json!(["awaitEvents", 4]),
        settle(),
        count(GET),
        reply(GET, &[3], file(1, PART)),
        wait(GET, 7),
        settle(),
        count(GET),
    ]);
    assert_eq!(trace, vec![json!(6), json!(6), json!(7)]);
}

#[test]
fn fast_parts_grow_to_half_a_megabyte_and_slow_ones_shrink_back() {
    let mut actions = vec![
        start(json!(32768 * KB), all(), json!({})),
        wait(GET, 6),
        reply(GET, &[0, 1, 2, 3], file(1, 2 * BIG)),
        wait(GET, 14),
        json!(["parts", GET]),
        delay(2500),
    ];
    for (events, index) in [(6, 4), (7, 5), (8, 6), (9, 7)] {
        actions.push(reply(GET, &[index], file(1, PART)));
        actions.push(json!(["awaitEvents", events]));
        actions.push(delay(150));
    }
    actions.extend([
        reply(GET, &[8, 9], file(1, PART)),
        wait(GET, 15),
        settle(),
        json!(["parts", GET]),
    ]);
    let trace = run(actions);
    let mut expected: Vec<Value> = (0..12).map(|i| json!([i * PART, PART])).collect();
    expected.push(json!([12 * PART, BIG]));
    expected.push(json!([12 * PART + BIG, BIG]));
    assert_eq!(trace[0], json!(expected));
    expected.push(json!([12 * PART + 2 * BIG, PART]));
    assert_eq!(trace[1], json!(expected));
}

#[test]
fn two_parts_of_one_block_that_need_a_reupload_ask_for_it_once() {
    let trace = run(vec![
        start(json!(2 * PART), all(), json!({})),
        wait(GET, 2),
        reply(GET, &[0], redirect()),
        wait(CDN, 2),
        reply(CDN, &[0, 1], reupload_needed()),
        wait(REUPLOAD, 1),
        settle(),
        count(REUPLOAD),
        count(CDN),
        reply(REUPLOAD, &[0], hashes(&[])),
        wait(CDN, 4),
        json!(["parts", CDN]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(1),
            json!(2),
            json!([[0, PART], [PART, PART], [0, PART], [PART, PART]])
        ]
    );
}

#[test]
fn hashes_that_cover_a_part_without_starting_at_it_never_verify_it() {
    let trace = run(vec![
        start(json!(2 * PART), json!([[PART, 2 * PART, 1]]), json!({})),
        wait(GET, 1),
        reply(GET, &[0], redirect()),
        wait(CDN, 1),
        reply(CDN, &[0], cdn_zeros(PART)),
        wait(HASHES, 1),
        reply(HASHES, &[0], hashes(&[(65536, 196608)])),
        wait(CDN, 2),
        reply(CDN, &[1], cdn_zeros(PART)),
        wait(CDN, 3),
        reply(CDN, &[2], cdn_zeros(PART)),
        wait(CDN, 4),
        reply(CDN, &[3], cdn_zeros(PART)),
        wait(GET, 2),
        reply(GET, &[1], file(3, PART)),
        json!(["awaitEvents", 2]),
        settle(),
        events(),
        count(CDN),
        count(HASHES),
        json!(["parts", GET]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([size(2 * PART), data(PART, 3, PART)]),
            json!(4),
            json!(1),
            json!([[PART, PART], [PART, PART]])
        ]
    );
}
