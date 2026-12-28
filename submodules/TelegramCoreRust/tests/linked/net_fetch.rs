use serde_json::{json, Value};

const GET: &str = "upload.getFile";
const CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const REUPLOAD: &str = "upload.reuploadCdnFile";
const GIFS: &str = "messages.getSavedGifs";
const KEYSTREAM: &str = "67db22aa534c49d620a5eb79245f101e609bd50f6ad76df665f048ba8c5fd706481bde6679e9569e3e625fe8da656afd";
const KEYSTREAM_HASH: &str = "5be9abaa6d743840b4ebb3937b90089a6372ec364818b723cc6b5dc2729d4fb8";
const ZEROS_DECRYPTED: &str = "9e18cd2e48b78b739f4a7d5da5a7a43c50bf2a997ee478303338b7a8dc5b7b43ecf1bb2ee0984bf970eb44bb4240d3f74264dae5a98d25ade175b5300cd78277";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_fetch", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn file(data: &[u8]) -> Vec<u8> {
    [words(&[0x096a18d5, 0x40bc6f52, 0]), blob(data)].concat()
}

fn filled(byte: u8, count: usize) -> Vec<u8> {
    file(&vec![byte; count])
}

fn get(flags: u32, reference: &[u8], offset: i64, limit: u32) -> Vec<u8> {
    let mut data = words(&[0xbe5335be, flags, 0xbad07584]);
    data.extend(77i64.to_le_bytes());
    data.extend(88i64.to_le_bytes());
    data.extend(blob(reference));
    data.extend(blob(b""));
    data.extend(offset.to_le_bytes());
    data.extend(words(&[limit]));
    data
}

fn redirect(key_length: u8) -> Vec<u8> {
    let key: Vec<u8> = (0..key_length).collect();
    let iv: Vec<u8> = (100..116).collect();
    let mut data = words(&[0xf18cda44, 4]);
    data.extend(blob(&[1, 2, 3, 4]));
    data.extend(blob(&key));
    data.extend(blob(&iv));
    data.extend(words(&[0x1cb5c415, 0]));
    data
}

fn cdn_file(data: &[u8]) -> Vec<u8> {
    [words(&[0xa99fca4f]), blob(data)].concat()
}

fn reupload_needed() -> Vec<u8> {
    [words(&[0xeea8e46e]), blob(&[7, 7])].concat()
}

fn hashes(entries: &[(i64, u32, Vec<u8>)]) -> Vec<u8> {
    let mut data = words(&[0x1cb5c415, entries.len() as u32]);
    for (offset, limit, hash) in entries {
        data.extend(words(&[0xf39b035c]));
        data.extend(offset.to_le_bytes());
        data.extend(words(&[*limit]));
        data.extend(blob(hash));
    }
    data
}

fn good_hashes() -> Vec<u8> {
    hashes(&[(0, 131072, hex(KEYSTREAM_HASH))])
}

fn cdn_request(offset: i64, limit: u32) -> Vec<u8> {
    let mut data = words(&[0x395f69da]);
    data.extend(blob(&[1, 2, 3, 4]));
    data.extend(offset.to_le_bytes());
    data.extend(words(&[limit]));
    data
}

fn hash_request(offset: i64) -> Vec<u8> {
    let mut data = words(&[0x91dc3f31]);
    data.extend(blob(&[1, 2, 3, 4]));
    data.extend(offset.to_le_bytes());
    data
}

