use crate::common::batch;
use serde_json::{json, Value};

const GET_FILE: &str = "upload.getFile";
const GET_WEB: &str = "upload.getWebFile";
const GET_CDN: &str = "upload.getCdnFile";
const HASHES: &str = "upload.getCdnFileHashes";
const REUPLOAD: &str = "upload.reuploadCdnFile";
const METHODS: [&str; 5] = [GET_FILE, GET_WEB, GET_CDN, HASHES, REUPLOAD];

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn long(value: u64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn bytes(value: &[u8]) -> Vec<u8> {
    let length = value.len();
    let mut payload = if length < 254 {
        vec![length as u8]
    } else {
        let [lo, middle, hi, _] = (length as u32).to_le_bytes();
        vec![254, lo, middle, hi]
    };
    payload.extend_from_slice(value);
    payload.resize(payload.len().next_multiple_of(4), 0);
    payload
}

fn file_reply(data: &[u8]) -> Vec<u8> {
    wire([words(&[0x096a18d5, 0xaa963b05, 7200]), bytes(data)])
}

fn web_reply(size: u32, data: &[u8]) -> Vec<u8> {
    wire([
        words(&[0x21e753bc, size]),
        bytes(b"application/octet-stream"),
        words(&[0xaa963b05, 7200]),
        bytes(data),
    ])
}

fn redirect(token: &[u8], key_length: usize, iv_length: usize) -> Vec<u8> {
    wire([
        words(&[0xf18cda44, 4]),
        bytes(token),
        bytes(&vec![0x48; key_length]),
        bytes(&vec![0x50; iv_length]),
        words(&[0x1cb5c415, 0]),
    ])
}

fn cdn_hash_reply(offset: u64, fill: u8) -> Vec<u8> {
    wire([
        words(&[0x1cb5c415, 1, 0xf39b035c]),
        long(offset),
        words(&[131072]),
        bytes(&[fill; 32]),
    ])
}

fn empty_cdn_reply() -> Vec<u8> {
    wire([words(&[0xa99fca4f]), bytes(&[])])
}

fn document(id: u64, size: Option<u64>, reference: Option<&[u8]>) -> Value {
    json!({
        "kind": "document", "dc": 2, "id": id, "hash": id + 2000,
        "size": size, "fileReference": reference
    })
}

fn document_location(id: u64, reference: &[u8]) -> Vec<u8> {
    wire([
        words(&[0xbad07584]),
        long(id),
        long(id + 2000),
        bytes(reference),
        bytes(b""),
    ])
}

fn get_file(location: &[u8], offset: u64, limit: u32) -> Vec<u8> {
    wire([
        words(&[0xbe5335be, 0]),
        location.to_vec(),
        long(offset),
        words(&[limit]),
    ])
}

fn get_web(url: &str, hash: u64, offset: u32, limit: u32) -> Vec<u8> {
    wire([
        words(&[0x24e6818d, 0xc239d686]),
        bytes(url.as_bytes()),
        long(hash),
        words(&[offset, limit]),
    ])
}

fn get_cdn(token: &[u8], offset: u64, limit: u32) -> Vec<u8> {
    wire([
        words(&[0x395f69da]),
        bytes(token),
        long(offset),
        words(&[limit]),
    ])
}

fn get_hashes(token: &[u8], offset: u64) -> Vec<u8> {
    wire([words(&[0x91dc3f31]), bytes(token), long(offset)])
}

fn reference(mut fields: Value) -> Value {
    fields["contentType"] = json!(0);
    fields["randomAccess"] = json!(true);
    fields
}

fn fetch(resource: Value, size: Option<u64>, ranges: &[[u64; 3]], reference: Value) -> Value {
    json!({
        "op": "fetch", "dc": 2, "resource": resource, "size": size,
        "ranges": ranges, "reference": reference
    })
}

fn scenario(replies: Value, routes: Value, actions: Vec<Value>) -> Value {
    json!({"replies": replies, "routes": routes, "methods": METHODS, "actions": actions})
}

fn part(offset: u64, data: &[u8]) -> Value {
    json!(["part", offset, data, 0, data.len(), false])
}

fn outcome(completed: Option<bool>, events: Vec<Value>) -> Value {
    json!({"completed": completed, "events": events})
}

fn finished(events: Vec<Value>) -> Value {
    outcome(Some(true), events)
}

fn requests(entries: &[(&str, Vec<Vec<u8>>)]) -> Value {
    let mut result = json!({});
    for method in METHODS {
        result[method] = json!([]);
    }
    for (method, payloads) in entries {
        result[*method] = json!(payloads);
    }
    result
}

fn observation(trace: Vec<Value>, entries: &[(&str, Vec<Vec<u8>>)]) -> Value {
    json!({"trace": trace, "payloads": requests(entries)})
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (actual, expected)) in batch("linked-uploads", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        assert_eq!(actual, expected, "multipart input {index}");
    }
}

