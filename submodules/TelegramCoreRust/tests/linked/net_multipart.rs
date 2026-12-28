use serde_json::{json, Value};

const GET: &str = "upload.getFile";
const WEB: &str = "upload.getWebFile";
const CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const REUPLOAD: &str = "upload.reuploadCdnFile";
const USERS: &str = "users.getUsers";
const MESSAGES: &str = "messages.getMessages";
const SET: &str = "messages.getStickerSet";
const KEYSTREAM: &str = "67db22aa534c49d620a5eb79245f101e609bd50f6ad76df665f048ba8c5fd706481bde6679e9569e3e625fe8da656afd";
const KEYSTREAM_HASH: &str = "5be9abaa6d743840b4ebb3937b90089a6372ec364818b723cc6b5dc2729d4fb8";
const ZEROS_DECRYPTED: &str = "9e18cd2e48b78b739f4a7d5da5a7a43c50bf2a997ee478303338b7a8dc5b7b43ecf1bb2ee0984bf970eb44bb4240d3f74264dae5a98d25ade175b5300cd78277";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_multipart", &[json!({"actions": actions})]);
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

fn text(value: &str) -> Vec<u8> {
    blob(value.as_bytes())
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn file(byte: u8, count: usize) -> Vec<u8> {
    [
        words(&[0x096a18d5, 0x40bc6f52, 0]),
        blob(&vec![byte; count]),
    ]
    .concat()
}

fn peer(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1)].concat()
}

fn get_location(location: Vec<u8>, offset: i64, limit: u32) -> Vec<u8> {
    [
        words(&[0xbe5335be, 0]),
        location,
        long(offset),
        words(&[limit]),
    ]
    .concat()
}

fn photo_location(big: u32, user: i64, photo: i64) -> Vec<u8> {
    [words(&[0x37257e99, big]), peer(user), long(photo)].concat()
}

fn small(offset: i64, limit: u32) -> Vec<u8> {
    get_location(photo_location(0, 55, 700), offset, limit)
}

fn reply(method: &str, replies: Vec<Value>) -> Value {
    json!(["reply", method, replies])
}

fn avatar_info() -> Value {
    json!({"kind": "avatar", "peer": ["user", 55, 56]})
}

fn avatar(size: &str) -> Value {
    json!({"resource": ["avatar", 700, size], "info": avatar_info(), "intervals": all()})
}

fn all() -> Value {
    json!([[0, null, 0]])
}

fn start(spec: Value) -> Value {
    json!(["start", spec])
}

fn finish(events: usize) -> [Value; 2] {
    [json!(["awaitEvents", events]), json!(["events"])]
}

fn part(offset: i64, byte: u8, count: usize) -> Value {
    json!(["data", offset, count, [[byte, count]]])
}

fn size(value: i64) -> Value {
    json!(["size", value])
}

fn completed() -> Value {
    json!(["completed"])
}

#[test]
fn a_profile_photo_of_unknown_size_is_read_in_128k_parts_until_a_short_one() {
    let mut actions = vec![
        reply(GET, vec![json!(file(1, 131072)), json!(file(2, 100))]),
        start(avatar("small")),
    ];
    actions.extend(finish(4));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 131072),
                part(131072, 2, 100),
                size(131172),
                completed()
            ]),
            json!([small(0, 131072), small(131072, 131072)]),
        ]
    );
}

#[test]
fn a_big_photo_uses_the_big_flag_and_the_standalone_entry_behaves_alike() {
    let mut spec = avatar("big");
    spec["standalone"] = json!(true);
    let mut actions = vec![reply(GET, vec![json!(file(3, 10))]), start(spec)];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([part(0, 3, 10), size(10), completed()]),
            json!([get_location(photo_location(1, 55, 700), 0, 131072)]),
        ]
    );
}