fn reupload_request() -> Vec<u8> {
    [words(&[0x9b2754a8]), blob(&[1, 2, 3, 4]), blob(&[7, 7])].concat()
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

fn reply(method: &str, replies: Vec<Value>) -> Value {
    json!(["reply", method, replies])
}

fn delayed(delay: u32, data: Vec<u8>) -> Value {
    json!({"delay": delay, "bytes": data})
}

fn size(value: i64) -> Value {
    json!(["size", value])
}

fn part(offset: i64, runs: &[(u8, usize)]) -> Value {
    let count: usize = runs.iter().map(|run| run.1).sum();
    let runs: Vec<Value> = runs.iter().map(|run| json!([run.0, run.1])).collect();
    json!(["data", offset, 0, count, false, runs])
}

fn raw_part(offset: i64, data: &[u8]) -> Value {
    json!(["data", offset, 0, data.len(), false, [data]])
}

fn failed() -> Value {
    json!(["error"])
}

fn finish(events: usize) -> [Value; 2] {
    [json!(["awaitEvents", events]), json!(["events"])]
}

#[test]
fn a_known_size_file_is_fetched_in_one_aligned_part() {
    let mut actions = vec![
        reply(GET, vec![json!(filled(1, 10000))]),
        start(json!(10000), all(), json!({"fileReference": [9, 9]})),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([size(10000), size(10000), part(0, &[(1, 10000)])])
    );
    assert_eq!(trace[1], json!([get(2, &[], 0, 16384)]));
}

#[test]
fn an_unknown_size_is_probed_with_one_part_and_learned_from_a_short_one() {
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(filled(1, 131072)),
                json!(filled(2, 131072)),
                json!(filled(3, 100)),
            ],
        ),
        start(Value::Null, json!([[0, 300000, 1]]), json!({})),
    ];
    actions.extend(finish(5));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([
            part(0, &[(1, 131072)]),
            part(131072, &[(2, 131072)]),
            size(262244),
            part(262144, &[(3, 100)]),
            size(262244)
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            get(2, &[], 0, 131072),
            get(2, &[], 131072, 131072),
            get(2, &[], 262144, 65536)
        ])
    );
}

#[test]
fn the_highest_priority_range_goes_first_and_new_ranges_are_fetched_when_asked() {
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(filled(1, 4096)),
                json!(filled(2, 4096)),
                json!(filled(3, 4096)),
            ],
        ),
        start(
            json!(20000),
            json!([[0, 4096, 0], [8192, 12288, 2]]),
            json!({}),
        ),
    ];
    actions.extend(finish(3));
    actions.push(json!(["intervals", [[0, 4096, 0], [4096, 8192, 1]]]));
    actions.extend(finish(4));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([size(20000), part(8192, &[(1, 4096)]), part(0, &[(2, 4096)])])
    );
    assert_eq!(trace[1], json!([part(4096, &[(3, 4096)])]));
    assert_eq!(
        trace[2],
        json!([
            get(2, &[], 8192, 4096),
            get(2, &[], 0, 4096),
            get(2, &[], 4096, 4096)
        ])
    );
}

#[test]
fn parts_never_cross_a_megabyte_and_nothing_is_asked_without_ranges() {
    let mut actions = vec![
        start(json!(2097152), json!([]), json!({})),
        json!(["settle", 0.3]),
        json!(["count", GET]),
        json!(["events"]),
        reply(
            GET,
            vec![
                json!(filled(1, 16384)),
                json!(filled(2, 4096)),
                json!(filled(3, 4096)),
            ],
        ),
        json!(["intervals", [[1036288, 1048576, 1]]]),
    ];
    actions.extend(finish(2));
    actions.push(json!(["intervals", [[1044480, 1052672, 1]]]));
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(trace[0], 0);
    assert_eq!(trace[1], json!([size(2097152)]));
    assert_eq!(trace[2], json!([part(1032192, &[(1, 16384)])]));
    assert_eq!(trace[3], json!([part(1048576, &[(2, 4096)])]));
    assert_eq!(
        trace[4],
        json!([get(2, &[], 1032192, 16384), get(2, &[], 1048576, 4096)])
    );
}

#[test]
fn a_story_is_fetched_in_half_megabyte_parts() {
    let mut actions = vec![
        reply(GET, vec![json!(filled(1, 524288)), json!(filled(2, 75712))]),
        start(json!(600000), all(), json!({"info": "story"})),
    ];
    actions.extend(finish(4));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([
            size(600000),
            part(0, &[(1, 524288)]),
            size(600000),
            part(524288, &[(2, 75712)])
        ])
    );
    assert_eq!(
        trace[1],
        json!([get(2, &[], 0, 524288), get(2, &[], 524288, 131072)])
    );
}

