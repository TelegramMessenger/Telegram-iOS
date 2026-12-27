use super::*;

const RECORD: u32 = 0x7e65_306c;
const COLLECTIONS: u32 = 0xc11b_d35c;
const EMPTY: u32 = 0xe254_8dd5;
const NULLABLE: u32 = 0x3c70_a216;
const ALIAS: u32 = 0x1234_5678;
const UNKNOWN: u32 = 0x0765_4321;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn sized(bytes: &[u8]) -> Vec<u8> {
    [((bytes.len() as u32).to_le_bytes()).as_slice(), bytes].concat()
}

fn value(key: &str, tag: u8, body: &[u8]) -> Vec<u8> {
    [&[key.len() as u8], key.as_bytes(), &[tag], body].concat()
}

fn sequence(count: usize, body: &[u8]) -> Vec<u8> {
    [((count as u32).to_le_bytes()).as_slice(), body].concat()
}

fn object(hash: u32, body: &[u8]) -> Vec<u8> {
    [hash.to_le_bytes().as_slice(), &sized(body)].concat()
}

fn number(n: i32) -> Vec<u8> {
    value("n", 0, &n.to_le_bytes())
}

fn small_array(values: &[i32]) -> Vec<u8> {
    sequence(
        values.len(),
        &values
            .iter()
            .flat_map(|n| n.to_le_bytes())
            .collect::<Vec<_>>(),
    )
}

fn large_array(values: &[i64]) -> Vec<u8> {
    sequence(
        values.len(),
        &values
            .iter()
            .flat_map(|n| n.to_le_bytes())
            .collect::<Vec<_>>(),
    )
}

fn blobs(values: &[&[u8]]) -> Vec<u8> {
    sequence(
        values.len(),
        &values
            .iter()
            .flat_map(|data| sized(data))
            .collect::<Vec<_>>(),
    )
}

