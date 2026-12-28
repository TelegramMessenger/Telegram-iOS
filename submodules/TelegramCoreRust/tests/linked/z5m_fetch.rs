use serde_json::{json, Value};

const GET: &str = "upload.getFile";
const CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const KB: usize = 1024;
const PART: usize = 128 * KB;

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-z5m_fetch", &[json!({"actions": actions})]);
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

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn filled(head: Vec<u8>, byte: u8, count: usize) -> Value {
    let size = (count as u32).to_le_bytes();
    let mut reply: Vec<Value> = head.into_iter().map(Value::from).collect();
    reply.extend([254, size[0], size[1], size[2]].map(Value::from));
    reply.push(json!([byte, count]));
    for _ in 0..(4 - count % 4) % 4 {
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

fn hashes(entries: &[(i64, &str)]) -> Value {
    let mut data = words(&[0x1cb5c415, entries.len() as u32]);
    for (offset, hash) in entries {
        data.extend(words(&[0xf39b035c]));
        data.extend(offset.to_le_bytes());
        data.extend(words(&[PART as u32]));
        data.extend(blob(&hex(hash)));
    }
    json!(data)
}

fn start(size: Value, extra: Value) -> Value {
    let mut spec = json!({"size": size, "intervals": [[0, null, 1]]});
    for (key, value) in extra.as_object().unwrap() {
        spec[key] = value.clone();
    }
    json!(["start", spec])
}

fn wait(method: &str, count: usize) -> Value {
    json!(["await", method, count])
}

fn reply(method: &str, index: usize, data: Value) -> Value {
    json!(["reply", method, index, data])
}

fn events() -> Value {
    json!(["events"])
}

fn settle() -> Value {
    json!(["settle"])
}

#[test]
fn the_hashes_of_a_cdn_megabyte_are_loaded_once_and_serve_the_next_part() {
    let trace = run(vec![
        start(Value::Null, json!({})),
        wait(GET, 1),
        reply(GET, 0, redirect()),
        wait(CDN, 1),
        wait(HASHES, 1),
        reply(CDN, 0, cdn_zeros(PART)),
        json!(["barrier"]),
        reply(
            HASHES,
            0,
            hashes(&[
                (
                    0,
                    "fabddb6ab863d1aa6bb3ee71f0f59c3b8a2f195345f63690639224f3bc1901d8",
                ),
                (
                    PART as i64,
                    "965f9b0067d15d4e238a0ec7ce9dd01b5c6149835855556eb8550bee8c15eda6",
                ),
            ]),
        ),
        wait(CDN, 2),
        json!(["parts", CDN]),
        reply(CDN, 1, cdn_zeros(4096)),
        json!(["awaitEvents", 4]),
        json!(["count", HASHES]),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([[0, PART], [PART, PART]]),
            json!(1),
            json!([
                ["data", 0, PART, "67db22aa534c49d6", "dc88eed95239453f"],
                ["data", PART, 4096, "70428ff36e374545", "bc95fa3c03e48eaa"],
                ["size", PART + 4096],
                ["completed"]
            ])
        ]
    );
}

fn overwritten_master_part(answer: Value) -> Vec<Value> {
    run(vec![
        start(json!(256 * KB), json!({})),
        wait(GET, 12),
        json!(["parts", GET]),
        reply(GET, 9, redirect()),
        wait(CDN, 1),
        json!(["parts", CDN]),
        json!(["dispose"]),
        json!(["awaitDisposed", GET, [0, 1, 2, 3, 4, 5, 6, 7, 10, 11]]),
        json!(["awaitDisposed", CDN, [0]]),
        json!(["isDisposed", GET, 8]),
        answer,
        settle(),
        settle(),
        events(),
    ])
}

#[test]
fn a_cdn_part_that_starts_where_a_datacenter_part_is_running_leaves_that_one_uncancelled() {
    let parts: Vec<[usize; 2]> = (0..12).map(|i| [i * 16 * KB, 16 * KB]).collect();
    for answer in [
        reply(GET, 8, file(1, 16 * KB)),
        json!(["fail", GET, 8, 500, "FIXTURE"]),
    ] {
        let trace = overwritten_master_part(answer);
        assert_eq!(
            trace,
            vec![json!(parts), json!([[PART, PART]]), json!(false), json!([])]
        );
    }
}

#[test]
fn a_fetch_disposed_while_it_delivers_a_part_sends_nothing_more() {
    let trace = run(vec![
        start(Value::Null, json!({"disposeOnData": true})),
        wait(GET, 1),
        reply(GET, 0, file(5, PART)),
        json!(["awaitEvents", 1]),
        json!(["barrier"]),
        settle(),
        json!(["count", GET]),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(1),
            json!([["data", 0, PART, "0505050505050505", "0505050505050505"]])
        ]
    );
}

#[test]
fn a_flood_wait_that_arrives_after_the_fetch_is_gone_reports_no_speed_limit() {
    let trace = run(vec![
        start(json!(4096), json!({"message": [55, 9]})),
        wait(GET, 1),
        json!(["flood", GET, 0, 5, "FLOOD_PREMIUM_WAIT_5"]),
        json!(["awaitEvents", 1]),
        events(),
        json!(["dispose"]),
        json!(["awaitDisposed", GET, [0]]),
        json!(["flood", GET, 0, 5, "FLOOD_PREMIUM_WAIT_5"]),
        settle(),
        settle(),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(true),
            json!([["speed", 55, 9]]),
            json!(true),
            json!([])
        ]
    );
}
