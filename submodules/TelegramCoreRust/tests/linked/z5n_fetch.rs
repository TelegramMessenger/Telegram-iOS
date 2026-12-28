use serde_json::{json, Value};

const SUITE: &str = "linked-z5n_fetch";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn tl_bytes(bytes: &[u8]) -> Value {
    let mut out: Vec<Value> = Vec::new();
    let len = bytes.len();
    if len < 254 {
        out.push(json!(len as u8));
        for &b in bytes {
            out.push(json!(b));
        }
        let pad = (4 - ((1 + len) % 4)) % 4;
        for _ in 0..pad {
            out.push(json!(0));
        }
    } else {
        out.push(json!(254));
        out.push(json!((len & 0xff) as u8));
        out.push(json!(((len >> 8) & 0xff) as u8));
        out.push(json!(((len >> 16) & 0xff) as u8));
        for &b in bytes {
            out.push(json!(b));
        }
        let pad = (4 - (len % 4)) % 4;
        for _ in 0..pad {
            out.push(json!(0));
        }
    }
    Value::Array(out)
}

fn tl_bytes_run(byte: u8, len: usize) -> Vec<Value> {
    let mut out = Vec::new();
    if len < 254 {
        out.push(json!(len as u8));
        if len > 0 {
            out.push(json!([byte, len]));
        }
        let pad = (4 - ((1 + len) % 4)) % 4;
        if pad > 0 {
            out.push(json!([0, pad]));
        }
    } else {
        out.push(json!(254));
        out.push(json!((len & 0xff) as u8));
        out.push(json!(((len >> 8) & 0xff) as u8));
        out.push(json!(((len >> 16) & 0xff) as u8));
        out.push(json!([byte, len]));
        let pad = (4 - (len % 4)) % 4;
        if pad > 0 {
            out.push(json!([0, pad]));
        }
    }
    out
}

fn push_u32(out: &mut Vec<Value>, value: u32) {
    for b in value.to_le_bytes() {
        out.push(json!(b));
    }
}

fn upload_file_reply(byte: u8, len: usize) -> Value {
    let mut out = Vec::new();
    push_u32(&mut out, 0x096a18d5);
    push_u32(&mut out, 0xaa963b05);
    push_u32(&mut out, 100);
    out.extend(tl_bytes_run(byte, len));
    Value::Array(out)
}

fn upload_cdn_file_reply(byte: u8, len: usize) -> Value {
    let mut out = Vec::new();
    push_u32(&mut out, 0xa99fca4f);
    out.extend(tl_bytes_run(byte, len));
    Value::Array(out)
}

fn upload_file_cdn_redirect_reply(dc_id: u32, token: &[u8], key: &[u8], iv: &[u8]) -> Value {
    let mut out = Vec::new();
    push_u32(&mut out, 0xf18cda44);
    push_u32(&mut out, dc_id);
    if let Value::Array(items) = tl_bytes(token) {
        out.extend(items);
    }
    if let Value::Array(items) = tl_bytes(key) {
        out.extend(items);
    }
    if let Value::Array(items) = tl_bytes(iv) {
        out.extend(items);
    }
    push_u32(&mut out, 0x1cb5c415);
    push_u32(&mut out, 0);
    Value::Array(out)
}

fn empty_hashes_reply() -> Value {
    let mut out = Vec::new();
    push_u32(&mut out, 0x1cb5c415);
    push_u32(&mut out, 0);
    Value::Array(out)
}

fn get_file(flags: u32, offset: i64, limit: u32) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend(0xbe5335beu32.to_le_bytes());
    out.extend(flags.to_le_bytes());
    out.extend(0xbad07584u32.to_le_bytes());
    out.extend(77i64.to_le_bytes());
    out.extend(88i64.to_le_bytes());
    out.extend([0u8; 8]);
    out.extend(offset.to_le_bytes());
    out.extend(limit.to_le_bytes());
    out
}

