use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[0x1cb5c415, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn channel_peer(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}

fn channel(id: i64) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | (1 << 5), 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ])
}

fn user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ])
}

fn resolved(peer: Bytes, chats: &[Bytes], users: &[Bytes]) -> Bytes {
    join(&[words(&[0x7f077ad9]), peer, vector(chats), vector(users)])
}

fn document(id: i64, name: &str, size: i64) -> Bytes {
    join(&[
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        words(&[0, 100]),
        text("application/zip"),
        long(size),
        words(&[2]),
        vector(&[join(&[words(&[0x15590068]), text(name)])]),
    ])
}

fn file_message(channel_id: i64, id: u32, file: Bytes) -> Bytes {
    join(&[
        words(&[0xf901a47e, 1 << 9, 0, id]),
        channel_peer(channel_id),
        words(&[100]),
        text(""),
        words(&[0x52d8ccd9, 1]),
        file,
    ])
}

fn channel_messages(records: &[Bytes], channel_id: i64) -> Bytes {
    join(&[
        words(&[0xc776ba4e, 0, 1, records.len() as u32]),
        vector(records),
        vector(&[]),
        vector(&[channel(channel_id)]),
        vector(&[user(9)]),
    ])
}

fn run_case(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-z8b_resources_mac", &[input]).pop().unwrap()
}

#[test]
fn collect_cache_usage_stats_cancelled_while_batch_in_flight() {
    let out = run_case(json!({ "case": "cache_usage_cancel_after_batch" }));
    assert_eq!(out["emitted"], json!(0));
}

#[test]
fn cache_usage_counts_canonically_equal_ids_once_and_skips_the_last_indexed_id() {
    let out = run_case(json!({ "case": "cache_usage_canonically_equal_ids" }));
    assert_eq!(
        out["indexed"],
        json!(["z8b-e\u{301}".as_bytes(), "z8b-\u{e9}".as_bytes()])
    );
    assert_eq!(out["decomposedUsage"], json!(9));
    assert_eq!(out["peers"], json!([7]));
    assert_eq!(out["imageSize"], json!(9));
    assert_eq!(out["resources"], json!(1));
}

#[test]
fn mac_internal_updater_unreadable_xml_and_locked_archive_export() {
    let update = resolved(channel_peer(5), &[channel(5)], &[]);
    let feed = file_message(5, 3, document(900, "appcast.xml", 6));

    let out_xml = run_case(json!({
        "case": "mac_internal_xml_unreadable",
        "replies": {
            "contacts.resolveUsername": [update.clone()],
            "messages.getHistory": [channel_messages(&[feed], 5)],
        }
    }));
    assert_eq!(out_xml["chmodOk"], json!(true));
    assert_eq!(out_xml["valuesCount"], json!(0));
    assert_eq!(out_xml["error"], json!("xmlLoad"));

    let build = file_message(5, 3, document(901, "new.zip", 128));

    let out_dl = run_case(json!({
        "case": "mac_internal_download_export_locked",
        "replies": {
            "contacts.resolveUsername": [update],
            "channels.getMessages": [channel_messages(&[build], 5)],
        }
    }));
    assert_eq!(out_dl["kept"], json!(true));
    assert_eq!(out_dl["values"], json!([]));
    assert_eq!(out_dl["error"], json!("archiveLoad"));
}