#[test]
fn a_known_small_size_is_fetched_in_16k_parts_and_a_short_part_shrinks_it() {
    let mut spec = avatar("small");
    spec["size"] = json!(40000);
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(file(1, 16384)),
                json!(file(2, 16384)),
                json!(file(3, 6000)),
            ],
        ),
        start(spec),
    ];
    actions.extend(finish(5));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 16384),
                part(16384, 2, 16384),
                part(32768, 3, 6000),
                size(38768),
                completed()
            ]),
            json!([small(0, 16384), small(16384, 16384), small(32768, 8192)]),
        ]
    );
}

#[test]
fn parts_never_cross_a_megabyte_and_shrink_to_a_divisor_of_it() {
    let mut spec = avatar("small");
    spec["size"] = json!(600000);
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(file(1, 524288)),
                json!(file(2, 65536)),
                json!(file(3, 8192)),
                json!(file(4, 1984)),
            ],
        ),
        start(spec),
    ];
    actions.extend(finish(6));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 524288),
                part(524288, 2, 65536),
                part(589824, 3, 8192),
                part(598016, 4, 1984),
                size(600000),
                completed()
            ]),
            json!([
                small(0, 524288),
                small(524288, 65536),
                small(589824, 8192),
                small(598016, 4096),
            ]),
        ]
    );
}

#[test]
fn an_unaligned_range_is_widened_to_4k_and_delivered_whole() {
    let mut spec = avatar("small");
    spec["intervals"] = json!([[100, 5000, 0]]);
    let mut actions = vec![reply(GET, vec![json!(file(1, 8192))]), start(spec)];
    actions.extend(finish(1));
    actions.push(json!(["settle", 0.3]));
    actions.push(json!(["events"]));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([part(0, 1, 8192)]),
            json!([]),
            json!([small(0, 8192)])
        ]
    );
}

#[test]
fn a_range_across_a_megabyte_is_split_at_the_boundary() {
    let mut spec = avatar("small");
    spec["intervals"] = json!([[1040384, 1056768, 0]]);
    let mut actions = vec![
        reply(GET, vec![json!(file(1, 8192)), json!(file(2, 8192))]),
        start(spec),
    ];
    actions.extend(finish(2));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([part(1040384, 1, 8192), part(1048576, 2, 8192)]),
            json!([small(1040384, 8192), small(1048576, 8192)]),
        ]
    );
}

#[test]
fn higher_priority_ranges_are_requested_first() {
    let mut spec = avatar("small");
    spec["size"] = json!(65536);
    spec["intervals"] = json!([[0, 16384, 0], [16384, 32768, 1], [32768, 49152, 2]]);
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!(file(3, 16384)),
                json!(file(2, 16384)),
                json!(file(1, 16384)),
            ],
        ),
        start(spec),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(
        trace[1],
        json!([small(32768, 16384), small(16384, 16384), small(0, 16384)])
    );
}

#[test]
fn a_refused_part_is_dropped_until_the_ranges_change() {
    let mut actions = vec![
        reply(GET, vec![json!("LOCATION_INVALID"), json!(file(1, 10))]),
        start(avatar("small")),
        json!(["awaitRequests", GET, 1]),
        json!(["settle", 0.3]),
        json!(["events"]),
        json!(["count", GET]),
        json!(["intervals", all()]),
    ];
    actions.extend(finish(3));
    actions.push(json!(["count", GET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([]),
            json!(1),
            json!([part(0, 1, 10), size(10), completed()]),
            json!(2),
        ]
    );
}

fn user_with_photo(id: i64, photo: i64) -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 0x23, 0]),
        long(id),
        long(id + 1),
        text("Sender"),
        words(&[0x82d1f706, 0]),
        long(photo),
        words(&[2]),
    ]
    .concat()
}

