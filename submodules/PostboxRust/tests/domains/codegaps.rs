use super::*;

const ORDINAL_ITEM: u32 = 0xad32_61e6;
const ARCHIVED_OBJECT: u32 = 0x7e65_306c;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn sized(bytes: &[u8]) -> Vec<u8> {
    [((bytes.len() as u32).to_le_bytes()).as_slice(), bytes].concat()
}

fn field(key: &str, tag: u8, payload: &[u8]) -> Vec<u8> {
    [&[key.len() as u8], key.as_bytes(), &[tag], payload].concat()
}

fn object(hash: u32, payload: &[u8]) -> Vec<u8> {
    [hash.to_le_bytes().as_slice(), sized(payload).as_slice()].concat()
}

fn keyed(rows: &mut Vec<Value>, case: &str, kind: &str, bytes: &[u8], reads: Value) {
    push(
        rows,
        case,
        json!(["codegaps", "keyed", kind, hex(bytes)]),
        reads,
        json!([]),
    );
}

#[test]
fn adapted_keyed_decoder_reports_required_field_and_wire_type_errors() {
    let id = "C14";
    let mut rows = vec![];
    let values = [
        ("wide", field("wide", 1, &i64::MIN.to_le_bytes())),
        ("enabled", field("enabled", 2, &[1])),
        ("title", field("title", 4, &sized("é".as_bytes()))),
        ("ratio", field("ratio", 3, &1.25_f64.to_le_bytes())),
    ];
    keyed(
        &mut rows,
        id,
        "scalars",
        &values
            .iter()
            .flat_map(|(_, field)| field.clone())
            .collect::<Vec<_>>(),
        json!(["ok", i64::MIN.to_string(), true, "é", 1.25]),
    );
    for (missing, _) in &values {
        let missing_field: Vec<u8> = values
            .iter()
            .filter(|(key, _)| key != missing)
            .flat_map(|(_, data)| data.clone())
            .collect();
        keyed(
            &mut rows,
            id,
            "scalars",
            &missing_field,
            json!(["missing-key", missing]),
        );
    }
    for (tag, data) in [
        (0, (-200_i32).to_le_bytes().to_vec()),
        (1, i64::MAX.to_le_bytes().to_vec()),
        (2, vec![1]),
        (3, 1.25_f64.to_le_bytes().to_vec()),
        (4, sized(b"sample")),
        (11, vec![]),
    ] {
        keyed(
            &mut rows,
            id,
            "data",
            &field("v", tag, &data),
            json!(["wrong-type", ["v"]]),
        );
    }
    let binary = field("v", 10, &sized(&[0, 255, 128]));
    keyed(&mut rows, id, "data", &binary, json!(["ok", "00ff80"]));
    keyed(
        &mut rows,
        id,
        "nested",
        &binary,
        json!(["wrong-type", ["v"]]),
    );
    keyed(&mut rows, id, "raw", &binary, json!(["wrong-type", ["v"]]));
    keyed(
        &mut rows,
        id,
        "data",
        &field("w", 10, &sized(&[0])),
        json!(["missing-key", "v"]),
    );
    let nested = field("number", 0, &17_i32.to_le_bytes());
    let nested_field = field("v", 5, &object(ARCHIVED_OBJECT, &nested));
    keyed(&mut rows, id, "nested", &nested_field, json!(["ok", 17]));
    keyed(
        &mut rows,
        id,
        "raw",
        &nested_field,
        json!(["ok", ARCHIVED_OBJECT, hex(&nested)]),
    );
    check(rows);
}

#[test]
fn failed_native_object_decode_preserves_the_next_fields() {
    let id = "C15";
    let mut rows = vec![];
    let wire = [
        field(
            "first",
            5,
            &object(ARCHIVED_OBJECT, &field("number", 1, &34_i64.to_le_bytes())),
        ),
        field(
            "second",
            5,
            &object(ARCHIVED_OBJECT, &field("number", 0, &37_i32.to_le_bytes())),
        ),
        field("tail", 0, &29_i32.to_le_bytes()),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!(["codegaps", "native-object", hex(&wire)]),
        json!([null, 0, null, 37, 29]),
        json!([]),
    );
    let truncated_other_type = hex(&field("v", 4, &[]));
    push(
        &mut rows,
        id,
        json!([
            "coding",
            "decode",
            truncated_other_type,
            ["i32", "v"],
            ["i32", "w", -12]
        ]),
        json!([null, -12]),
        json!([]),
    );
    let invalid_key_length = [
        1_i32.to_le_bytes(),
        ARCHIVED_OBJECT.to_le_bytes(),
        9_i32.to_le_bytes(),
        ARCHIVED_OBJECT.to_le_bytes(),
        0_i32.to_le_bytes(),
    ]
    .concat();
    push(
        &mut rows,
        id,
        json!(["coding", "raw", "record-dict", hex(&invalid_key_length)]),
        json!([null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn adapted_unkeyed_encoder_counts_appended_records() {
    let id = "C16";
    let mut rows = vec![];
    let numbers = [-12_i32, 41, -12];
    let mut list = (numbers.len() as u32).to_le_bytes().to_vec();
    for (ordinal, value) in numbers.iter().enumerate() {
        let item = [
            field("i", 0, &(ordinal as i32).to_le_bytes()),
            field("v", 0, &value.to_le_bytes()),
        ]
        .concat();
        list.extend(object(ORDINAL_ITEM, &item));
    }
    push(
        &mut rows,
        id,
        json!(["codegaps", "ordinal-list", numbers]),
        json!([hex(&field("items", 8, &list))]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!(["codegaps", "ordinal-list", []]),
        json!([hex(&field("items", 6, &[0; 4]))]),
        json!([]),
    );
    check(rows);
}
