use super::*;

#[test]
fn adapted_nested_data_arrays_and_integer_limits() {
    let mut rows = vec![];
    for envelope in [
        json!({"count":0,"ident":0,"enabled":false,"label":"","fraction":0.25,"ids":[],"wide":[],"titles":[],"chunks":[],"files":[]}),
        json!({"count":i32::MIN,"ident":i64::MAX,"enabled":true,"label":"🌊 café","fraction":-9.25,
            "ids":[i32::MIN,0,i32::MAX],"wide":[i64::MIN,42,i64::MAX],"titles":["","a","日本語"],
            "chunks":[{"id":-7,"data":"AAEC"},{"id":5,"data":"//8="}],"files":["AQID","/w=="],"extra":{"id":1,"data":"AA=="}}),
    ] {
        push(
            &mut rows,
            "A01",
            json!(["adapted", envelope]),
            json!([envelope]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn array_record_preserves_three_mib_between_small_chunks() {
    let mut rows = vec![];
    push(
        &mut rows,
        "A02",
        json!(["array-record", "large"]),
        json!([{"values": [
            {"id": 1, "data": "AQID"},
            {"id": 2, "data": "q6ur".repeat(1024 * 1024)},
            {"id": 3, "data": "BAU="}
        ]}]),
        json!([]),
    );
    check(rows);
}

fn corrupt_record(kind: &str, offset: usize, length: i32) {
    let values = match kind {
        "small" | "wide" => json!([1, 2, 3]),
        "names" => json!(["abc", "def"]),
        "single" => json!(["abcdef"]),
        "bytes" => json!(["AQID", "BA=="]),
        "table" => json!([{"id": 1}, {"id": 10}]),
        "chunks" => json!([{"id": 1, "data": "AQID"}, {"id": 2, "data": "BAUG"}]),
        _ => panic!("unknown array record kind {kind}"),
    };
    let mut rows = vec![];
    push(
        &mut rows,
        "A03",
        json!(["array-record", kind, offset, length]),
        json!([{"values": values}, null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn array_record_rejects_oversized_object() {
    corrupt_record("chunks", 8, 0x7fff0000);
}

#[test]
fn array_record_rejects_negative_object_length() {
    corrupt_record("chunks", 8, -1);
}

#[test]
fn array_record_rejects_excessive_int32_count() {
    corrupt_record("small", 0, i32::MAX);
}

#[test]
fn array_record_rejects_excessive_int64_count() {
    corrupt_record("wide", 0, i32::MAX);
}

#[test]
fn array_record_rejects_negative_int32_count() {
    corrupt_record("small", 0, -1);
}

#[test]
fn array_record_rejects_oversized_string() {
    corrupt_record("names", 4, 0x7fff0000);
}

#[test]
fn array_record_rejects_oversized_blob() {
    corrupt_record("bytes", 4, 0x7fff0000);
}

#[test]
fn array_record_rejects_oversized_dictionary_key() {
    corrupt_record("table", 8, 0x7fff0000);
}

#[test]
fn array_record_rejects_short_string_overrun() {
    corrupt_record("single", 4, 256);
}