#[test]
fn an_expired_photo_is_looked_up_again_and_requested_under_its_new_id() {
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!("FILE_REFERENCE_EXPIRED"),
                json!("FILEREF_INVALID"),
                json!(file(1, 10)),
            ],
        ),
        reply(
            USERS,
            vec![
                json!(vector(&[user_with_photo(55, 701)])),
                json!(vector(&[user_with_photo(55, 702)])),
            ],
        ),
        start(avatar("small")),
    ];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", USERS]));
    let trace = run(actions);
    let request = |photo: i64| get_location(photo_location(0, 55, photo), 0, 131072);
    assert_eq!(
        trace,
        vec![
            json!([part(0, 1, 10), size(10), completed()]),
            json!([request(700), request(701), request(702)]),
            json!(2),
        ]
    );
}

#[test]
fn without_a_usable_reference_the_fetch_stays_silent() {
    let spec = |extra: Value| {
        let mut spec = json!({"resource": ["avatar", 700, "small"], "intervals": all()});
        for (key, value) in extra.as_object().unwrap() {
            spec[key.as_str()] = value.clone();
        }
        spec
    };
    let cases = [
        spec(json!({})),
        spec(json!({"info": {"kind": "standalone"}})),
        spec(json!({"info": {"kind": "story"}})),
        spec(json!({"resource": ["avatar", null, "small"], "info": avatar_info()})),
        spec(json!({"resource": ["local"], "info": avatar_info()})),
        spec(json!({"resource": ["thumb", 3], "info": {"kind": "standalone"}})),
        spec(json!({"resource": ["thumb", 3]})),
    ];
    let mut actions = Vec::new();
    for case in cases {
        actions.push(start(case));
        actions.push(json!(["settle", 0.2]));
        actions.push(json!(["events"]));
        actions.push(json!(["dispose"]));
    }
    actions.push(json!(["count", GET]));
    let trace = run(actions);
    let mut expected = vec![json!([]); 7];
    expected.push(json!(0));
    assert_eq!(trace, expected);
}

#[test]
fn an_expired_reference_without_a_revalidation_context_stays_silent() {
    let mut spec = avatar("small");
    spec["revalidate"] = json!(false);
    let trace = run(vec![
        reply(GET, vec![json!("FILE_REFERENCE_EXPIRED")]),
        start(spec),
        json!(["awaitRequests", GET, 1]),
        json!(["settle", 0.3]),
        json!(["events"]),
        json!(["count", GET]),
        json!(["count", USERS]),
    ]);
    assert_eq!(trace, vec![json!([]), json!(1), json!(0)]);
}

#[test]
fn an_author_photo_uses_the_author_as_the_peer_and_finds_one_when_missing() {
    let known = json!({"kind": "author", "peer": ["user", 55, 56], "author": ["user", 57, 58]});
    let mut spec = avatar("small");
    spec["info"] = known;
    let mut unknown = avatar("small");
    unknown["info"] = json!({"kind": "author", "peer": ["user", 55, 56]});
    let message = [
        words(&[0xf901a47e, 0, 0, 8, 0x59511722]),
        long(55),
        words(&[100]),
        text("hi"),
    ]
    .concat();
    let messages = [
        words(&[0x1d73e7ea]),
        vector(&[message]),
        vector(&[]),
        vector(&[]),
        vector(&[user_with_photo(55, 700)]),
    ]
    .concat();
    let mut actions = vec![
        reply(GET, vec![json!(file(1, 10)), json!(file(2, 10))]),
        reply(MESSAGES, vec![json!(messages)]),
        start(spec),
    ];
    actions.extend(finish(3));
    actions.push(json!(["dispose"]));
    actions.push(start(unknown));
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", MESSAGES]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([part(0, 1, 10), size(10), completed()]),
            json!([part(0, 2, 10), size(10), completed()]),
            json!([
                get_location(photo_location(0, 57, 700), 0, 131072),
                get_location(photo_location(0, 55, 700), 0, 131072),
            ]),
            json!(1),
        ]
    );
}

fn thumbnail_location(version: u32) -> Vec<u8> {
    [
        words(&[0x9d84f3db, 0x9de7a269]),
        long(600),
        long(601),
        words(&[version]),
    ]
    .concat()
}

