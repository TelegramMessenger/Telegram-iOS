use serde_json::{json, Value};

const SAVE: &str = "upload.saveFilePart";
const SAVE_BIG: &str = "upload.saveBigFilePart";
const PART: u32 = 0xb304a621;
const BIG_PART: u32 = 0xde7b673d;
const MB_HALF: usize = 524288;

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-netmore_upload", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn accepted() -> Vec<u8> {
    0x997275b5u32.to_le_bytes().to_vec()
}

fn start(source: &str, size: usize, block: usize, extra: Value) -> Value {
    let mut spec = json!({"source": source, "size": size, "block": block});
    for (key, value) in extra.as_object().unwrap() {
        spec[key] = value.clone();
    }
    json!(["start", spec])
}

fn auto(method: &str) -> Value {
    json!(["auto", method, accepted()])
}

fn ok(method: &str, indices: &[usize]) -> Value {
    json!(["ok", method, indices, accepted()])
}

fn wait(method: &str, count: usize) -> Value {
    json!(["await", method, count])
}

fn data(size: usize, stored: usize, complete: bool, block: usize) -> Value {
    json!(["data", size, stored, complete, block])
}

fn small(index: usize, runs: Value) -> Value {
    json!([PART, true, index, null, runs])
}

fn big(index: usize, total: i64, runs: Value) -> Value {
    json!([BIG_PART, true, index, total, runs])
}

fn progress(committed: usize, size: usize) -> Value {
    let value = committed as f32 / size as f32;
    json!(["progress", (value as f64 * 1000000.0).round() as i64])
}

fn done(parts: usize) -> Value {
    json!(["inputFile", true, parts, "file.jpg", ""])
}

fn completed() -> Value {
    json!(["completed"])
}

fn failed() -> Value {
    json!(["error"])
}

fn without_progress(events: &Value) -> Vec<Value> {
    let mut last = 0;
    let mut rest = Vec::new();
    for event in events.as_array().unwrap() {
        if event[0] == json!("progress") {
            let value = event[1].as_i64().unwrap();
            assert!(value >= last);
            last = value;
        } else {
            rest.push(event.clone());
        }
    }
    assert_eq!(last, 1000000);
    rest
}

#[test]
fn a_small_file_goes_in_sixteen_kilobyte_parts_and_progress_follows_the_committed_prefix() {
    let trace = run(vec![
        start("data", 40000, 16384, json!({})),
        wait(SAVE, 3),
        ok(SAVE, &[1, 0, 2]),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE, true]),
    ]);
    assert_eq!(
        trace[0],
        json!([
            progress(32768, 40000),
            progress(40000, 40000),
            done(3),
            completed()
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            small(0, json!([[0, 16384]])),
            small(1, json!([[1, 16384]])),
            small(2, json!([[2, 7232]]))
        ])
    );
}

#[test]
fn a_size_hint_or_large_flag_does_not_make_a_small_complete_file_big() {
    for extra in [
        json!({"hint": 20971520}),
        json!({"large": true}),
        json!({"hint": 20971520, "large": true, "forceNoBig": true}),
    ] {
        let trace = run(vec![
            auto(SAVE),
            start("data", 100, 16384, extra),
            json!(["awaitEnd"]),
            json!(["events"]),
            json!(["parts", SAVE, true]),
            json!(["count", SAVE_BIG]),
        ]);
        assert_eq!(trace[0], json!([progress(100, 100), done(1), completed()]));
        assert_eq!(trace[1], json!([small(0, json!([[0, 100]]))]));
        assert_eq!(trace[2], json!(0));
    }
}

#[test]
fn larger_parts_are_a_quarter_megabyte() {
    let trace = run(vec![
        auto(SAVE),
        start("data", 300000, 262144, json!({"larger": true})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE, true]),
    ]);
    assert_eq!(
        trace[0],
        json!([
            progress(262144, 300000),
            progress(300000, 300000),
            done(2),
            completed()
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            small(0, json!([[0, 262144]])),
            small(1, json!([[1, 37856]]))
        ])
    );
}