#[test]
fn adapted_collections_use_native_array_and_dictionary_frames() {
    let id = "C09";
    let mut rows = vec![];
    let small = [i32::MIN, 0, i32::MAX];
    let big = [i64::MIN, -29, i64::MAX];
    let words = ["\u{feff}🧪", "", "A\0B"];
    let data: [&[u8]; 3] = [&[0, 255], &[], &[171]];
    let inner = [
        value("i", 6, &small_array(&small)),
        value("l", 7, &large_array(&big)),
        value("s", 12, &blobs(&words.map(str::as_bytes))),
        value("b", 13, &blobs(&data)),
        value(
            "d",
            9,
            &sequence(
                1,
                &[object(RECORD, &number(17)), object(RECORD, &number(-9))].concat(),
            ),
        ),
    ]
    .concat();
    let wire = [
        value("x", 5, &object(COLLECTIONS, &inner)),
        value("tail", 2, &[1]),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!([
            "codec",
            "encode-collections",
            [
                small,
                big.map(|n| n.to_string()),
                words.map(|s| hex(s.as_bytes())),
                data.map(hex),
                [[17, -9]]
            ]
        ]),
        json!([hex(&wire)]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!(["codec", "decode-collections", hex(&wire)]),
        json!([
            [
                small,
                big.map(|n| n.to_string()),
                words,
                data.map(hex),
                [[17, -9]]
            ],
            true
        ]),
        json!([]),
    );
    let inner: Vec<u8> = ["i", "l", "s", "b", "d"]
        .iter()
        .flat_map(|key| value(key, 6, &[0; 4]))
        .collect();
    let empty = [
        value("x", 5, &object(COLLECTIONS, &inner)),
        value("tail", 2, &[1]),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!(["codec", "encode-collections", [[], [], [], [], []]]),
        json!([hex(&empty)]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!(["codec", "decode-collections", hex(&empty)]),
        json!([[[], [], [], [], []], true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn raw_object_adaptation_preserves_nested_payloads_and_explicit_nil() {
    let id = "C10";
    let mut rows = vec![];
    let child = number(-25);
    let first = number(2);
    let last = number(3);
    let wire = [
        value("child", 5, &object(RECORD, &child)),
        value(
            "list",
            8,
            &sequence(2, &[object(RECORD, &first), object(RECORD, &last)].concat()),
        ),
    ]
    .concat();
    let empty_and_nil = [
        value("e", 5, &object(EMPTY, &[])),
        value("x", 5, &object(NULLABLE, &value("n", 11, &[]))),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!(["codec", "encode-raw", [-25, 2, 3]]),
        json!([hex(&wire), hex(&empty_and_nil), ""]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!(["codec", "decode-raw", hex(&wire), hex(&empty_and_nil)]),
        json!([
            [0, hex(&wire)],
            [RECORD, hex(&child)],
            [[0, hex(&first)], [0, hex(&last)]],
            true,
            true,
            null
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn native_record_aliases_and_memory_buffers() {
    let id = "C11";
    let mut rows = vec![];
    let wire = [
        value("_", 5, &object(ALIAS, &number(27))),
        value(
            "a",
            8,
            &sequence(
                2,
                &[object(RECORD, &number(6)), object(ALIAS, &number(-4))].concat(),
            ),
        ),
        value(
            "d",
            9,
            &sequence(
                1,
                &[object(RECORD, &number(1)), object(UNKNOWN, &number(2))].concat(),
            ),
        ),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!(["codec", "native", hex(&wire)]),
        json!([RECORD, RECORD, 27, [6, -4], 0, 0, 0]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!(["codec", "native", ""]),
        json!([RECORD, RECORD, null, null, 0, 0, 0]),
        json!([]),
    );
    let inputs = ["ff", "00ff", "", "00", "01", "00ff"];
    push(
        &mut rows,
        id,
        json!(["codec", "memory", inputs]),
        json!([["", "00", "00ff", "00ff", "01", "ff"], 5, inputs]),
        json!([]),
    );
    check(rows);
}

#[test]
fn adapted_arrays_surface_corruption_and_typed_mismatches() {
    let id = "C12";
    let mut rows = vec![];
    let integers = small_array(&[5, 0, -2]);
    let wide = large_array(&[i64::MIN, i64::MAX]);
    let text = blobs(&[b"\0", "é".as_bytes()]);
    for (kind, data, expected) in [
        (
            "typed-i32",
            integers.clone(),
            json!(["ok", [3, [5, 0, -2]]]),
        ),
        (
            "typed-i64",
            wide.clone(),
            json!(["ok", [2, [i64::MIN.to_string(), i64::MAX.to_string()]]]),
        ),
        ("typed-string", text, json!(["ok", [2, ["\0", "é"]]])),
        ("typed-i32", small_array(&[]), json!(["ok", [0, []]])),
        ("i32-as-i64", integers.clone(), json!(["wrong-type"])),
        ("i32-as-string", integers, json!(["wrong-type"])),
        ("i64-as-i32", wide, json!(["wrong-type"])),
        ("i32", vec![1, 0], json!(["corrupted"])),
        (
            "i64",
            sequence(1, &5_i32.to_le_bytes()),
            json!(["corrupted"]),
        ),
        ("string", blobs(&[&[0xff]]), json!(["corrupted"])),
        (
            "bytes",
            sequence(1, &2_i32.to_le_bytes()),
            json!(["corrupted"]),
        ),
        (
            "objects",
            sequence(1, &object(RECORD, &[])[..4]),
            json!(["corrupted"]),
        ),
        (
            "dictionary",
            sequence(1, &object(RECORD, &[])),
            json!(["corrupted"]),
        ),
        (
            "typed-i32",
            sequence(2, &5_i32.to_le_bytes()),
            json!(["corrupted"]),
        ),
        (
            "objects",
            sequence(1, &object(RECORD, &[])),
            json!(["missing-key"]),
        ),
    ] {
        push(
            &mut rows,
            id,
            json!(["codec", "array", kind, hex(&data)]),
            expected,
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn field_scans_abort_on_truncated_values() {
    let id = "C13";
    let mut rows = vec![];
    let negative = (-1_i32).to_le_bytes().to_vec();
    let length = 3_i32.to_le_bytes();
    let wrapped = |payload: &[u8]| sequence(1, payload);
    let short_frame = [RECORD.to_le_bytes(), length].concat();
    let negative_frame = [RECORD.to_le_bytes().as_slice(), &negative].concat();
    let empty_object = object(RECORD, &[]);
    for (tag, payload) in [
        (4, vec![1]),
        (5, vec![1]),
        (5, negative_frame.clone()),
        (6, vec![1]),
        (6, negative.clone()),
        (7, vec![1]),
        (7, negative.clone()),
        (8, vec![1]),
        (8, wrapped(&[])),
        (8, wrapped(&negative_frame)),
        (8, wrapped(&short_frame)),
        (9, vec![1]),
        (9, wrapped(&[])),
        (9, wrapped(&negative_frame)),
        (9, wrapped(&empty_object)),
        (
            9,
            wrapped(&[empty_object.as_slice(), &negative_frame].concat()),
        ),
        (10, vec![1]),
        (10, negative.clone()),
        (12, vec![1]),
        (12, wrapped(&[])),
        (12, wrapped(&negative)),
        (13, wrapped(&length)),
    ] {
        let wire = hex(&value("a", tag, &payload));
        push(
            &mut rows,
            id,
            json!(["coding", "decode", wire, ["contains", "marker"]]),
            json!([false]),
            json!([]),
        );
        if tag != 5 {
            push(
                &mut rows,
                id,
                json!(["coding", "decode", wire, ["value-data", "a"]]),
                json!([null]),
                json!([]),
            );
        }
    }
    let wire = [
        value("i", 0, &1_i32.to_le_bytes()),
        value("l", 1, &2_i64.to_le_bytes()),
        value("b", 2, &[1]),
        value("f", 3, &(-0.0_f64).to_le_bytes()),
        value("s", 4, &sized(b"word")),
        value("d", 9, &[0; 4]),
        value("n", 11, &[]),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!([
            "coding",
            "decode",
            hex(&wire),
            ["value-data", "i"],
            ["value-data", "l"],
            ["value-data", "b"],
            ["value-data", "f"],
            ["value-data", "s"],
            ["value-data", "d"],
            ["value-data", "n"]
        ]),
        json!([
            "01000000",
            "0200000000000000",
            "01",
            "0000000000000080",
            "04000000776f7264",
            "00000000",
            ""
        ]),
        json!([]),
    );
    check(rows);
}