#[test]
fn a_sticker_pack_thumbnail_is_addressed_by_pack_and_version() {
    let pack = [
        words(&[0x6e153f16, 0x2dd14edc, 0x10]),
        long(600),
        long(601),
        text("Pack"),
        text("pack"),
        vector(&[[words(&[0x75c78e60]), text("s"), words(&[100, 100, 10])].concat()]),
        words(&[2, 5, 0, 3]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let spec = |version: Value| json!({"resource": ["thumb", version], "info": {"kind": "pack"}, "intervals": all()});
    let mut actions = vec![
        reply(GET, vec![json!(file(1, 10)), json!(file(2, 10))]),
        reply(SET, vec![json!(pack)]),
        start(spec(json!(3))),
    ];
    actions.extend(finish(3));
    actions.push(json!(["dispose"]));
    actions.push(start(spec(Value::Null)));
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    actions.push(json!(["count", SET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([part(0, 1, 10), size(10), completed()]),
            json!([part(0, 2, 10), size(10), completed()]),
            json!([
                get_location(thumbnail_location(3), 0, 131072),
                get_location(thumbnail_location(5), 0, 131072),
            ]),
            json!(1),
        ]
    );
}

fn web_request(offset: u32, limit: u32) -> Vec<u8> {
    [
        words(&[0x24e6818d, 0xc239d686]),
        text("http://w"),
        long(9),
        words(&[offset, limit]),
    ]
    .concat()
}

fn web_file(byte: u8, count: usize) -> Vec<u8> {
    [
        words(&[0x21e753bc, count as u32]),
        text("image/jpeg"),
        words(&[0x007efe0e, 100]),
        blob(&vec![byte; count]),
    ]
    .concat()
}

fn web() -> Value {
    json!({"resource": ["web", "http://w", 10, 9], "intervals": all()})
}

#[test]
fn a_web_file_is_read_through_the_web_method_and_cut_to_the_limit() {
    let mut actions = vec![
        reply(WEB, vec![json!(web_file(1, 131080)), json!(web_file(2, 5))]),
        start(web()),
    ];
    actions.extend(finish(4));
    actions.push(json!(["requests", WEB]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 131072),
                part(131072, 2, 5),
                size(131077),
                completed()
            ]),
            json!([web_request(0, 131072), web_request(131072, 131072)]),
        ]
    );
}