#[test]
fn three_parts_fly_at_once_and_the_wide_window_is_capped_by_the_request_manager() {
    for (parallel, window) in [(false, 3), (true, 12)] {
        let trace = run(vec![
            start("data", 600000, 16384, json!({"parallel": parallel})),
            wait(SAVE, window),
            json!(["settle"]),
            json!(["count", SAVE]),
            ok(SAVE, &[0]),
            wait(SAVE, window + 1),
            json!(["settle"]),
            json!(["count", SAVE]),
        ]);
        assert_eq!(trace, vec![json!(window), json!(window + 1)]);
    }
}

fn md5(input: &[u8]) -> [u8; 16] {
    let shifts = [
        [7, 12, 17, 22],
        [5, 9, 14, 20],
        [4, 11, 16, 23],
        [6, 10, 15, 21],
    ];
    let mut state: [u32; 4] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476];
    let mut message = input.to_vec();
    message.push(0x80);
    while message.len() % 64 != 56 {
        message.push(0);
    }
    message.extend(((input.len() as u64) * 8).to_le_bytes());
    for chunk in message.chunks(64) {
        let [mut a, mut b, mut c, mut d] = state;
        for i in 0..64 {
            let (f, g) = match i / 16 {
                0 => ((b & c) | (!b & d), i),
                1 => ((d & b) | (!d & c), (5 * i + 1) % 16),
                2 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | !d), (7 * i) % 16),
            };
            let constant = (((i as f64 + 1.0).sin().abs()) * 4294967296.0) as u64 as u32;
            let word = u32::from_le_bytes(chunk[g * 4..g * 4 + 4].try_into().unwrap());
            let sum = a.wrapping_add(f).wrapping_add(constant).wrapping_add(word);
            a = d;
            d = c;
            c = b;
            b = b.wrapping_add(sum.rotate_left(shifts[i / 16][i % 4]));
        }
        for (value, add) in state.iter_mut().zip([a, b, c, d]) {
            *value = value.wrapping_add(add);
        }
    }
    let mut digest = [0; 16];
    for (index, value) in state.iter().enumerate() {
        digest[index * 4..index * 4 + 4].copy_from_slice(&value.to_le_bytes());
    }
    digest
}

fn fingerprint(secret: &Value) -> i32 {
    let bytes = |name: &str| -> Vec<u8> {
        let values = secret[name].as_array().unwrap();
        assert_eq!(values.len(), 32);
        values.iter().map(|x| x.as_u64().unwrap() as u8).collect()
    };
    let digest = md5(&[bytes("key"), bytes("iv")].concat());
    i32::from_le_bytes([
        digest[0] ^ digest[4],
        digest[1] ^ digest[5],
        digest[2] ^ digest[6],
        digest[3] ^ digest[7],
    ])
}

#[test]
fn a_secret_file_is_encrypted_part_by_part_and_named_by_its_key_fingerprint() {
    assert_eq!(
        md5(b"abc")[..4],
        [0x90, 0x01, 0x50, 0x98],
        "reference digest"
    );
    let trace = run(vec![
        auto(SAVE),
        start("data", 40005, 16384, json!({"encrypt": true})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE, false]),
        json!(["secret", SAVE]),
    ]);
    let secret = &trace[2];
    assert_eq!(
        trace[0],
        json!([
            progress(16384, 40005),
            progress(32768, 40005),
            progress(40005, 40005),
            ["secret", true, 3, 40005, "", fingerprint(secret)],
            completed()
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            small(0, json!(16384)),
            small(1, json!(16384)),
            small(2, json!(7248))
        ])
    );
    assert_eq!(secret["length"], json!(40016));
    assert_eq!(secret["plain"], json!([[0, 16384], [1, 16384], [2, 7237]]));
}

