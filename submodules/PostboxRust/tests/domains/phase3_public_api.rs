// Phase 4 Public API behavioral conformance tests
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
        json!([true, true, true, true, true, true, false, true, true]),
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
    check(rows);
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
    check(rows);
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
    check(rows);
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
    check(rows);
}