#[test]
fn web_errors_end_the_file_fail_it_or_leave_it_waiting() {
    let mut actions = vec![reply(
        WEB,
        vec![
            json!("WEBFILE_NOT_AVAILABLE"),
            json!("BAD_REQUEST"),
            json!("FILE_REFERENCE_EXPIRED"),
        ],
    )];
    for events in [2, 1] {
        actions.push(start(web()));
        actions.extend(finish(events));
        actions.push(json!(["dispose"]));
    }
    actions.push(start(web()));
    actions.push(json!(["awaitRequests", WEB, 3]));
    actions.push(json!(["settle", 0.3]));
    actions.push(json!(["events"]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![json!([size(0), completed()]), json!([["error"]]), json!([]),]
    );
}

fn secret(decrypted: i64) -> Value {
    let key: Vec<u8> = (0..32).collect();
    let iv: Vec<u8> = (64..96).collect();
    let mut spec = avatar("small");
    spec["key"] = json!(key);
    spec["iv"] = json!(iv);
    spec["decryptedSize"] = json!(decrypted);
    spec
}

#[test]
fn an_encrypted_part_is_decrypted_and_cut_to_the_real_size() {
    let mut actions = vec![reply(GET, vec![json!(file(0, 64))]), start(secret(40))];
    actions.extend(finish(4));
    let trace = run(actions);
    let plain: Vec<u8> = hex(ZEROS_DECRYPTED)[..40].to_vec();
    assert_eq!(
        trace,
        vec![json!([
            ["reset"],
            ["data", 0, 40, [plain]],
            size(40),
            completed()
        ])]
    );
}

fn redirect(key_length: u8) -> Vec<u8> {
    let listed = [
        words(&[0xf39b035c]),
        long(0),
        words(&[131072]),
        blob(&[0; 32]),
    ]
    .concat();
    let key: Vec<u8> = (0..key_length).collect();
    let iv: Vec<u8> = (100..116).collect();
    [
        words(&[0xf18cda44, 4]),
        blob(&[1, 2, 3, 4]),
        blob(&key),
        blob(&iv),
        vector(&[listed]),
    ]
    .concat()
}

fn cdn_file(data: &[u8]) -> Vec<u8> {
    [words(&[0xa99fca4f]), blob(data)].concat()
}

fn hashes(entries: &[(i64, Vec<u8>)]) -> Vec<u8> {
    let entries: Vec<Vec<u8>> = entries
        .iter()
        .map(|(offset, hash)| {
            [
                words(&[0xf39b035c]),
                long(*offset),
                words(&[131072]),
                blob(hash),
            ]
            .concat()
        })
        .collect();
    vector(&entries)
}

fn cdn_request(offset: i64, limit: u32) -> Vec<u8> {
    [
        words(&[0x395f69da]),
        blob(&[1, 2, 3, 4]),
        long(offset),
        words(&[limit]),
    ]
    .concat()
}

fn hashes_request(offset: i64) -> Vec<u8> {
    [words(&[0x91dc3f31]), blob(&[1, 2, 3, 4]), long(offset)].concat()
}

fn keystream(count: usize) -> Value {
    json!(["data", 0, count, [hex(KEYSTREAM)[..count].to_vec()]])
}

#[test]
fn a_redirected_part_comes_from_the_cdn_decrypted_and_hash_checked() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(32))]),
        reply(
            CDN,
            vec![
                json!([words(&[0xeea8e46e]), blob(&[7, 7])].concat()),
                json!(cdn_file(&[0; 48])),
            ],
        ),
        reply(HASHES, vec![json!(hashes(&[(0, hex(KEYSTREAM_HASH))])); 2]),
        reply(REUPLOAD, vec![json!(vector(&[]))]),
        start(avatar("small")),
    ];
    actions.extend(finish(3));
    for method in [GET, CDN, HASHES, REUPLOAD] {
        actions.push(json!(["requests", method]));
    }
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([keystream(48), size(48), completed()]),
            json!([small(0, 131072)]),
            json!([cdn_request(0, 131072), cdn_request(0, 131072)]),
            json!([hashes_request(0), hashes_request(0)]),
            json!(vec![[
                words(&[0x9b2754a8]),
                blob(&[1, 2, 3, 4]),
                blob(&[7, 7])
            ]
            .concat()]),
        ]
    );
}

#[test]
fn a_cdn_part_with_a_wrong_or_missing_hash_is_never_delivered() {
    let wrong = vec![0u8; 32];
    for reply_hashes in [
        json!(hashes(&[(0, wrong)])),
        json!(hashes(&[])),
        json!("BAD_REQUEST"),
    ] {
        let trace = run(vec![
            reply(GET, vec![json!(redirect(32))]),
            reply(CDN, vec![json!(cdn_file(&[0; 48]))]),
            reply(HASHES, vec![reply_hashes]),
            start(avatar("small")),
            json!(["awaitRequests", HASHES, 1]),
            json!(["settle", 0.3]),
            json!(["events"]),
            json!(["count", CDN]),
        ]);
        assert_eq!(trace, vec![json!([]), json!(1)]);
    }
}

#[test]
fn an_empty_cdn_part_ends_the_file_once_a_hash_is_listed_for_it() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(32))]),
        reply(CDN, vec![json!(cdn_file(&[]))]),
        reply(HASHES, vec![json!(hashes(&[(0, vec![0; 32])]))]),
        start(avatar("small")),
    ];
    actions.extend(finish(3));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![json!([["data", 0, 0, []], size(0), completed()])]
    );
}