#[test]
fn a_failed_part_or_an_unrefreshable_reference_fails_the_fetch_once() {
    let mut actions = vec![reply(
        GET,
        vec![
            json!("LOCATION_INVALID"),
            json!("FILE_REFERENCE_EXPIRED"),
            json!("FILEREF_INVALID"),
        ],
    )];
    actions.push(start(json!(4096), all(), json!({})));
    actions.extend(finish(2));
    actions.push(start(json!(4096), all(), json!({})));
    actions.extend(finish(4));
    actions.push(start(
        json!(4096),
        all(),
        json!({"info": "savedGif", "revalidate": false}),
    ));
    actions.extend(finish(6));
    actions.push(json!(["count", GET]));
    let trace = run(actions);
    for index in 0..3 {
        assert_eq!(trace[index], json!([size(4096), failed()]));
    }
    assert_eq!(trace[3], 3);
}

fn saved_gifs(reference: Option<&[u8]>) -> Vec<u8> {
    let mut data = words(&[0x84a02a0d, 0, 0, 0x1cb5c415]);
    let Some(reference) = reference else {
        data.extend(words(&[0]));
        return data;
    };
    data.extend(words(&[1, 0x8fd4c4d8, 0]));
    data.extend(77i64.to_le_bytes());
    data.extend(88i64.to_le_bytes());
    data.extend(blob(reference));
    data.extend(words(&[1000]));
    data.extend(blob(b"video/mp4"));
    data.extend(4096i64.to_le_bytes());
    data.extend(words(&[2, 0x1cb5c415, 1, 0x11b58939]));
    data
}

#[test]
fn an_expired_reference_is_refreshed_from_the_saved_gifs_and_the_part_retried() {
    let mut actions = vec![
        reply(
            GET,
            vec![json!("FILE_REFERENCE_EXPIRED"), json!(filled(5, 4096))],
        ),
        reply(GIFS, vec![json!(saved_gifs(Some(&[2, 2])))]),
        start(
            json!(4096),
            all(),
            json!({"info": "savedGif", "fileReference": [1]}),
        ),
    ];
    actions.extend(finish(2));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["requests", GIFS]));
    let trace = run(actions);
    assert_eq!(trace[0], json!([size(4096), part(0, &[(5, 4096)])]));
    assert_eq!(
        trace[1],
        json!([get(2, &[1], 0, 4096), get(2, &[2, 2], 0, 4096)])
    );
    assert_eq!(trace[2].as_array().unwrap().len(), 1);
}

#[test]
fn a_reference_that_cannot_be_found_again_fails_the_fetch() {
    let mut actions = vec![
        reply(GET, vec![json!("FILE_REFERENCE_EXPIRED")]),
        reply(GIFS, vec![json!(saved_gifs(None))]),
        start(
            json!(4096),
            all(),
            json!({"info": "savedGif", "fileReference": [1]}),
        ),
    ];
    actions.extend(finish(2));
    actions.push(json!(["count", GET]));
    let trace = run(actions);
    assert_eq!(trace[0], json!([size(4096), failed()]));
    assert_eq!(trace[1], 1);
}

#[test]
fn a_cdn_redirect_is_decrypted_and_verified_against_its_hashes() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(32))]),
        reply(CDN, vec![json!(cdn_file(&[0; 48]))]),
        reply(HASHES, vec![json!(good_hashes())]),
        start(json!(48), all(), json!({})),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["requests", CDN]));
    actions.push(json!(["requests", HASHES]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([size(48), size(48), raw_part(0, &hex(KEYSTREAM))])
    );
    assert_eq!(trace[1], json!([get(2, &[], 0, 4096)]));
    assert_eq!(trace[2], json!([cdn_request(0, 131072)]));
    assert_eq!(trace[3], json!([hash_request(0)]));
}

#[test]
fn a_cdn_block_is_reuploaded_and_its_new_hashes_are_used() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(32))]),
        reply(
            CDN,
            vec![json!(reupload_needed()), json!(cdn_file(&[0; 48]))],
        ),
        reply(REUPLOAD, vec![json!(good_hashes())]),
        start(json!(48), all(), json!({})),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", CDN]));
    actions.push(json!(["requests", REUPLOAD]));
    actions.push(json!(["count", HASHES]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([size(48), size(48), raw_part(0, &hex(KEYSTREAM))])
    );
    assert_eq!(
        trace[1],
        json!([cdn_request(0, 131072), cdn_request(0, 131072)])
    );
    assert_eq!(trace[2], json!([reupload_request()]));
    assert_eq!(trace[3], 0);
}

