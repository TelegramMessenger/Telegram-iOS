use super::*;

fn encode(rows: &mut Vec<Value>, case: &str, fields: Value, wire: &str) {
    let mut operation = vec![json!("coding"), json!("encode")];
    operation.extend(fields.as_array().unwrap().iter().cloned());
    push(rows, case, json!(operation), json!([wire]), json!([]));
}

fn decode(rows: &mut Vec<Value>, case: &str, wire: &str, lookups: Value, expected: Value) {
    let mut operation = vec![json!("coding"), json!("decode"), json!(wire)];
    operation.extend(lookups.as_array().unwrap().iter().cloned());
    push(rows, case, json!(operation), expected, json!([]));
}

fn raw(case: &str, kind: &str, wire: &str, expected: Value) {
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!(["coding", "raw", kind, wire]),
        json!([expected]),
        json!([]),
    );
    check(rows);
}

fn codec(case: &str, fields: Value, wire: &str, lookups: Value, expected: Value) {
    let mut rows = Vec::new();
    encode(&mut rows, case, fields, wire);
    decode(&mut rows, case, wire, lookups, expected);
    check(rows);
}

#[test]
fn empty_document_encoding_and_missing_scalar_lookups() {
    codec(
        "CBND01",
        json!([]),
        "",
        json!([
            ["contains", "x"],
            ["nil", "x"],
            ["i32", "x"],
            ["i32", "x", 17],
            ["bool", "x", true],
            ["string", "x", "fallback"]
        ]),
        json!([false, false, null, 17, true, "fallback"]),
    );
}

#[test]
fn empty_field_key_has_zero_length() {
    codec(
        "CBND02",
        json!([["i32", "", 5], ["i32", "x", 6]]),
        "00000500000001780006000000",
        json!([["i32", "x"], ["contains", ""], ["i32", ""]]),
        json!([6, true, 5]),
    );
}

#[test]
fn nul_in_field_key_does_not_terminate_comparison() {
    codec(
        "CBND03",
        json!([["bool", "a\0x", true], ["bool", "a\0y", false]]),
        "036100780201036100790200",
        json!([["bool", "a\0y"], ["bool", "a\0x"], ["contains", "a"]]),
        json!([false, true, false]),
    );
}

#[test]
fn canonically_equivalent_field_keys_remain_distinct() {
    codec(
        "CBND04",
        json!([["i32", "é", 1], ["i32", "e\u{301}", 2]]),
        "02c3a900010000000365cc810002000000",
        json!([["i32", "e\u{301}"], ["i32", "é"]]),
        json!([2, 1]),
    );
}

#[test]
fn utf8_key_at_signed_length_limit_uses_byte_count() {
    let key = format!("{}x", "é".repeat(63));
    let wire = format!("7f{}780b01610201", "c3a9".repeat(63));
    codec(
        "CBND05",
        json!([["nil", key], ["bool", "a", true]]),
        &wire,
        json!([["bool", "a"], ["contains", key], ["nil", key]]),
        json!([true, true, true]),
    );
}

#[test]
fn utf8_string_preserves_combining_marks_and_joiners() {
    codec(
        "CBND06",
        json!([["string", "s", "65cc81f09f91a9e2808df09f92bb"]]),
        "0173040e00000065cc81f09f91a9e2808df09f92bb",
        json!([["string", "s"], ["value-data", "s"]]),
        json!(["e\u{301}👩‍💻", "0e00000065cc81f09f91a9e2808df09f92bb"]),
    );
}

#[test]
fn unicode_string_length_crosses_the_low_byte_boundary() {
    let value = "é".repeat(128);
    let payload = "c3a9".repeat(128);
    let wire = format!("01730400010000{payload}017a0201");
    codec(
        "CBND07",
        json!([["string", "s", payload], ["bool", "z", true]]),
        &wire,
        json!([["bool", "z"], ["string", "s"]]),
        json!([true, value]),
    );
}

#[test]
fn bytes_length_at_255_keeps_following_field_aligned() {
    let payload = "ab".repeat(255);
    let wire = format!("01620aff000000{payload}017a0b");
    codec(
        "CBND08",
        json!([["data", "b", payload], ["nil", "z"]]),
        &wire,
        json!([["nil", "z"], ["bytes-no-copy", "b"]]),
        json!([true, payload]),
    );
}

#[test]
fn signed_scalar_does_not_sign_extend_over_the_next_field() {
    codec(
        "CBND09",
        json!([["i32", "n", -16_909_060], ["i64", "w", "72623859790382856"]]),
        "016e00fcfcfdfe0177010807060504030201",
        json!([["i64", "w"], ["i32", "n"]]),
        json!(["72623859790382856", -16_909_060]),
    );
}

#[test]
fn double_wire_keeps_infinities_and_subnormal_bits() {
    codec(
        "CBND10",
        json!([
            ["double", "p", "7ff0000000000000"],
            ["double", "n", "fff0000000000000"],
            ["double", "s", "0000000000000001"]
        ]),
        "017003000000000000f07f016e03000000000000f0ff0173030100000000000000",
        json!([["double", "s"], ["double", "p"], ["double", "n"]]),
        json!(["0000000000000001", "7ff0000000000000", "fff0000000000000"]),
    );
}

#[test]
fn wrong_scalar_type_uses_its_own_fallback() {
    codec(
        "CBND11",
        json!([["bool", "x", false]]),
        "01780200",
        json!([
            ["i32", "x", 12],
            ["i64", "x", "-44"],
            ["double", "x", "8000000000000000"],
            ["string", "x", "é"],
            ["bool", "x", true]
        ]),
        json!([12, "-44", "8000000000000000", "é", false]),
    );
}

