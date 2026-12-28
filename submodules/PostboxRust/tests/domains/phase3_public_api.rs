// Phase 4 Public API behavioral conformance tests
use super::phase3_storage_format::check_observed;
use super::*;

#[test]
fn mapped_file_read_write_resize_clear_and_reopen() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API01",
        json!(["p3api", "mapped-file"]),
        json!([
            0,
            16,
            16,
            "102132435465768798a9bacbdcedfe0f",
            "54657687",
            "10213243aabbccdd98a9bacbdcedfe0f",
            "00000000000000000000000000000000",
            8,
            "deadbeef01020304",
            8,
            "deadbeef01020304"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn sqlite_value_box_incremental_blob_read_and_read_write() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API02",
        json!(["p3api", "sqlite-blob-io"]),
        json!([
            8,
            "0102030405060708",
            "03040506",
            false,
            "0102030405060708",
            "0102aabbcc060708",
            "0102aabbcc060708",
            "0102aabbcc060708"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn database_open_execute_and_current_error_surface() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API03",
        json!(["p3api", "database-surface"]),
        json!([
            true,
            14,
            true,
            true,
            true,
            true,
            false,
            "SQL error no such table: nonexistent_table_xyz",
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn value_box_key_set_bytes_ordering_and_description() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API04",
        json!(["p3api", "value-box-key"]),
        json!([
            "0102030405060708",
            0x01020304,
            0x05060708,
            true,
            true,
            false,
            2,
            "0102030405060708",
            "0807060504030201",
            "0102030405060709",
            "0102030405060708",
            ["binary", "int64"]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn coding_buffer_raw_pointer_encode_key_and_shared_buffer() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API05",
        json!(["p3api", "coding-surface"]),
        json!([
            0,
            "deadbeef",
            "deadbeef",
            "016b",
            true,
            0,
            [true, true],
            [true, true],
            [true, true],
            true,
            [true, true],
            [true, true],
            [true, true],
            [true, true],
            [true, true],
            [true, true],
            [true, true],
            true,
            true,
            true
        ]),
        json!([]),
    );
    check_observed(rows, |reads| {
        assert_eq!(reads.len(), 20);
        let peer = json!([1, 555]);
        let message = json!([peer, 0, 123]);
        let index = json!([message, 1_700_000_000]);
        let thread = json!([100, 7, 12]);
        let models = [
            (6, json!([3, 99])),
            (7, json!([2, 777])),
            (8, peer.clone()),
            (10, json!(555)),
            (11, message),
            (12, index.clone()),
            (13, json!([peer, 9])),
            (14, json!([456, index, [], "cafe"])),
            (15, thread.clone()),
            (16, json!(["0102", thread])),
        ];
        let mut normalized = reads.to_vec();
        for (slot, model) in models {
            let pair = reads[slot].as_array().unwrap();
            assert_eq!(pair.len(), 2, "round trip at reads[{slot}]");
            normalized[slot] = json!([pair[0] == model, pair[1] == model]);
        }
        normalized[4] = json!(reads[4].as_i64().unwrap() >= 0);
        normalized[9] = json!(reads[9] == 1);
        normalized[18] = json!(reads[18] == json!([12345, "010203"]));
        normalized[19] = json!(reads[19] == json!([77, "0405"]));
        json!(normalized)
    });
}

#[test]
fn storage_box_empty_references_stats_and_debug_hook() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API06",
        json!(["p3api", "storage-box"]),
        json!([
            2,
            0,
            [["res-three", [0]], ["res-two", [0]]],
            [["res-one", [100]], ["res-three", [0]], ["res-two", [0]]],
            [[2, 512, 1], [4, 384, 0]],
            896,
            true,
            true,
            2,
            [42]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_box_file_keystream_zero_negative_and_offset_roundtrip() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API07",
        json!(["p3api", "media-box"]),
        json!([
            true, false, true, true, true, true, true, true, true, true, "Postbox", false, true,
            true, true, false, 0, true, true, false, false, true, 3, 2, 1, 2, 1
        ]),
        json!([]),
    );
    check_observed(rows, |reads| {
        assert_eq!(reads.len(), 27);
        let original = b"Hello Postbox Keystream Offset Test!"
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>();
        let lease_present = match reads[14].as_array() {
            Some(lease) => {
                assert_eq!(lease.len(), 2);
                !lease[0].as_str().unwrap().is_empty() && lease[1].as_bool().unwrap()
            }
            None => {
                assert!(reads[14].is_null());
                false
            }
        };
        let mut normalized = reads.to_vec();
        normalized[4] = json!(reads[4].as_str().unwrap() != original);
        normalized[6] = json!(reads[6] == original);
        normalized[7] = json!(reads[7].as_f64().unwrap() == 60.0);
        normalized[9] = json!(reads[9] == original);
        normalized[13] = json!(reads[13] == original);
        normalized[14] = json!(lease_present);
        json!(normalized)
    });
}

#[test]
fn postbox_message_at_id_valid_missing_and_stale_index() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API08",
        json!(["p3api", "postbox-message-at-id"]),
        json!(["valid-msg", true, true, 300]),
        json!([]),
    );
    check(rows);
}

#[test]
fn message_id_encode_to_data_tags_iterators_and_flags() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API09",
        json!(["p3api", "message-types"]),
        json!([
            16,
            "2a00000001000000020000004d000000",
            20,
            true,
            [1, 8, 1024],
            [],
            [2, 32],
            [1, 4],
            [64, 128, 256, 1024, 2048, 260],
            [64, 128, 256, 1024, 2048, 260],
            1,
            1,
            true,
            true,
            true,
            true,
            true
        ]),
        json!([]),
    );
    check_observed(rows, |reads| {
        let mut normalized = reads.to_vec();
        normalized[3] = json!(reads[3] == u32::MAX);
        json!(normalized)
    });
}

#[test]
fn chat_list_filter_predicate_includes_and_pinned_lower_bound() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API10",
        json!(["p3api", "chatlist-filter-location"]),
        json!([
            false, false, false, true, true, false, true, false, true, 126, true, true, 10, 77, 11,
            88, true, true, true, true, true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn peer_extensions_summary_counter_tags_and_sub_peers_view() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API11",
        json!(["p3api", "peer-extensions-subpeers"]),
        json!([
            true,
            false,
            true,
            [1, 4, 16],
            [],
            "AdaLovelace",
            "LovelaceAda",
            2,
            true,
            true,
            true,
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn simple_dictionary_and_simple_set_full_public_surface() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API12",
        json!(["p3api", "simple-collections"]),
        json!([
            true,
            3,
            20,
            true,
            [["a", 1], ["b", 20], ["c", 3]],
            true,
            [["a", 1], ["c", 3]],
            true,
            true,
            false,
            false,
            false,
            false,
            true,
            true,
            false
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn public_descriptions_extensions_and_typed_views() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P4API13",
        json!(["p3api", "descriptions-extensions-views"]),
        json!([
            true,
            18,
            true,
            "lowDiskSpace",
            true,
            0,
            0,
            0,
            true,
            0,
            0,
            0,
            3,
            true,
            0,
            0,
            true,
            999,
            true,
            true,
            true,
            true
        ]),
        json!([]),
    );
    check_observed(rows, |reads| {
        assert_eq!(reads.len(), 21);
        let descriptions = reads[0].as_array().unwrap();
        let mut normalized = vec![
            json!(descriptions
                .iter()
                .all(|value| !value.as_str().unwrap().is_empty())),
            json!(descriptions.len()),
        ];
        normalized.extend_from_slice(&reads[1..17]);
        normalized.extend([
            json!(reads[17] == "peer"),
            json!(reads[18] == json!(["chats", "all"])),
            json!(reads[19] == json!([0, 0])),
            json!(reads[20] == "automatic"),
        ]);
        json!(normalized)
    });
}