fn falls_back(cdn: Vec<Value>, extra: Vec<Value>, events: usize) -> Vec<Value> {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(32)), json!(filled(6, 48))]),
        reply(CDN, cdn),
    ];
    actions.extend(extra);
    actions.push(start(json!(48), all(), json!({})));
    actions.extend(finish(events));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", CDN]));
    actions.push(json!(["count", REUPLOAD]));
    actions.push(json!(["count", HASHES]));
    run(actions)
}

fn fallen_back(trace: &[Value]) {
    assert_eq!(trace[0], json!([size(48), size(48), part(0, &[(6, 48)])]));
    assert_eq!(
        trace[1],
        json!([get(2, &[], 0, 4096), get(0, &[], 0, 4096)])
    );
}

#[test]
fn a_block_that_keeps_needing_a_reupload_goes_back_to_the_datacenter() {
    let trace = falls_back(
        vec![json!(reupload_needed()); 4],
        vec![reply(REUPLOAD, vec![json!(hashes(&[])); 3])],
        3,
    );
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(4), json!(3), json!(0)]);
}

#[test]
fn a_failed_reupload_or_an_unacceptable_length_goes_back_to_the_datacenter() {
    let trace = falls_back(
        vec![json!(reupload_needed())],
        vec![reply(REUPLOAD, vec![json!("REQUEST_TOKEN_INVALID")])],
        3,
    );
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(1), json!(1), json!(0)]);
    let trace = falls_back(vec![json!(cdn_file(&[]))], vec![], 3);
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(1), json!(0), json!(0)]);
    let trace = falls_back(vec![json!("CDN_METHOD_INVALID")], vec![], 3);
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(1), json!(0), json!(0)]);
}

#[test]
fn parts_failing_their_hash_four_times_go_back_to_the_datacenter() {
    let trace = falls_back(
        vec![json!(cdn_file(&[0; 48])); 4],
        vec![reply(
            HASHES,
            vec![json!(hashes(&[(0, 131072, vec![9; 32])]))],
        )],
        3,
    );
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(4), json!(0), json!(1)]);
}

#[test]
fn hashes_that_cannot_be_loaded_are_retried_with_backoff_then_the_cdn_is_dropped() {
    let trace = falls_back(
        vec![json!(cdn_file(&[0; 48]))],
        vec![reply(
            HASHES,
            vec![
                json!("CDN_HASHES_FAILED"),
                json!(hashes(&[(0, 0, vec![])])),
                json!(hashes(&[])),
                json!("CDN_HASHES_FAILED"),
            ],
        )],
        3,
    );
    fallen_back(&trace);
    assert_eq!(trace[2..], [json!(1), json!(0), json!(4)]);
}

#[test]
fn an_expired_cdn_token_is_renewed_three_times_before_the_cdn_is_given_up() {
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(redirect(32)),
                json!(redirect(32)),
                json!(redirect(32)),
                json!(redirect(32)),
                json!(filled(6, 48)),
            ],
        ),
        reply(CDN, vec![json!("FILE_TOKEN_INVALID"); 4]),
        start(json!(48), all(), json!({})),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", CDN]));
    let trace = run(actions);
    assert_eq!(trace[0], json!([size(48), size(48), part(0, &[(6, 48)])]));
    let allowed = get(2, &[], 0, 4096);
    assert_eq!(
        trace[1],
        json!([allowed, allowed, allowed, allowed, get(0, &[], 0, 4096)])
    );
    assert_eq!(trace[2], 4);
}

#[test]
fn a_redirect_with_a_bad_key_is_refused_and_fails_when_repeated() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(31)), json!(redirect(31))]),
        start(json!(48), all(), json!({})),
    ];
    actions.extend(finish(2));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", CDN]));
    let trace = run(actions);
    assert_eq!(trace[0], json!([size(48), failed()]));
    assert_eq!(
        trace[1],
        json!([get(2, &[], 0, 4096), get(0, &[], 0, 4096)])
    );
    assert_eq!(trace[2], 0);
}