#[test]
fn nil_empty_text_and_empty_data_are_distinct_values() {
    codec(
        "CBND12",
        json!([["nil", "n"], ["string", "s", ""], ["data", "d", ""]]),
        "016e0b0173040000000001640a00000000",
        json!([
            ["contains", "n"],
            ["string", "n", "fallback"],
            ["nil", "s"],
            ["string", "s", "fallback"],
            ["data", "s"],
            ["data", "d"],
            ["data", "n"],
            ["nil", "n"]
        ]),
        json!([true, "fallback", false, "", null, "", null, true]),
    );
}

#[test]
fn contains_keeps_the_first_matching_duplicate_available() {
    codec(
        "CBND13",
        json!([["i32", "x", 1], ["i32", "x", 2], ["i32", "x", 3]]),
        "017800010000000178000200000001780003000000",
        json!([
            ["contains", "x"],
            ["contains", "x"],
            ["i32", "x"],
            ["contains", "x"],
            ["i32", "x"],
            ["i32", "x"],
            ["i32", "x"]
        ]),
        json!([true, true, 1, true, 2, 3, 1]),
    );
}

#[test]
fn key_scan_resumes_after_a_search_misses() {
    codec(
        "CBND14",
        json!([["bool", "a", true], ["string", "b", "79"], ["nil", "c"]]),
        "01610201016204010000007901630b",
        json!([
            ["string", "b"],
            ["contains", "x"],
            ["bool", "a"],
            ["nil", "c"],
            ["string", "b"]
        ]),
        json!(["y", false, true, true, "y"]),
    );
}

#[test]
fn i32_array_count_crosses_the_low_byte_boundary() {
    let payload = "01000000".repeat(256);
    let values = vec![1; 256];
    let wire = format!("01610600010000{payload}017a0201");
    codec(
        "CBND15",
        json!([["i32-array", "a", values], ["bool", "z", true]]),
        &wire,
        json!([["bool", "z"], ["i32-array", "a"]]),
        json!([true, values]),
    );
}

#[test]
fn string_array_counts_empty_and_multibyte_entries_individually() {
    codec(
        "CBND16",
        json!([["string-array", "a", ["c3a9", "", "65cc81", ""]]]),
        "01610c0400000002000000c3a9000000000300000065cc8100000000",
        json!([["string-array-optional", "a"]]),
        json!([["é", "", "e\u{301}", ""]]),
    );
}

#[test]
fn binary_array_preserves_bytes_outside_utf8() {
    codec(
        "CBND17",
        json!([["data-array", "a", ["80", "00ff", "fe"]]]),
        "01610d0300000001000000800200000000ff01000000fe",
        json!([
            ["bytes-array", "a"],
            ["data-array", "a"],
            ["string-array-optional", "a"]
        ]),
        json!([["80", "00ff", "fe"], ["80", "00ff", "fe"], null]),
    );
}

#[test]
fn nil_and_wrong_type_do_not_manufacture_optional_arrays() {
    codec(
        "CBND18",
        json!([["nil", "n"], ["i64-array", "a", []]]),
        "016e0b01610700000000",
        json!([
            ["string-array-optional", "n"],
            ["data-array", "n"],
            ["record-array-optional", "n"],
            ["record-array-optional", "a"],
            ["data-array", "a"],
            ["i64-array", "a"]
        ]),
        json!([null, null, null, null, null, []]),
    );
}

#[test]
fn raw_i64_array_exactly_fills_its_buffer() {
    raw(
        "CBND19",
        "i64-array",
        "020000000807060504030201ffffffffffffffff",
        json!(["72623859790382856", "-1"]),
    );
}

#[test]
fn raw_data_requires_an_exact_nonzero_length() {
    let mut rows = Vec::new();
    for (wire, expected) in [
        ("03000000123456", json!("123456")),
        ("030000001234", Value::Null),
        ("0300000012345678", Value::Null),
    ] {
        push(
            &mut rows,
            "CBND20",
            json!(["coding", "raw", "data", wire]),
            json!([expected]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn raw_record_array_preserves_empty_element_as_an_entry() {
    raw(
        "CBND21",
        "record-array",
        "020000007856341200000000674523010200000001ff",
        json!(["", "01ff"]),
    );
}

#[test]
fn raw_record_dictionary_keeps_pair_order_and_empty_payloads() {
    raw(
        "CBND22",
        "record-dict",
        concat!(
            "02000000",
            "0100000001000000ff0200000000000000",
            "03000000000000000400000002000000abcd"
        ),
        json!([["ff", ""], ["", "abcd"]]),
    );
}

#[test]
fn keyed_object_absent_or_explicit_nil_decodes_as_missing() {
    let mut rows = Vec::new();
    decode(
        &mut rows,
        "CBND23",
        "015f0b016e0b",
        json!([
            ["root", "_"],
            ["record", "n"],
            ["record-custom", "absent"],
            ["record-data", "absent"],
            ["record-throwing", "n"],
            ["codable", "n"],
            ["codable-array", "absent"]
        ]),
        json!([null, null, null, null, null, null, null]),
    );
    check(rows);
}

#[test]
fn read_buffer_zero_and_full_cursor_encode_different_lengths() {
    codec(
        "CBND24",
        json!([
            ["read-bytes", "a", "12ff", 0],
            ["read-bytes", "b", "12ff", 2]
        ]),
        "01610a0000000001620a0200000012ff",
        json!([["bytes-no-copy", "a"], ["bytes", "b"], ["data", "a"]]),
        json!(["", "12ff", ""]),
    );
}