#[test]
fn a_redirect_with_a_bad_key_fails_the_fetch() {
    let mut actions = vec![
        reply(GET, vec![json!(redirect(16))]),
        start(avatar("small")),
    ];
    actions.extend(finish(1));
    actions.push(json!(["count", CDN]));
    let trace = run(actions);
    assert_eq!(trace, vec![json!([["error"]]), json!(0)]);
}

#[test]
fn a_redownload_after_an_expired_reference_abandons_the_parts_in_flight() {
    let mut spec = avatar("small");
    spec["size"] = json!(40000);
    let late = |byte: u8| json!({"delay": 1500, "bytes": file(byte, 16384)});
    let mut actions = vec![
        reply(
            GET,
            vec![
                json!("FILE_REFERENCE_EXPIRED"),
                late(9),
                late(9),
                json!(file(1, 16384)),
                json!(file(2, 16384)),
                json!(file(3, 7232)),
            ],
        ),
        reply(USERS, vec![json!(vector(&[user_with_photo(55, 701)]))]),
        start(spec),
    ];
    actions.extend(finish(5));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    let request = |photo: i64, offset: i64, limit: u32| {
        get_location(photo_location(0, 55, photo), offset, limit)
    };
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 16384),
                part(16384, 2, 16384),
                part(32768, 3, 7232),
                size(40000),
                completed()
            ]),
            json!([
                request(700, 0, 16384),
                request(700, 16384, 16384),
                request(700, 32768, 8192),
                request(701, 0, 16384),
                request(701, 16384, 16384),
                request(701, 32768, 8192),
            ]),
        ]
    );
}

#[test]
fn a_story_reference_reads_a_large_web_file_in_half_megabyte_parts() {
    let mut spec = web();
    spec["info"] = json!({"kind": "story"});
    spec["size"] = json!(600000);
    let mut actions = vec![
        reply(
            WEB,
            vec![
                json!(web_file(1, 524288)),
                json!(web_file(2, 65536)),
                json!(web_file(3, 8192)),
                json!(web_file(4, 1984)),
            ],
        ),
        start(spec),
    ];
    actions.extend(finish(6));
    actions.push(json!(["requests", WEB]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            json!([
                part(0, 1, 524288),
                part(524288, 2, 65536),
                part(589824, 3, 8192),
                part(598016, 4, 1984),
                size(600000),
                completed()
            ]),
            json!([
                web_request(0, 524288),
                web_request(524288, 65536),
                web_request(589824, 8192),
                web_request(598016, 4096),
            ]),
        ]
    );
}

#[test]
fn with_experimental_downloads_off_a_document_is_read_without_asking_for_the_cdn() {
    let spec = json!({"resource": ["document"], "info": {"kind": "helperResource"},
        "intervals": [[0, 4096, 0]], "size": 4096});
    let mut actions = vec![reply(GET, vec![json!(file(1, 4096))]), start(spec)];
    actions.push(json!(["awaitRequests", GET, 1]));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    let location = [
        words(&[0xbad07584]),
        long(77),
        long(88),
        blob(&[1]),
        blob(&[]),
    ]
    .concat();
    let request = [words(&[0xbe5335be, 0]), location, long(0), words(&[4096])].concat();
    assert_eq!(trace, vec![json!(vec![request])]);
}

#[test]
fn a_helper_made_reference_addresses_the_photo() {
    let mut spec = avatar("small");
    spec["info"] = json!({"kind": "helperReference", "peer": ["user", 55, 56]});
    let mut actions = vec![reply(GET, vec![json!(file(1, 10))]), start(spec)];
    actions.extend(finish(3));
    actions.push(json!(["requests", GET]));
    let trace = run(actions);
    assert_eq!(trace[1], json!([small(0, 131072)]));
}