#[test]
fn known_document_clips_the_oversized_part_and_reports_the_short_tail() {
    let file_reference = &[7, 8, 9];
    let location = document_location(12, file_reference);
    let first_request = get_file(&location, 0, 16384);
    let last_request = get_file(&location, 16384, 4096);
    let first = vec![0xa3; 16384];
    let last = vec![0x17; 2616];
    let mut oversized = first.clone();
    oversized.push(0x55);
    let input = scenario(
        json!({}),
        json!({(GET_FILE): {"entries": [
            {"request": first_request, "reply": file_reply(&oversized)},
            {"request": last_request, "reply": file_reply(&last)}
        ], "fallback": "WEBFILE_NOT_AVAILABLE"}}),
        vec![fetch(
            document(12, Some(19000), Some(file_reference)),
            Some(19000),
            &[[0, 19000, 0]],
            reference(json!({"kind": "standalone"})),
        )],
    );
    check([(
        input,
        observation(
            vec![finished(vec![
                part(0, &first),
                part(16384, &last),
                json!(["size", 19000]),
            ])],
            &[(GET_FILE, vec![first_request, last_request])],
        ),
    )]);
}

#[test]
fn unknown_document_prefers_maximum_then_elevated_intervals_and_discovers_eof() {
    let maximum = vec![0x81; 4096];
    let elevated = vec![0x26; 4096];
    let normal = vec![0xab; 4096];
    let last = [10, 20, 30, 40];
    let input = scenario(
        json!({(GET_FILE): [file_reply(&maximum), file_reply(&elevated), file_reply(&normal), file_reply(&last)]}),
        json!({}),
        vec![fetch(
            document(13, None, Some(&[2, 4])),
            None,
            &[
                [1, 7, 0],
                [32769, 32775, 1],
                [65537, 65543, 2],
                [98304, 98315, 0],
            ],
            Value::Null,
        )],
    );
    let location = document_location(13, &[]);
    let payloads = [65536, 32768, 0, 98304]
        .map(|offset| get_file(&location, offset, 4096))
        .to_vec();
    check([(
        input,
        observation(
            vec![finished(vec![
                part(65536, &maximum),
                part(32768, &elevated),
                part(0, &normal),
                part(98304, &last),
                json!(["size", 98308]),
            ])],
            &[(GET_FILE, payloads)],
        ),
    )]);
}

#[test]
fn photo_fetch_preserves_its_location_across_the_one_megabyte_boundary() {
    let file_reference = &[5, 3, 2, 1];
    let location = wire([
        words(&[0x40181ffe]),
        long(15),
        long(2015),
        bytes(file_reference),
        bytes(b"x"),
    ]);
    let first_request = get_file(&location, 1044480, 4096);
    let last_request = get_file(&location, 1048576, 4096);
    let first = vec![0x91; 4096];
    let last = vec![0xf1; 100];
    let input = scenario(
        json!({}),
        json!({(GET_FILE): {"entries": [
            {"request": first_request, "reply": file_reply(&first)},
            {"request": last_request, "reply": file_reply(&last)}
        ], "fallback": "WEBFILE_NOT_AVAILABLE"}}),
        vec![fetch(
            json!({"kind": "photo", "dc": 2, "id": 15, "hash": 2015, "spec": "x",
                   "size": 1048676, "fileReference": file_reference}),
            Some(1048676),
            &[[1044500, 1048676, 0]],
            reference(json!({"kind": "standalone"})),
        )],
    );
    check([(
        input,
        observation(
            vec![finished(vec![
                part(1044480, &first),
                part(1048576, &last),
                json!(["size", 1048676]),
            ])],
            &[(GET_FILE, vec![first_request, last_request])],
        ),
    )]);
}

