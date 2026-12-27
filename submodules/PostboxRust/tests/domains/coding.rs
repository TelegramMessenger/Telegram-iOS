use super::*;

const RECORD_HASH: i32 = 2_028_403_628;
const VALUE_HASH: i32 = 1_892_648_283;
const ENVELOPE_HASH: i32 = -24_798_809;
const UNKNOWN_HASH: i32 = 0x0123_4567;

fn hex_wire(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn le32(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn sized(bytes: &[u8]) -> Vec<u8> {
    [le32(bytes.len() as i32), bytes.to_vec()].concat()
}

fn field(key: &str, tag: u8, payload: &[u8]) -> Vec<u8> {
    [
        vec![key.len() as u8],
        key.as_bytes().to_vec(),
        vec![tag],
        payload.to_vec(),
    ]
    .concat()
}

fn sequence(count: usize, payload: Vec<u8>) -> Vec<u8> {
    [le32(count as i32), payload].concat()
}

fn record(hash: i32, payload: &[u8]) -> Vec<u8> {
    [le32(hash), sized(payload)].concat()
}

fn number(value: i32) -> Vec<u8> {
    field("v", 0, &le32(value))
}

fn record_number(hash: i32, value: i32) -> Vec<u8> {
    record(hash, &number(value))
}

fn encode(rows: &mut Vec<Value>, id: &str, instructions: Value, wire: &[u8]) {
    let mut op = vec![json!("coding"), json!("encode")];
    op.extend(instructions.as_array().unwrap().iter().cloned());
    push(rows, id, json!(op), json!([hex_wire(wire)]), json!([]));
}

fn decode(rows: &mut Vec<Value>, id: &str, wire: &[u8], lookups: Value, values: Value) {
    let mut op = vec![json!("coding"), json!("decode"), json!(hex_wire(wire))];
    op.extend(lookups.as_array().unwrap().iter().cloned());
    push(rows, id, json!(op), values, json!([]));
}

fn raw(rows: &mut Vec<Value>, id: &str, kind: &str, wire: &[u8], value: Value) {
    push(
        rows,
        id,
        json!(["coding", "raw", kind, hex_wire(wire)]),
        json!([value]),
        json!([]),
    );
}

#[test]
fn scalar_bits_utf8_and_binary_views() {
    let mut rows = vec![];
    let id = "C02";
    let text = "\u{feff}\0東京🦋";
    let max_key = "k".repeat(127);
    let wire = [
        field("a", 1, &i64::MIN.to_le_bytes()),
        field("b", 1, &i64::MAX.to_le_bytes()),
        field("f", 2, &[0]),
        field("t", 2, &[1]),
        field("d", 3, &0x8000_0000_0000_0000_u64.to_le_bytes()),
        field("q", 3, &0x7ff8_0000_0000_0042_u64.to_le_bytes()),
        field("é", 4, &sized(text.as_bytes())),
        field("raw", 10, &sized(&[0, 255, 128])),
        field("empty", 10, &sized(&[])),
        field("w", 10, &sized(&[170, 187, 204])),
        field("r", 10, &sized(&[17, 34])),
        field(&max_key, 0, &le32(-73)),
    ]
    .concat();
    encode(
        &mut rows,
        id,
        json!([
            ["i64", "a", i64::MIN.to_string()],
            ["i64", "b", i64::MAX.to_string()],
            ["bool", "f", false],
            ["bool", "t", true],
            ["double", "d", "8000000000000000"],
            ["double", "q", "7ff8000000000042"],
            ["string", "é", hex_wire(text.as_bytes())],
            ["data", "raw", "00ff80"],
            ["memory", "empty", ""],
            ["write-bytes", "w", "aabbcc"],
            ["read-bytes", "r", "11223344", 2],
            ["i32", max_key, -73]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        id,
        &wire,
        json!([
            ["i32", max_key, 9],
            ["i64", "b"],
            ["i64", "a", "42"],
            ["bool", "t", false],
            ["bool", "f"],
            ["double", "d"],
            ["double", "q", "0000000000000000"],
            ["string", "é", "default"],
            ["data", "raw"],
            ["bytes", "empty"],
            ["bytes", "w"],
            ["bytes-no-copy", "r"],
            ["data", "empty"],
            ["value-data", "raw"],
            ["bytes", "absent"],
            ["bytes-no-copy", "absent"],
            ["data", "absent"],
            ["i32", "absent", -99],
            ["i64", "absent"],
            ["i64", "absent", "-7"],
            ["bool", "absent"],
            ["bool", "absent", true],
            ["double", "absent"],
            ["double", "absent", "3ff0000000000000"],
            ["string", "absent", "fallback"]
        ]),
        json!([
            -73,
            i64::MAX.to_string(),
            i64::MIN.to_string(),
            true,
            false,
            "8000000000000000",
            "7ff8000000000042",
            text,
            "00ff80",
            "",
            "aabbcc",
            "1122",
            "",
            "0300000000ff80",
            null,
            null,
            null,
            -99,
            null,
            "-7",
            null,
            true,
            null,
            "3ff0000000000000",
            "fallback"
        ]),
    );
    decode(
        &mut rows,
        id,
        &field("legacy", 2, &[255]),
        json!([["bool", "legacy"]]),
        json!([true]),
    );
    check(rows);
}

#[test]
fn primitive_arrays_preserve_order_and_distinguish_missing_from_empty() {
    let mut rows = vec![];
    let id = "C03";
    let text = "\u{feff}é";
    let small = sequence(3, [le32(i32::MIN), le32(0), le32(i32::MAX)].concat());
    let wide = sequence(
        3,
        [i64::MIN, 0, i64::MAX]
            .iter()
            .flat_map(|v| v.to_le_bytes())
            .collect(),
    );
    let strings = sequence(
        3,
        [sized(&[]), sized(text.as_bytes()), sized(b"a\0b")].concat(),
    );
    let binary = sequence(3, [sized(&[0, 255]), sized(&[]), sized(&[16])].concat());
    let wire = [
        field("s", 6, &small),
        field("z32", 6, &le32(0)),
        field("l", 7, &wide),
        field("z64", 7, &le32(0)),
        field("t", 12, &strings),
        field("zt", 12, &le32(0)),
        field("b", 13, &binary),
        field("d", 13, &binary),
        field("zb", 13, &le32(0)),
        field("after", 0, &le32(99)),
    ]
    .concat();
    encode(
        &mut rows,
        id,
        json!([
            ["i32-array", "s", [i32::MIN, 0, i32::MAX]],
            ["i32-array", "z32", []],
            [
                "i64-array",
                "l",
                [i64::MIN.to_string(), "0", i64::MAX.to_string()]
            ],
            ["i64-array", "z64", []],
            [
                "string-array",
                "t",
                ["", hex_wire(text.as_bytes()), "610062"]
            ],
            ["string-array", "zt", []],
            ["bytes-array", "b", ["00ff", "", "10"]],
            ["data-array", "d", ["00ff", "", "10"]],
            ["data-array", "zb", []],
            ["i32", "after", 99]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        id,
        &wire,
        json!([
            ["i32", "after"],
            ["i32-array", "s"],
            ["i32-array", "z32"],
            ["i64-array", "l"],
            ["i64-array", "z64"],
            ["string-array", "t"],
            ["string-array-optional", "t"],
            ["string-array-optional", "zt"],
            ["bytes-array", "b"],
            ["data-array", "d"],
            ["data-array", "zb"],
            ["string-array", "absent"],
            ["string-array-optional", "absent"],
            ["bytes-array", "absent"],
            ["data-array", "absent"],
            ["i32-array", "absent"],
            ["i64-array", "absent"]
        ]),
        json!([
            99,
            [i32::MIN, 0, i32::MAX],
            [],
            [i64::MIN.to_string(), "0", i64::MAX.to_string()],
            [],
            ["", text, "a\0b"],
            ["", text, "a\0b"],
            [],
            ["00ff", "", "10"],
            ["00ff", "", "10"],
            [],
            [],
            null,
            [],
            null,
            [],
            []
        ]),
    );
    raw(
        &mut rows,
        id,
        "i32-array",
        &small,
        json!([i32::MIN, 0, i32::MAX]),
    );
    raw(
        &mut rows,
        id,
        "i64-array",
        &wide,
        json!([i64::MIN.to_string(), "0", i64::MAX.to_string()]),
    );
    raw(
        &mut rows,
        id,
        "string-array",
        &strings,
        json!(["", text, "a\0b"]),
    );
    raw(
        &mut rows,
        id,
        "bytes-array",
        &binary,
        json!(["00ff", "", "10"]),
    );
    check(rows);
}

#[test]
fn object_headers_custom_decoders_and_dictionaries() {
    let mut rows = vec![];
    let id = "C04";
    let one = record_number(RECORD_HASH, 4);
    let two = record_number(RECORD_HASH, -7);
    let unknown = record_number(UNKNOWN_HASH, 12);
    let array = sequence(2, [one.clone(), two.clone()].concat());
    let dict = sequence(1, [two.clone(), one.clone()].concat());
    let wire = [
        field("_", 5, &one),
        field("obj", 5, &two),
        field("custom", 5, &one),
        field("a", 8, &array),
        field("g", 8, &array),
        field("c", 8, &array),
        field("e", 8, &le32(0)),
        field("d", 9, &dict),
        field("k", 9, &dict),
        field("tail", 0, &le32(19)),
    ]
    .concat();
    encode(
        &mut rows,
        id,
        json!([
            ["root", "_", 4],
            ["record", "obj", -7],
            ["record-custom", "custom", 4],
            ["record-array", "a", [4, -7]],
            ["record-array-generic", "g", [4, -7]],
            ["record-array-custom", "c", [4, -7]],
            ["record-array", "e", []],
            ["record-dict", "d", [[-7, 4]]],
            ["record-dict-custom", "k", [[-7, 4]]],
            ["i32", "tail", 19]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        id,
        &wire,
        json!([
            ["i32", "tail"],
            ["root", "_"],
            ["record", "obj"],
            ["record-custom", "obj"],
            ["record-any", "custom"],
            ["record-throwing", "custom"],
            ["record-data", "obj"],
            ["record-array", "a"],
            ["record-array-direct", "g"],
            ["record-array-generic", "g"],
            ["record-array-custom", "c"],
            ["record-array-optional", "e"],
            ["record-dict", "d"],
            ["record-dict-key", "k"],
            ["record-dict-custom", "d"]
        ]),
        json!([
            19,
            4,
            -7,
            -7,
            4,
            4,
            [RECORD_HASH, hex_wire(&number(-7))],
            [4, -7],
            [4, -7],
            [4, -7],
            [4, -7],
            [],
            [[-7, 4]],
            [[-7, 4]],
            [[-7, 4]]
        ]),
    );
    decode(
        &mut rows,
        id,
        &number(29),
        json!([
            ["root-hash", "_", RECORD_HASH],
            ["root-hash", "_", UNKNOWN_HASH]
        ]),
        json!([29, null]),
    );
    let unknown_array = sequence(3, [one.clone(), unknown.clone(), two.clone()].concat());
    let unknown_dictionary = sequence(1, [unknown.clone(), one.clone()].concat());
    let legacy = [
        field("o", 5, &unknown),
        field("a", 8, &unknown_array),
        field("d", 9, &unknown_dictionary),
        field("legacy", 6, &le32(0)),
        field("nums", 6, &sequence(1, le32(4))),
    ]
    .concat();
    decode(
        &mut rows,
        id,
        &legacy,
        json!([
            ["record", "o"],
            ["record-any", "o"],
            ["record-array", "a"],
            ["record-array-generic", "a"],
            ["record-array-direct", "a"],
            ["record-dict", "d"],
            ["record-dict-key", "d"],
            ["record-dict-custom", "d"],
            ["record-array-optional", "legacy"],
            ["record-array-optional", "nums"],
            ["record-array-optional", "zero"],
            ["record-custom", "missing"],
            ["record-data", "missing"],
            ["record-throwing", "missing"],
            ["record-array-direct", "missing"],
            ["record-array-custom", "missing"],
            ["record-dict", "missing"],
            ["record-dict-key", "missing"],
            ["record-dict-custom", "missing"]
        ]),
        json!([
            null,
            12,
            [],
            [],
            [4, 12, -7],
            [],
            [[12, 4]],
            [[12, 4]],
            [],
            null,
            null,
            null,
            null,
            null,
            [],
            [],
            [],
            [],
            []
        ]),
    );
    raw(
        &mut rows,
        id,
        "record-array",
        &array,
        json!([hex_wire(&number(4)), hex_wire(&number(-7))]),
    );
    raw(
        &mut rows,
        id,
        "record-dict",
        &dict,
        json!([[hex_wire(&number(-7)), hex_wire(&number(4))]]),
    );
    check(rows);
}

#[test]
fn decoder_cursor_wraps_and_respects_matching_nil() {
    let mut rows = vec![];
    let id = "C05";
    let wire = [
        field("a", 0, &le32(10)),
        field("dup", 0, &le32(11)),
        field("dup", 4, &sized(b"word")),
        field("dup", 0, &le32(22)),
        field("z", 11, &[]),
        field("z", 0, &le32(99)),
        field("after", 2, &[1]),
    ]
    .concat();
    encode(
        &mut rows,
        id,
        json!([
            ["i32", "a", 10],
            ["i32", "dup", 11],
            ["string", "dup", "776f7264"],
            ["i32", "dup", 22],
            ["nil", "z"],
            ["i32", "z", 99],
            ["bool", "after", true]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        id,
        &wire,
        json!([
            ["contains", "dup"],
            ["i32", "dup"],
            ["i32", "dup"],
            ["i32", "dup"],
            ["string", "dup"],
            ["i32", "dup"],
            ["i32", "z"],
            ["i32", "z"],
            ["nil", "z"],
            ["contains", "z"],
            ["i32", "z"],
            ["nil", "a"],
            ["contains", "a"],
            ["i32", "a"],
            ["bool", "a"],
            ["contains", "missing"],
            ["bool", "after"]
        ]),
        json!([
            true, 11, 22, 11, "word", 22, null, 99, true, true, 99, false, true, 10, null, false,
            true
        ]),
    );
    check(rows);
}

#[test]
fn bounded_readers_reject_incomplete_payloads() {
    let mut rows = vec![];
    let id = "C06";
    raw(&mut rows, id, "data", &sized(&[]), json!(""));
    raw(&mut rows, id, "data", &sized(&[0, 255]), json!("00ff"));
    for (kind, wire) in [
        ("data", vec![]),
        ("data", le32(-1)),
        ("data", [le32(0), vec![1]].concat()),
        ("i32-array", vec![1, 0]),
        ("i32-array", le32(-1)),
        ("i32-array", sequence(2, le32(7))),
        ("i64-array", sequence(1, le32(7))),
        ("string-array", le32(i32::MAX)),
        ("string-array", sequence(1, le32(-1))),
        ("string-array", sequence(1, sized(&[0xff]))),
        ("bytes-array", sequence(2, sized(&[]))),
        ("bytes-array", sequence(1, [le32(2), vec![0]].concat())),
        ("record-array", vec![1, 0]),
        ("record-array", le32(-1)),
        ("record-array", sequence(1, le32(RECORD_HASH))),
        (
            "record-array",
            sequence(1, [le32(RECORD_HASH), le32(-1)].concat()),
        ),
        ("record-dict", sequence(1, record_number(RECORD_HASH, 1))),
        (
            "record-dict",
            sequence(
                1,
                [record(RECORD_HASH, &[]), le32(RECORD_HASH), le32(1)].concat(),
            ),
        ),
    ] {
        raw(&mut rows, id, kind, &wire, Value::Null);
    }
    for payload in [
        vec![],
        le32(-1),
        sequence(1, le32(VALUE_HASH)),
        sequence(1, [le32(VALUE_HASH), le32(-1)].concat()),
        sequence(1, [le32(VALUE_HASH), le32(7), vec![0]].concat()),
        sequence(1, record(VALUE_HASH, &field("v", 2, &[1]))),
    ] {
        decode(
            &mut rows,
            id,
            &field("a", 8, &payload),
            json!([["codable-array", "a"]]),
            json!([null]),
        );
    }
    for (wire, lookup, value) in [
        (
            field("a", 12, &sequence(1, sized(&[0xff]))),
            json!(["string-array-optional", "a"]),
            Value::Null,
        ),
        (
            field("a", 12, &sequence(1, sized(&[0xff]))),
            json!(["string-array", "a"]),
            json!([]),
        ),
        (
            field("a", 4, &sized(&[0xff])),
            json!(["string", "a", "fallback"]),
            json!("fallback"),
        ),
        (
            field("a", 4, &sized(&[0xff])),
            json!(["string", "a"]),
            Value::Null,
        ),
        (
            field("a", 4, &le32(-1)),
            json!(["contains", "next"]),
            json!(false),
        ),
        (
            field("a", 4, &le32(44)),
            json!(["string", "next", "fallback"]),
            json!("fallback"),
        ),
        (
            field("a", 0, &[0]),
            json!(["contains", "next"]),
            json!(false),
        ),
        (
            field("a", 255, &[]),
            json!(["contains", "next"]),
            json!(false),
        ),
        (vec![2, b'a'], json!(["contains", "next"]), json!(false)),
    ] {
        decode(&mut rows, id, &wire, json!([lookup]), json!([value]));
    }
    check(rows);
}

#[test]
fn codable_array_frames_are_independently_compatible() {
    let mut rows = vec![];
    let id = "C07";
    let values = [12, -1, 8];
    let array = sequence(
        values.len(),
        values
            .iter()
            .flat_map(|v| record_number(VALUE_HASH, *v))
            .collect(),
    );
    let wire = [
        field("json", 10, &sized(br#"{"v":7}"#)),
        field("one", 5, &record_number(VALUE_HASH, 7)),
        field("a", 8, &array),
        field("e", 8, &le32(0)),
        field("outer", 5, &record(ENVELOPE_HASH, &field("a", 8, &array))),
        field(
            "outer-empty",
            5,
            &record(ENVELOPE_HASH, &field("a", 6, &le32(0))),
        ),
        field("after", 0, &le32(24)),
    ]
    .concat();
    encode(
        &mut rows,
        id,
        json!([
            ["codable-json", "json", 7],
            ["codable", "one", 7],
            ["codable-array", "a", values],
            ["codable-array", "e", []],
            ["codable-envelope", "outer", values],
            ["codable-envelope", "outer-empty", []],
            ["i32", "after", 24]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        id,
        &wire,
        json!([
            ["i32", "after"],
            ["codable-json", "json"],
            ["codable", "one"],
            ["codable-array", "a"],
            ["codable-array", "e"],
            ["codable-envelope", "outer"],
            ["codable-envelope", "outer-empty"],
            ["codable-array", "missing"],
            ["codable", "missing"],
            ["codable-json", "missing"]
        ]),
        json!([24, 7, 7, values, [], values, [], null, null, null]),
    );
    check(rows);
}

#[test]
fn read_and_write_buffers_keep_independent_cursors() {
    let mut rows = vec![];
    let append = format!("aabb{}", "cf".repeat(300));
    let full = format!("00ff01{append}");
    push(
        &mut rows,
        "C08",
        json!(["coding", "buffers", "00ff01", append]),
        json!([full, "", "00ff", "aabb", 5, "00", "00ff", full, append, "", 2]),
        json!([]),
    );
    check(rows);
}

#[test]
fn array_record_keyed_integer_overruns_return_empty() {
    let mut rows = vec![];
    for (tag, reader, a, b) in [(6, "i32-array", 1, 2), (7, "i64-array", 0, 0)] {
        let bytes = [le32(i32::MAX), le32(a), le32(b)].concat();
        decode(
            &mut rows,
            "C03",
            &field("k", tag, &bytes),
            json!([[reader, "k"]]),
            json!([[]]),
        );
    }
    check(rows);
}

#[test]
fn array_record_keyed_blob_overruns_distinguish_nil_and_empty() {
    let mut rows = vec![];
    for (tag, reader, bytes, expected) in [
        (12, "string-array", b"abc", json!([[]])),
        (12, "string-array-optional", b"abc", json!([null])),
        (13, "bytes-array", &[1, 2, 3], json!([[]])),
    ] {
        let payload = [le32(1), le32(0x7fff0000), bytes.to_vec()].concat();
        decode(
            &mut rows,
            "C03",
            &field("k", tag, &payload),
            json!([[reader, "k"]]),
            expected,
        );
    }
    check(rows);
}

#[test]
fn keyed_required_optional_and_array_strings_preserve_the_leading_mark() {
    let mut rows = vec![];
    let text = "\u{feff}😀x";
    let bytes = text.as_bytes();
    let wire = [
        field("s", 4, &sized(bytes)),
        field("o", 4, &sized(bytes)),
        field(
            "a",
            12,
            &sequence(2, [sized(bytes), sized(b"plain")].concat()),
        ),
    ]
    .concat();
    encode(
        &mut rows,
        "C18",
        json!([
            ["string", "s", hex_wire(bytes)],
            ["string", "o", hex_wire(bytes)],
            ["string-array", "a", [hex_wire(bytes), hex_wire(b"plain")]]
        ]),
        &wire,
    );
    decode(
        &mut rows,
        "C18",
        &wire,
        json!([
            ["string", "s", "fallback"],
            ["string", "o"],
            ["string-array", "a"],
            ["string", "missing"]
        ]),
        json!([text, text, [text, "plain"], null]),
    );
    check(rows);
}

#[test]
fn negative_key_length_ends_the_search_and_keeps_earlier_fields() {
    let mut rows = vec![];
    let wire = [field("a", 0, &le32(7)), field("n", 11, &[]), vec![0xfe]].concat();
    decode(
        &mut rows,
        "C19",
        &wire,
        json!([["i32", "b"], ["contains", "b"], ["i32", "a"]]),
        json!([null, false, 7]),
    );
    check(rows);
}