#[test]
fn fetch_v2_redirect_with_a_short_key_goes_back_to_the_datacenter_once() {
    let iv: Vec<u8> = vec![7; 16];
    let redirect = upload_file_cdn_redirect_reply(203, &[1, 2, 3], &[], &iv);
    let out = call(json!({
        "actions": [
            ["startV2", {"size": 4096, "intervals": [[0, 4096, 1]]}],
            ["await", "upload.getFile", 1],
            ["reply", "upload.getFile", [0], redirect],
            ["await", "upload.getFile", 2],
            ["reply", "upload.getFile", [1], redirect],
            ["awaitEvents", 2],
            ["count", "upload.getCdnFile"],
            ["payloads", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([
            0,
            [get_file(2, 0, 4096), get_file(0, 0, 4096)],
            [["size", 4096], ["error"]]
        ])
    );
}

#[test]
fn legacy_multipart_fetch_fails_on_a_redirect_with_a_short_key() {
    let iv: Vec<u8> = vec![9; 16];
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 4096, "intervals": [[0, 4096, 1]]}],
            ["await", "upload.getFile", 1],
            ["reply", "upload.getFile", [0], upload_file_cdn_redirect_reply(203, &[8, 9], &[], &iv)],
            ["awaitEvents", 1],
            ["count", "upload.getCdnFile"],
            ["payloads", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(out, json!([0, [get_file(0, 0, 4096)], [["error"]]]));
}

#[test]
fn legacy_multipart_fetch_asks_for_hashes_again_after_a_failed_cluster() {
    let key: Vec<u8> = vec![3; 32];
    let iv: Vec<u8> = vec![4; 16];
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 4096, "intervals": [[0, 4096, 1]]}],
            ["await", "upload.getFile", 1],
            ["reply", "upload.getFile", [0], upload_file_cdn_redirect_reply(203, &[5, 6], &key, &iv)],
            ["await", "upload.getCdnFile", 1],
            ["await", "upload.getCdnFileHashes", 1],
            ["fail", "upload.getCdnFileHashes", 0, 400, "HASH_REFUSED"],
            ["awaitCancelled", "upload.getCdnFile", 0],
            ["intervals", [[0, 4096, 2]]],
            ["await", "upload.getCdnFile", 2],
            ["await", "upload.getCdnFileHashes", 2],
            ["count", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(out, json!([1, []]));
}

#[test]
fn legacy_multipart_fetch_disposed_from_its_data_handler_asks_for_nothing_more() {
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 8388608, "intervals": [[0, 8388608, 1]]}],
            ["await", "upload.getFile", 8],
            ["disposeOnData"],
            ["reply", "upload.getFile", [0], upload_file_reply(0x61, 524288)],
            ["awaitEvents", 1],
            ["awaitCancelled", "upload.getFile", 1],
            ["awaitCancelled", "upload.getFile", 2],
            ["awaitCancelled", "upload.getFile", 3],
            ["awaitCancelled", "upload.getFile", 4],
            ["awaitCancelled", "upload.getFile", 5],
            ["awaitCancelled", "upload.getFile", 6],
            ["awaitCancelled", "upload.getFile", 7],
            ["count", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(out, json!([8, [["data", 0, 524288, 0x61]]]));
}

#[test]
fn legacy_multipart_fetch_asks_twice_for_a_block_shared_by_two_intervals() {
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 4096, "intervals": [[0, 100, 1], [200, 300, 1]]}],
            ["await", "upload.getFile", 2],
            ["payloads", "upload.getFile"],
            ["reply", "upload.getFile", [1], upload_file_reply(0x62, 4096)],
            ["awaitEvents", 3],
            ["cancelled", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([
            [get_file(0, 0, 4096), get_file(0, 0, 4096)],
            [false, false],
            [["data", 0, 4096, 0x62], ["size", 4096], ["completed"]]
        ])
    );
}

#[test]
fn legacy_multipart_fetch_ignores_answers_of_requests_it_lost_track_of() {
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 4096, "messageId": 41, "intervals": [[0, 100, 1], [200, 300, 1], [400, 500, 1]]}],
            ["await", "upload.getFile", 3],
            ["flood", "upload.getFile", 0, 0, "FLOOD_PREMIUM_WAIT_0"],
            ["awaitSpeed", 1],
            ["speed"],
            ["dispose"],
            ["awaitCancelled", "upload.getFile", 2],
            ["cancelled", "upload.getFile"],
            ["flood", "upload.getFile", 0, 3, "FLOOD_PREMIUM_WAIT_3"],
            ["reply", "upload.getFile", [0], upload_file_reply(0x63, 4096)],
            ["fail", "upload.getFile", 1, 400, "LOCATION_INVALID"],
            ["sleep", 700],
            ["speed"],
            ["count", "upload.getFile"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([
            true,
            [["download", 41]],
            [false, false, true],
            true,
            [],
            3,
            []
        ])
    );
}