#[test]
fn avatars_and_sticker_thumbnails_take_their_identity_from_the_supplied_reference() {
    let payload = [1, 17, 71];
    let cases = [
        (
            json!({"kind": "avatar", "dc": 2, "id": 218, "spec": 1}),
            json!({"kind": "avatar", "peer": {"id": 35, "hash": 1035}}),
            wire([
                words(&[0x37257e99, 1, 0xdde8a54c]),
                long(35),
                long(1035),
                long(218),
            ]),
        ),
        (
            json!({"kind": "avatar", "dc": 2, "id": 219, "spec": 0}),
            json!({"kind": "author", "peer": {"id": 35, "hash": 1035}, "author": {"id": 36, "hash": 1036},
                   "message": 8, "namespace": 0, "timestamp": 42, "incoming": true, "secret": false}),
            wire([
                words(&[0x37257e99, 0, 0xdde8a54c]),
                long(36),
                long(1036),
                long(219),
            ]),
        ),
        (
            json!({"kind": "sticker", "dc": 2, "version": 19}),
            json!({"kind": "sticker", "id": 73, "hash": 302}),
            wire([
                words(&[0x9d84f3db, 0x9de7a269]),
                long(73),
                long(302),
                words(&[19]),
            ]),
        ),
    ];
    check(cases.map(|(resource, fields, location)| {
        (
            scenario(
                json!({(GET_FILE): [file_reply(&payload)]}),
                json!({}),
                vec![fetch(resource, None, &[[0, 12, 0]], reference(fields))],
            ),
            observation(
                vec![finished(vec![part(0, &payload), json!(["size", 3])])],
                &[(GET_FILE, vec![get_file(&location, 0, 4096)])],
            ),
        )
    }));
}

#[test]
fn story_document_uses_larger_parts_for_the_same_small_known_size() {
    let mut cases = Vec::new();
    let file_reference = &[91];
    let location = document_location(17, file_reference);
    for (fields, parts) in [
        (
            json!({"kind": "story", "peer": {"id": 6, "hash": 1006}, "fileId": 17,
                   "namespace": 5, "story": 71, "mime": "video/mp4", "size": 37000}),
            vec![(0, 32768, 32768, 93), (32768, 8192, 4232, 94)],
        ),
        (
            json!({"kind": "standalone"}),
            vec![
                (0, 16384, 16384, 93),
                (16384, 16384, 16384, 94),
                (32768, 8192, 4232, 95),
            ],
        ),
    ] {
        let mut replies = Vec::new();
        let mut payloads = Vec::new();
        let mut events = Vec::new();
        for (offset, limit, length, fill) in parts {
            let data = vec![fill; length];
            replies.push(file_reply(&data));
            payloads.push(get_file(&location, offset, limit));
            events.push(part(offset, &data));
        }
        events.push(json!(["size", 37000]));
        cases.push((
            scenario(
                json!({(GET_FILE): replies}),
                json!({}),
                vec![fetch(
                    document(17, Some(37000), Some(file_reference)),
                    Some(37000),
                    &[[0, 37000, 0]],
                    reference(fields),
                )],
            ),
            observation(vec![finished(events)], &[(GET_FILE, payloads)]),
        ));
    }
    check(cases);
}

#[test]
fn web_files_clip_parts_report_unavailable_as_empty_and_surface_fatal_errors() {
    let url = "https://offline.invalid/file";
    let resource = json!({"kind": "web", "url": url, "size": 45000, "hash": 3400});
    let first = vec![0x4d; 4096];
    let last = [1, 2, 3, 4, 5];
    let mut oversized = first.clone();
    oversized.push(0x64);
    let unavailable = fetch(resource.clone(), None, &[[0, 15, 0]], Value::Null);
    let input = scenario(
        json!({(GET_WEB): [web_reply(45000, &oversized), web_reply(45000, &last),
                          "WEBFILE_NOT_AVAILABLE", "WEBFILE_ACCESS_DENIED"]}),
        json!({}),
        vec![
            fetch(
                resource,
                None,
                &[[8194, 12285, 0], [12288, 12310, 0]],
                Value::Null,
            ),
            unavailable.clone(),
            unavailable,
        ],
    );
    check([(
        input,
        observation(
            vec![
                finished(vec![
                    part(8192, &first),
                    part(12288, &last),
                    json!(["size", 12293]),
                ]),
                finished(vec![json!(["size", 0])]),
                outcome(Some(false), Vec::new()),
            ],
            &[(
                GET_WEB,
                [8192, 12288, 0, 0]
                    .map(|offset| get_web(url, 3400, offset, 4096))
                    .to_vec(),
            )],
        ),
    )]);
}

#[test]
fn a_known_empty_document_skips_transport_and_unavailable_master_files_do_not_retry() {
    let resource = document(19, None, None);
    let input = scenario(
        json!({(GET_FILE): ["WEBFILE_NOT_AVAILABLE"]}),
        json!({}),
        vec![
            fetch(resource.clone(), Some(0), &[[0, 18000, 0]], Value::Null),
            json!({"op": "payloads", "methods": [GET_FILE]}),
            fetch(resource, None, &[[0, 18000, 0]], Value::Null),
        ],
    );
    let empty = finished(vec![json!(["size", 0])]);
    check([(
        input,
        observation(
            vec![empty.clone(), json!({(GET_FILE): []}), empty],
            &[(
                GET_FILE,
                vec![get_file(&document_location(19, &[]), 0, 16384)],
            )],
        ),
    )]);
}