fn secret(decrypted: i64, iv_length: u8) -> Value {
    let key: Vec<u8> = (0..32).collect();
    let iv: Vec<u8> = (64..64 + iv_length).collect();
    json!({"key": key, "iv": iv, "decryptedSize": decrypted})
}

#[test]
fn a_secret_file_is_decrypted_and_cut_to_its_real_size() {
    let mut actions = vec![
        reply(GET, vec![json!(filled(0, 64))]),
        start(json!(64), all(), secret(40, 32)),
    ];
    actions.extend(finish(4));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([
            ["reset"],
            size(64),
            size(40),
            raw_part(0, &hex(ZEROS_DECRYPTED)[..40])
        ])
    );
    assert_eq!(trace[1], json!([get(2, &[], 0, 4096)]));
}

#[test]
fn secret_parts_are_decrypted_in_file_order_whatever_order_they_arrive_in() {
    let mut actions = vec![
        reply(
            GET,
            vec![json!(filled(0, 4096)), delayed(300, filled(0, 4096))],
        ),
        start(
            json!(8192),
            json!([[0, 4096, 0], [4096, 8192, 2]]),
            secret(8192, 32),
        ),
    ];
    actions.extend(finish(4));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    let events = trace[0].as_array().unwrap();
    assert_eq!(events.len(), 4);
    assert_eq!(events[0], json!(["reset"]));
    assert_eq!(events[1], size(8192));
    let edges = |event: &Value| {
        let data: Vec<u8> = serde_json::from_value(event[5][0].clone()).unwrap();
        (
            event[1].clone(),
            data.len(),
            data[..16].to_vec(),
            data[4080..].to_vec(),
        )
    };
    assert_eq!(
        edges(&events[2]),
        (
            json!(0),
            4096,
            hex("9e18cd2e48b78b739f4a7d5da5a7a43c"),
            hex("068e5bcc38b808ce684621c07269a9e6")
        )
    );
    assert_eq!(
        edges(&events[3]),
        (
            json!(4096),
            4096,
            hex("60828fbc77c6d4559aa07a614ffb468b"),
            hex("997358e23501519ad685d519b1f0627d")
        )
    );
    assert_eq!(
        trace[1],
        json!([get(2, &[], 4096, 4096), get(2, &[], 0, 4096)])
    );
}

#[test]
fn a_secret_file_with_a_bad_iv_or_no_real_size_emits_nothing() {
    for (decrypted, iv_length) in [(64, 16), (0, 32)] {
        let mut actions = vec![
            reply(GET, vec![json!(filled(0, 64))]),
            start(json!(64), all(), secret(decrypted, iv_length)),
            json!(["awaitRequests", GET, 1]),
            json!(["settle", 0.3]),
            json!(["events"]),
            json!(["count", GET]),
        ];
        actions.push(json!(["dispose"]));
        let trace = run(actions);
        assert_eq!(trace[0], json!([["reset"], size(64)]));
        assert_eq!(trace[1], 1);
    }
}

#[test]
fn a_disposed_fetch_reports_nothing_more_and_a_slow_part_narrows_the_window() {
    let mut actions = vec![
        reply(GET, vec![delayed(4000, filled(1, 4096))]),
        start(json!(4096), all(), json!({})),
        json!(["awaitRequests", GET, 1]),
        json!(["dispose"]),
        json!(["settle", 4.5]),
        json!(["events"]),
    ];
    let slow: Vec<Value> = std::iter::once(delayed(2100, filled(1, 131072)))
        .chain((0..5).map(|_| delayed(2400, filled(2, 131072))))
        .collect();
    actions.push(reply(GET, slow));
    actions.push(reply(GET, vec![json!(filled(3, 131072)); 4]));
    actions.push(start(json!(1310720), all(), json!({})));
    actions.extend([
        json!(["settle", 2.2]),
        json!(["count", GET]),
        json!(["dispose"]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], json!([size(4096)]));
    assert_eq!(trace[1], 7);
}