#[test]
fn fetch_v2_drops_a_flood_wait_that_arrives_after_disposal() {
    let out = call(json!({
        "actions": [
            ["startV2", {"size": 4096, "messageId": 42, "intervals": [[0, 4096, 1]]}],
            ["await", "upload.getFile", 1],
            ["flood", "upload.getFile", 0, 0, "FLOOD_PREMIUM_WAIT_0"],
            ["awaitSpeed", 1],
            ["speed"],
            ["dispose"],
            ["awaitCancelled", "upload.getFile", 0],
            ["flood", "upload.getFile", 0, 3, "FLOOD_PREMIUM_WAIT_3"],
            ["sleep", 700],
            ["speed"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([true, [["download", 42]], true, [], [["size", 4096]]])
    );
}

#[test]
fn fetch_v2_stale_cdn_hash_retry_timer_ignored_after_fallback() {
    let key: Vec<u8> = vec![3; 32];
    let iv: Vec<u8> = vec![4; 16];
    let out = call(json!({
        "actions": [
            ["startV2", {"size": 262144, "intervals": [[0, 131072, 1]]}],
            ["await", "upload.getFile", 1],
            ["reply", "upload.getFile", [0], upload_file_cdn_redirect_reply(203, &[5, 6, 7], &key, &iv)],
            ["await", "upload.getCdnFile", 1],
            ["reply", "upload.getCdnFile", [0], upload_cdn_file_reply(0x22, 131072)],
            ["await", "upload.getCdnFileHashes", 1],
            ["reply", "upload.getCdnFileHashes", [0], empty_hashes_reply()],
            ["intervals", [[0, 262144, 1]]],
            ["await", "upload.getCdnFile", 2],
            ["fail", "upload.getCdnFile", 1, 400, "FILE_TOKEN_INVALID"],
            ["await", "upload.getFile", 2],
            ["sleep", 650],
            ["reply", "upload.getFile", [1], upload_file_reply(0x33, 131072)],
            ["await", "upload.getFile", 3],
            ["reply", "upload.getFile", [2], upload_file_reply(0x44, 131072)],
            ["awaitEvents", 3],
            ["count", "upload.getCdnFileHashes"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([
            1,
            [
                ["size", 262144],
                ["data", 0, 131072, 0x33],
                ["data", 131072, 131072, 0x44]
            ]
        ])
    );
}

#[test]
fn legacy_multipart_fetch_takes_a_cached_hash_cluster_for_a_part_added_while_it_arrives() {
    let key: Vec<u8> = (1u8..=32u8).collect();
    let iv: Vec<u8> = (10u8..26u8).collect();
    let out = call(json!({
        "actions": [
            ["startLegacy", {"size": 1048576, "intervals": [[0, 131072, 1]]}],
            ["await", "upload.getFile", 1],
            ["reply", "upload.getFile", [0], upload_file_cdn_redirect_reply(203, &[1, 2, 3, 4], &key, &iv)],
            ["await", "upload.getCdnFile", 1],
            ["await", "upload.getCdnFileHashes", 1],
            ["replyCdnPart", 0, 0x10, 131072, key, iv, 0],
            ["extendOnData", [[0, 262144, 1]]],
            ["replyCdnHashes", 0, [[0, 0x10, 131072], [131072, 0x20, 131072]]],
            ["await", "upload.getCdnFile", 2],
            ["replyCdnPart", 1, 0x20, 131072, key, iv, 131072],
            ["awaitEvents", 4],
            ["count", "upload.getCdnFileHashes"],
            ["events"]
        ]
    }));
    assert_eq!(
        out,
        json!([
            1,
            [
                ["data", 0, 131072, 0x10],
                ["data", 131072, 131072, 0x20],
                ["size", 1048576],
                ["completed"]
            ]
        ])
    );
}