#[test]
fn a_secret_file_over_ten_megabytes_is_sent_as_a_big_encrypted_file() {
    let size = 20 * MB_HALF + 5005;
    let trace = run(vec![
        auto(SAVE_BIG),
        start("data", size, MB_HALF, json!({"encrypt": true})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE_BIG, false]),
        json!(["secret", SAVE_BIG]),
    ]);
    let secret = &trace[2];
    let mut events: Vec<Value> = (1..=20).map(|i| progress(i * MB_HALF, size)).collect();
    events.push(progress(size, size));
    events.push(json!(["secretBig", true, 21, size, fingerprint(secret)]));
    events.push(completed());
    assert_eq!(trace[0], json!(events));
    let parts: Vec<Value> = (0..21)
        .map(|i| big(i, 21, json!(if i < 20 { MB_HALF } else { 5008 })))
        .collect();
    assert_eq!(trace[1], json!(parts));
    assert_eq!(secret["length"], json!(20 * MB_HALF + 5008));
    let mut plain: Vec<Value> = (0..20).map(|i| json!([i, MB_HALF])).collect();
    plain.push(json!([20, 5005]));
    assert_eq!(secret["plain"], json!(plain));
}

#[test]
fn a_temporary_file_over_ten_megabytes_is_a_big_file_and_a_missing_one_fails() {
    let size = 20 * MB_HALF + 4000;
    let trace = run(vec![
        auto(SAVE_BIG),
        start("temp", size, MB_HALF, json!({"hint": size})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE_BIG, true]),
    ]);
    assert_eq!(
        without_progress(&trace[0]),
        vec![json!(["inputFileBig", true, 21, "file.jpg"]), completed()]
    );
    let parts: Vec<Value> = (0..21)
        .map(|i| big(i, 21, json!([[i, if i < 20 { MB_HALF } else { 4000 }]])))
        .collect();
    assert_eq!(trace[1], json!(parts));
    let missing = run(vec![
        start("missingTemp", 0, 1, json!({})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["count", SAVE]),
    ]);
    assert_eq!(missing, vec![json!([failed()]), json!(0)]);
}

#[test]
fn empty_data_succeeds_without_sending_a_part() {
    let trace = run(vec![
        start("data", 0, 1, json!({})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["count", SAVE]),
    ]);
    assert_eq!(trace, vec![json!([done(0), completed()]), json!(0)]);
}

#[test]
fn a_growing_file_holds_its_first_part_back_until_the_file_is_complete() {
    let block = 131072;
    let trace = run(vec![
        start("custom", 0, 1, json!({})),
        data(100000, 100000, false, block),
        json!(["settle"]),
        json!(["count", SAVE]),
        data(400000, 400000, false, block),
        wait(SAVE, 2),
        ok(SAVE, &[1, 0]),
        json!(["settle"]),
        json!(["count", SAVE]),
        data(400000, 400000, true, block),
        wait(SAVE, 3),
        ok(SAVE, &[2]),
        wait(SAVE, 4),
        data(400000, 400000, true, block),
        json!(["settle"]),
        json!(["count", SAVE]),
        ok(SAVE, &[3]),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE, true]),
    ]);
    assert_eq!(&trace[..3], &[json!(0), json!(2), json!(4)]);
    assert_eq!(without_progress(&trace[3]), vec![done(4), completed()]);
    assert_eq!(
        trace[4],
        json!([
            small(0, json!([[0, block]])),
            small(1, json!([[1, block]])),
            small(2, json!([[2, block]])),
            small(3, json!([[3, 6784]]))
        ])
    );
}

