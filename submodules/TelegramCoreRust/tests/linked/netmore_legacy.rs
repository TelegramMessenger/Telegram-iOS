use serde_json::{json, Value};

const GET: &str = "upload.getFile";
const WEB: &str = "upload.getWebFile";
const CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const GIFS: &str = "messages.getSavedGifs";
const SET: &str = "messages.getStickerSet";
const HALF: usize = 524288;
const CHUNKS: [(&str, &str); 8] = [
    (
        "fabddb6ab863d1aa6bb3ee71f0f59c3b8a2f195345f63690639224f3bc1901d8",
        "67db22aa534c49d620a5eb79245f101e",
    ),
    (
        "674759e43ee75513da8c69879b8f9d5b02e1dc5fff1972bc449fdf07d55dbf39",
        "70428ff36e374545434957a1bd17b87e",
    ),
    (
        "e1024f49288af45340f8180398839cb9ba4a4cccef58ec95745146365b92b124",
        "d9105be27bb7df09b76368d7a66de8c8",
    ),
    (
        "26cfa992fc7b363ee0f75ada88df901cb2ba5ecbb7c14432e87fe2acc9260438",
        "4924347dcf4661aa6087382e69963b88",
    ),
    (
        "6c5b9f4c49c93c4dcfef0dfc135dc19c28b3110b2b42762ec4036c7c19774bc9",
        "fe8027fefa20afcf7b61ef469f2de883",
    ),
    (
        "6f8d7a7b7fd0efb9ffec44210ec6de3c0f7e644bd5e770bef4808376dad96ac0",
        "7b3bd4538c3d2f82ae77c7ac090631bc",
    ),
    (
        "1701344354acef4245259d67807d1c4f16418a18d26bfa2c355fd318167193d9",
        "deaab417372fd095b1170cd46278e04a",
    ),
    (
        "e5c131959103c7d058bef6366066509dfeb689864398ff7c51044ce37efe2db2",
        "5c1333ca24833f6e51a8f6260addb392",
    ),
];

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-netmore_legacy", &[json!({"actions": actions})]);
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

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn filled(head: Vec<u8>, byte: u8, count: usize) -> Value {
    let mut reply: Vec<Value> = head.into_iter().map(Value::from).collect();
    if count < 254 {
        reply.push(json!(count));
    } else {
        let size = (count as u32).to_le_bytes();
        reply.extend([254, size[0], size[1], size[2]].map(Value::from));
    }
    reply.push(json!([byte, count]));
    let prefix = if count < 254 { 1 } else { 4 };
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

fn hashes() -> Value {
    let mut data = words(&[0x1cb5c415, 8]);
    for (index, chunk) in CHUNKS.iter().enumerate() {
        data.extend(words(&[0xf39b035c]));
        data.extend(long(index as i64 * 131072));
        data.extend(words(&[131072]));
        data.extend(blob(&hex(chunk.0)));
    }
    json!(data)
}

fn get(reference: &[u8], offset: i64, limit: u32) -> Vec<u8> {
    [
        words(&[0xbe5335be, 0, 0xbad07584]),
        long(77),
        long(88),
        blob(reference),
        blob(b""),
        long(offset),
        words(&[limit]),
    ]
    .concat()
}

fn start(extra: Value) -> Value {
    let mut spec = json!({"intervals": [[0, null, 1]], "info": "standalone"});
    for (key, value) in extra.as_object().unwrap() {
        spec[key] = value.clone();
    }
    json!(["start", spec])
}

fn intervals(value: Value) -> Value {
    json!(["intervals", value])
}

fn wait(method: &str, count: usize) -> Value {
    json!(["await", method, count])
}

fn reply(method: &str, index: usize, data: Value) -> Value {
    json!(["reply", method, index, data])
}

fn fail(method: &str, index: usize, text: &str) -> Value {
    json!(["fail", method, index, 400, text])
}

fn flood(method: &str, seconds: u32, text: &str) -> Value {
    json!(["flood", method, 0, seconds, text])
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

fn data(offset: usize, byte: u8, length: usize) -> Value {
    json!(["data", offset, length, [[byte, length]]])
}

fn decrypted(offset: usize, chunk: usize) -> Value {
    json!(["data", offset, HALF, {"head": hex(CHUNKS[chunk].1), "count": HALF}])
}

fn size(value: usize) -> Value {
    json!(["size", value])
}

fn completed() -> Value {
    json!(["completed"])
}

#[test]
fn a_part_refused_with_400_never_completes_or_fails_the_download() {
    for text in ["LOCATION_INVALID", "FILE_ID_INVALID"] {
        let trace = run(vec![
            start(json!({"size": 4096})),
            wait(GET, 1),
            fail(GET, 0, text),
            settle(),
            settle(),
            events(),
            count(GET),
        ]);
        assert_eq!(trace, vec![json!([]), json!(1)]);
    }
}

#[test]
fn a_refused_part_is_asked_again_only_when_another_part_of_the_file_arrives() {
    let trace = run(vec![
        start(json!({"size": 40000})),
        wait(GET, 3),
        fail(GET, 0, "LOCATION_INVALID"),
        settle(),
        count(GET),
        reply(GET, 1, file(7, 16384)),
        wait(GET, 4),
        fail(GET, 3, "LOCATION_INVALID"),
        settle(),
        count(GET),
        reply(GET, 2, file(8, 7232)),
        wait(GET, 5),
        fail(GET, 4, "LOCATION_INVALID"),
        settle(),
        settle(),
        count(GET),
        events(),
        json!(["requests", GET]),
    ]);
    assert_eq!(&trace[..3], &[json!(3), json!(4), json!(5)]);
    assert_eq!(
        trace[3],
        json!([data(16384, 7, 16384), data(32768, 8, 7232)])
    );
    assert_eq!(
        trace[4],
        json!([
            get(b"", 0, 16384),
            get(b"", 16384, 16384),
            get(b"", 32768, 8192),
            get(b"", 0, 16384),
            get(b"", 0, 16384)
        ])
    );
}

#[test]
fn a_later_part_of_one_range_waits_for_the_earlier_one() {
    let trace = run(vec![
        start(json!({"size": 40000})),
        wait(GET, 3),
        reply(GET, 1, file(2, 16384)),
        settle(),
        events(),
        reply(GET, 0, file(1, 16384)),
        json!(["awaitEvents", 2]),
        events(),
        reply(GET, 2, file(3, 7232)),
        json!(["awaitEvents", 5]),
        events(),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([]),
            json!([data(0, 1, 16384), data(16384, 2, 16384)]),
            json!([data(32768, 3, 7232), size(40000), completed()])
        ]
    );
}

#[test]
fn a_sticker_from_a_named_pack_is_revalidated_before_anything_is_downloaded() {
    let trace = run(vec![
        start(json!({"size": 4096, "info": "namedSticker"})),
        wait(SET, 1),
        settle(),
        count(GET),
        json!(["requests", SET]),
        fail(SET, 0, "STICKERSET_INVALID"),
        settle(),
        events(),
        count(GET),
    ]);
    let request = [
        words(&[0xc8a0ec74, 0x861cc8a0]),
        blob(b"fixture"),
        words(&[0]),
    ]
    .concat();
    assert_eq!(trace, vec![json!(0), json!([request]), json!([]), json!(0)]);
}

#[test]
fn a_sticker_from_a_numbered_pack_is_downloaded_straight_away() {
    let trace = run(vec![
        start(json!({"size": 4096, "info": "numberedSticker", "fileReference": [3]})),
        wait(GET, 1),
        count(SET),
        json!(["requests", GET]),
    ]);
    assert_eq!(trace, vec![json!(0), json!([get(&[3], 0, 4096)])]);
}

#[test]
fn a_resource_that_has_no_server_location_is_never_requested() {
    let trace = run(vec![
        start(json!({"resource": "local", "size": 4096})),
        settle(),
        settle(),
        events(),
        count(GET),
        count(WEB),
    ]);
    assert_eq!(trace, vec![json!([]), json!(0), json!(0)]);
}

#[test]
fn an_expired_document_reference_is_taken_from_the_saved_gifs_and_the_part_retried() {
    let gifs = [
        words(&[0x84a02a0d, 0, 0, 0x1cb5c415, 1, 0x8fd4c4d8, 0]),
        long(77),
        long(88),
        blob(&[2, 2]),
        words(&[1000]),
        blob(b"video/mp4"),
        long(4096),
        words(&[2, 0x1cb5c415, 1, 0x11b58939]),
    ]
    .concat();
    let trace = run(vec![
        start(json!({"size": 4096, "info": "savedGif", "fileReference": [1]})),
        wait(GET, 1),
        fail(GET, 0, "FILE_REFERENCE_EXPIRED"),
        wait(GIFS, 1),
        reply(GIFS, 0, json!(gifs)),
        wait(GET, 2),
        reply(GET, 1, file(5, 4096)),
        json!(["awaitEvents", 3]),
        events(),
        json!(["requests", GET]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([data(0, 5, 4096), size(4096), completed()]),
            json!([get(&[1], 0, 4096), get(&[2, 2], 0, 4096)])
        ]
    );
}

fn speed(peer: i64, message: i64) -> Value {
    json!(["speed", "download", peer, message])
}

#[test]
fn a_premium_flood_wait_on_a_part_reports_the_speed_limit_of_its_message() {
    for (resource, method) in [("document", GET), ("web", WEB)] {
        let trace = run(vec![
            start(json!({"resource": resource, "size": 4096, "message": [55, 9]})),
            wait(method, 1),
            flood(method, 5, "FLOOD_WAIT_5"),
            flood(method, 5, "FLOOD_PREMIUM_WAIT_5"),
            json!(["awaitEvents", 1]),
            settle(),
            events(),
        ]);
        assert_eq!(trace, vec![json!(true), json!(true), json!([speed(55, 9)])]);
    }
}

#[test]
fn a_flood_wait_outside_a_message_reports_no_speed_limit() {
    for extra in [json!({"message": [55]}), json!({})] {
        let mut spec = json!({"size": 4096});
        for (key, value) in extra.as_object().unwrap() {
            spec[key] = value.clone();
        }
        let trace = run(vec![
            start(spec),
            wait(GET, 1),
            flood(GET, 5, "FLOOD_PREMIUM_WAIT_5"),
            settle(),
            settle(),
            events(),
        ]);
        assert_eq!(trace, vec![json!(true), json!([])]);
    }
}

fn redirected(extra: Value, rest: Vec<Value>) -> Vec<Value> {
    let mut spec = json!({"size": 2 * HALF, "intervals": [[0, HALF, 1]]});
    for (key, value) in extra.as_object().unwrap() {
        spec[key] = value.clone();
    }
    let mut actions = vec![
        start(spec),
        wait(GET, 1),
        reply(GET, 0, redirect()),
        wait(CDN, 1),
        wait(HASHES, 1),
    ];
    actions.extend(rest);
    run(actions)
}

#[test]
fn a_premium_flood_wait_on_a_cdn_part_reports_the_speed_limit_too() {
    let trace = redirected(
        json!({"message": [55, 9]}),
        vec![
            flood(CDN, 3, "FLOOD_PREMIUM_WAIT_3"),
            json!(["awaitEvents", 1]),
            events(),
        ],
    );
    assert_eq!(trace, vec![json!(true), json!([speed(55, 9)])]);
}

#[test]
fn cdn_hashes_of_a_megabyte_are_asked_again_for_each_part_fetched_after_another() {
    let chunk = |index: usize| json!(["data", index * 131072, 131072, {"head": hex(CHUNKS[index].1), "count": 131072}]);
    let trace = redirected(
        json!({"size": null, "intervals": [[0, null, 1]]}),
        vec![
            reply(HASHES, 0, hashes()),
            reply(CDN, 0, cdn_zeros(131072)),
            wait(CDN, 2),
            wait(HASHES, 2),
            reply(HASHES, 1, hashes()),
            reply(CDN, 1, cdn_zeros(131072)),
            json!(["awaitEvents", 2]),
            events(),
        ],
    );
    assert_eq!(trace, vec![json!([chunk(0), chunk(1)])]);
}

#[test]
fn a_fetch_of_a_known_size_completes_as_soon_as_the_asked_range_is_done() {
    let trace = run(vec![
        start(json!({"size": 2 * HALF, "intervals": [[0, 16384, 1]]})),
        wait(GET, 1),
        reply(GET, 0, file(6, 16384)),
        json!(["awaitEvents", 3]),
        events(),
        intervals(json!([[0, null, 1]])),
        settle(),
        events(),
        count(GET),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([data(0, 6, 16384), size(2 * HALF), completed()]),
            json!([]),
            json!(1)
        ]
    );
}

#[test]
fn parts_of_one_megabyte_share_a_pending_hash_request_and_a_late_redirect_is_ignored() {
    let trace = run(vec![
        start(json!({"size": 2 * HALF})),
        wait(GET, 2),
        reply(GET, 0, redirect()),
        wait(CDN, 1),
        wait(HASHES, 1),
        reply(GET, 1, redirect()),
        settle(),
        count(CDN),
        json!(["intervalsUntil", [[0, null, 1]], CDN, 2]),
        settle(),
        count(HASHES),
        reply(HASHES, 0, hashes()),
        reply(CDN, 0, cdn_zeros(HALF)),
        reply(CDN, 1, cdn_zeros(HALF)),
        json!(["awaitEvents", 4]),
        events(),
        count(CDN),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(1),
            json!(1),
            json!([
                decrypted(0, 0),
                decrypted(HALF, 4),
                size(2 * HALF),
                completed()
            ]),
            json!(2)
        ]
    );
}

#[test]
fn a_cdn_part_that_is_longer_than_asked_or_refused_is_dropped_silently() {
    for answer in [
        reply(CDN, 0, cdn_zeros(HALF + 16)),
        fail(CDN, 0, "FILE_TOKEN_INVALID"),
    ] {
        let trace = redirected(
            json!({}),
            vec![
                reply(HASHES, 0, hashes()),
                answer,
                settle(),
                settle(),
                events(),
                count(CDN),
                count(GET),
            ],
        );
        assert_eq!(trace, vec![json!([]), json!(1), json!(1)]);
    }
}