#[test]
fn cdn_redirect_reads_master_hashes_and_emits_an_empty_part_at_eof() {
    let token = &[0x99, 0x52, 0xa0];
    let input = scenario(
        json!({(GET_FILE): [redirect(token, 32, 16)], (GET_CDN): [empty_cdn_reply()],
               (HASHES): [cdn_hash_reply(0, 0x7a)]}),
        json!({}),
        vec![fetch(
            document(20, None, None),
            None,
            &[[0, 131072, 0]],
            Value::Null,
        )],
    );
    check([(
        input,
        observation(
            vec![finished(vec![part(0, &[]), json!(["size", 0])])],
            &[
                (
                    GET_FILE,
                    vec![get_file(&document_location(20, &[]), 0, 131072)],
                ),
                (GET_CDN, vec![get_cdn(token, 0, 131072)]),
                (HASHES, vec![get_hashes(token, 0)]),
            ],
        ),
    )]);
}

#[test]
fn malformed_cdn_redirects_terminate_before_issuing_cdn_requests() {
    let token = &[1, 23];
    let action = fetch(
        document(21, None, None),
        None,
        &[[0, 131072, 2]],
        Value::Null,
    );
    let input = scenario(
        json!({(GET_FILE): [redirect(token, 31, 16), redirect(token, 32, 17)]}),
        json!({}),
        vec![action.clone(), action],
    );
    check([(
        input,
        observation(
            vec![outcome(Some(false), Vec::new()); 2],
            &[(
                GET_FILE,
                vec![get_file(&document_location(21, &[]), 0, 131072); 2],
            )],
        ),
    )]);
}

#[test]
fn cdn_reupload_uses_master_tokens_and_retries_the_same_part_after_the_reupload_error() {
    super::require_linked_backend();
    let token = &[3, 8, 2];
    let request_token = &[7, 9];
    let input = scenario(
        json!({
            (GET_FILE): [redirect(token, 32, 16)],
            (GET_CDN): [wire([words(&[0xeea8e46e]), bytes(request_token)]), empty_cdn_reply()],
            (REUPLOAD): ["REUPLOAD_FIXTURE"]
        }),
        json!({(HASHES): {"entries": [], "fallback": cdn_hash_reply(0, 0x21)}}),
        vec![fetch(
            document(22, None, None),
            None,
            &[[0, 131072, 0]],
            Value::Null,
        )],
    );
    let mut results = batch("linked-uploads", &[input]);
    let actual = &mut results[0];
    actual["payloads"][HASHES].as_array_mut().unwrap().dedup();
    assert_eq!(
        *actual,
        observation(
            vec![finished(vec![part(0, &[]), json!(["size", 0])])],
            &[
                (
                    GET_FILE,
                    vec![get_file(&document_location(22, &[]), 0, 131072)]
                ),
                (GET_CDN, vec![get_cdn(token, 0, 131072); 2]),
                (HASHES, vec![get_hashes(token, 0)]),
                (
                    REUPLOAD,
                    vec![wire([
                        words(&[0x9b2754a8]),
                        bytes(token),
                        bytes(request_token)
                    ])]
                ),
            ],
        ),
    );
}

#[test]
fn updating_intervals_preserves_filled_ranges_and_waits_for_new_work() {
    let first = vec![0x54; 4096];
    let second = [0x35, 0x67];
    let mut start = fetch(document(23, None, None), None, &[[0, 4096, 0]], Value::Null);
    start["op"] = json!("start");
    let input = scenario(
        json!({(GET_FILE): [file_reply(&first), file_reply(&second)]}),
        json!({}),
        vec![
            start,
            json!({"op": "wait", "count": 1, "terminal": false}),
            json!({"op": "payloads", "methods": [GET_FILE]}),
            json!({"op": "update", "ranges": [[0, 4116, 1]]}),
            json!({"op": "wait", "count": 0, "terminal": true}),
        ],
    );
    let location = document_location(23, &[]);
    let initial = get_file(&location, 0, 4096);
    check([(
        input,
        observation(
            vec![
                Value::Null,
                outcome(None, vec![part(0, &first)]),
                json!({(GET_FILE): [initial]}),
                Value::Null,
                finished(vec![
                    part(0, &first),
                    part(4096, &second),
                    json!(["size", 4098]),
                ]),
            ],
            &[(GET_FILE, vec![initial, get_file(&location, 4096, 4096)])],
        ),
    )]);
}