#[test]
fn a_growing_file_that_passes_ten_megabytes_switches_to_big_parts_of_unknown_count() {
    let size = 11000000;
    let trace = run(vec![
        auto(SAVE_BIG),
        start("custom", 0, 1, json!({})),
        data(size, size, false, MB_HALF),
        wait(SAVE_BIG, 19),
        json!(["settle"]),
        json!(["count", SAVE_BIG]),
        data(size, size, true, MB_HALF),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["parts", SAVE_BIG, true]),
        json!(["count", SAVE]),
    ]);
    assert_eq!(trace[0], json!(19));
    assert_eq!(
        without_progress(&trace[1]),
        vec![json!(["inputFileBig", true, 21, "file.jpg"]), completed()]
    );
    let parts: Vec<Value> = (0..21)
        .map(|i| {
            let total = if i == 0 || i == 20 { 21 } else { -1 };
            let count = if i < 20 { MB_HALF } else { size - 20 * MB_HALF };
            big(i, total, json!([[i, count]]))
        })
        .collect();
    assert_eq!(trace[2], json!(parts));
    assert_eq!(trace[3], json!(0));
}

#[test]
fn a_part_that_cannot_be_read_from_disk_fails_the_upload() {
    for (size, stored) in [(40000, 100), (0, 0)] {
        let trace = run(vec![
            start("custom", 0, 1, json!({})),
            data(size, stored, true, 100),
            json!(["awaitEnd"]),
            json!(["events"]),
            json!(["count", SAVE]),
        ]);
        assert_eq!(trace, vec![json!([failed()]), json!(0)]);
    }
}

#[test]
fn a_held_first_part_that_cannot_be_read_or_saved_fails_the_upload() {
    let block = 131072;
    let held = |last: Vec<Value>| {
        let mut actions = vec![
            start("custom", 0, 1, json!({})),
            data(200000, 200000, false, block),
            data(200000, 200000, true, block),
            wait(SAVE, 1),
        ];
        actions.extend(last);
        actions.push(json!(["awaitEnd"]));
        actions.push(json!(["events"]));
        actions.push(json!(["count", SAVE]));
        run(actions)
    };
    let unreadable = held(vec![data(200000, 100, true, block), ok(SAVE, &[0])]);
    assert_eq!(
        unreadable,
        vec![json!([progress(200000, 200000), failed()]), json!(1)]
    );
    let refused = held(vec![
        ok(SAVE, &[0]),
        wait(SAVE, 2),
        json!(["fail", SAVE, 1, 400, "FILE_PART_INVALID"]),
    ]);
    assert_eq!(
        refused,
        vec![json!([progress(200000, 200000), failed()]), json!(2)]
    );
}

#[test]
fn only_a_premium_flood_wait_on_a_part_reports_the_upload_speed_limit() {
    for multiplexed in [true, false] {
        let trace = run(vec![
            start("data", 100, 16384, json!({"multiplexed": multiplexed})),
            wait(SAVE, 1),
            json!(["flood", SAVE, 0, 5, "FLOOD_PREMIUM_WAIT_5"]),
            json!(["flood", SAVE, 0, 7, "FLOOD_WAIT_7"]),
            json!(["flood", SAVE, 0, 0, "FLOOD_PREMIUM_WAIT_0"]),
            ok(SAVE, &[0]),
            json!(["awaitEnd"]),
            json!(["events"]),
        ]);
        assert_eq!(
            trace,
            vec![
                json!(true),
                json!(true),
                json!(true),
                json!([
                    ["speed", "upload"],
                    ["speed", "upload"],
                    progress(100, 100),
                    done(1),
                    completed()
                ])
            ]
        );
    }
}

#[test]
fn a_resource_that_cannot_be_downloaded_fails_the_upload() {
    let trace = run(vec![
        json!(["accountRoute", "upload.getWebFile", "LOCATION_INVALID"]),
        start("web", 0, 1, json!({})),
        json!(["awaitEnd"]),
        json!(["events"]),
        json!(["count", SAVE]),
    ]);
    assert_eq!(trace, vec![json!([failed()]), json!(0)]);
}
