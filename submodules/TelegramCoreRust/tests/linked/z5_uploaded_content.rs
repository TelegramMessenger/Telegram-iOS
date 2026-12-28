use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TARGET: i64 = 1501;
const UPLOAD: &str = "messages.uploadMedia";

fn w(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Bytes {
    data(value.as_bytes())
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(records: &[Bytes]) -> Bytes {
    join(&[w(&[0x1cb5c415, records.len() as u32]), records.concat()])
}

fn photo_reply(id: i64) -> Bytes {
    let size = join(&[w(&[0x75c78e60]), text("m"), w(&[10, 20, 3])]);
    join(&[
        w(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 500),
        data(&[1, 2, 3]),
        w(&[7200]),
        vector(&[size]),
        w(&[2]),
    ])
}

fn empty_photo_reply(id: i64) -> Bytes {
    join(&[w(&[0xe216eb63, 1, 0x2331b22d]), long(id)])
}

fn media_empty_reply() -> Bytes {
    w(&[0x3ded6320])
}

fn document_reply(id: i64) -> Bytes {
    let doc = join(&[
        w(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 500),
        data(&[4, 5, 6]),
        w(&[7200]),
        text("application/octet-stream"),
        long(3),
        w(&[2]),
        vector(&[join(&[w(&[0x15590068]), text("a.bin")])]),
    ]);
    join(&[w(&[0x52d8ccd9, 1]), doc])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-z5_uploaded_content", &[input]).pop().unwrap()
}

#[test]
fn rich_message_upload_sorts_same_namespace_evicts_on_force_and_handles_non_media() {
    let actual = run(json!({
        "op": "rich",
        "users": [1000, TARGET],
        "acceptParts": true,
        "replies": {
            (UPLOAD): [photo_reply(801)]
        }
    }));
    assert_eq!(
        actual,
        json!({
            "r1": {"ok": true, "hasProgress": false, "kind": "richMessage", "err": null},
            "r2": {"ok": true, "hasProgress": true, "kind": "richMessage", "err": null},
            "r3": {"ok": true, "hasProgress": false, "kind": "richMessage", "err": null}
        })
    );
}

#[test]
fn paid_content_skips_idless_media_and_revalidation_missing_file_reference_fails() {
    let actual = run(json!({
        "op": "paidReval",
        "users": [1000, TARGET],
        "acceptParts": true,
        "replies": {
            (UPLOAD): [photo_reply(201)]
        }
    }));
    assert_eq!(
        actual,
        json!({
            "paid": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "reval": {"ok": false, "hasProgress": false, "kind": null, "err": "generic"}
        })
    );
}

#[test]
fn image_upload_covers_fetch_error_cache_transform_live_photo_spoiler_and_bad_reply() {
    let actual = run(json!({
        "op": "image",
        "users": [1000, TARGET],
        "acceptParts": true,
        "medPart": [22, 23, 24],
        "slowPart": [32, 33, 34],
        "replies": {
            (UPLOAD): [
                photo_reply(811),
                document_reply(812),
                photo_reply(813),
                media_empty_reply()
            ]
        }
    }));
    assert_eq!(
        actual,
        json!({
            "fetchErr": {"ok": false, "hasProgress": false, "kind": null, "err": "generic"},
            "cacheAndPaid": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "emptyTransform": {"ok": false, "hasProgress": true, "kind": null, "err": "generic"},
            "livePhoto": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "badReply": {"ok": false, "hasProgress": true, "kind": null, "err": "generic"}
        })
    );
}

#[test]
fn file_upload_covers_cover_fallbacks_partial_hints_paid_transform_and_pending_states() {
    let actual = run(json!({
        "op": "file",
        "users": [1000, TARGET],
        "acceptParts": true,
        "replies": {
            (UPLOAD): [
                empty_photo_reply(901),
                media_empty_reply(),
                document_reply(902)
            ]
        }
    }));
    assert_eq!(
        actual,
        json!({
            "cachedCoverPartial": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "nonCloudHintPartial": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "paidPreview": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "paidFull": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "transformNil": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "transformNonFile": {"ok": true, "hasProgress": true, "kind": "media", "err": null},
            "secretPending": {"ok": true, "hasProgress": true, "kind": "secretMedia", "err": null},
            "nonCloudFallback": {"ok": true, "hasProgress": true, "kind": "media", "err": null}
        })
    );
}
