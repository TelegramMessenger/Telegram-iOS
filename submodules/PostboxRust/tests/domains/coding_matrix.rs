use super::*;

struct Field {
    kind: &'static str,
    tag: u8,
    argument: Value,
    value: Value,
    payload: Vec<u8>,
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn append_count(bytes: &mut Vec<u8>, count: usize) {
    bytes.extend_from_slice(&u32::try_from(count).unwrap().to_le_bytes());
}

fn append_sized(bytes: &mut Vec<u8>, payload: &[u8]) {
    append_count(bytes, payload.len());
    bytes.extend_from_slice(payload);
}

fn append_field(bytes: &mut Vec<u8>, key: &str, tag: u8, payload: &[u8]) {
    bytes.push(u8::try_from(key.len()).unwrap());
    bytes.extend_from_slice(key.as_bytes());
    bytes.push(tag);
    bytes.extend_from_slice(payload);
}

fn field_keys(shape: &str) -> (String, String) {
    match shape {
        "short" => ("a".into(), "b".into()),
        "ascii_max" => {
            let prefix = "a".repeat(126);
            (format!("{prefix}b"), format!("{prefix}c"))
        }
        "composed" => ("é".into(), "è".into()),
        "decomposed" => ("e\u{301}".into(), "e\u{300}".into()),
        "four_byte" => ("🙂".into(), "🙃".into()),
        "embedded_nul" => ("a\0b".into(), "a\0c".into()),
        "utf8_max" => {
            let prefix = "🙂".repeat(31);
            (format!("{prefix}日"), format!("{prefix}本"))
        }
        _ => unreachable!(),
    }
}

fn scalar_field(kind: &'static str, tag: u8, value: Value, payload: &[u8]) -> Field {
    Field {
        kind,
        tag,
        argument: value.clone(),
        value,
        payload: payload.to_vec(),
    }
}

fn matrix_field(family: &str, sample: &str) -> Field {
    let sample = match sample {
        "zero" => 0,
        "low" => 1,
        "high" => 2,
        "boundary" => 3,
        "predecessor" => 4,
        _ => unreachable!(),
    };
    let count = [0, 1, 257, 256, 255][sample];

    match family {
        "i32" => {
            let number = [0_i32, i32::MIN, i32::MAX, 256, 255][sample];
            scalar_field("i32", 0, json!(number), &number.to_le_bytes())
        }
        "i64" => {
            let number = [0_i64, i64::MIN, i64::MAX, 0x1_0000_0000, 0xffff_ffff][sample];
            scalar_field("i64", 1, json!(number.to_string()), &number.to_le_bytes())
        }
        "double" => {
            let bits = [
                0_u64,
                0xfff0_0000_0000_0000,
                0x7ff0_0000_0000_0000,
                0x0010_0000_0000_0000,
                0x000f_ffff_ffff_ffff,
            ][sample];
            scalar_field(
                "double",
                3,
                json!(format!("{bits:016x}")),
                &bits.to_le_bytes(),
            )
        }
        "string" => {
            let value = match count {
                0 => String::new(),
                1 => "x".into(),
                257 => format!("{}x", "🙂".repeat(64)),
                256 => "é".repeat(128),
                255 => "e\u{301}".repeat(85),
                _ => unreachable!(),
            };
            let mut payload = Vec::new();
            append_sized(&mut payload, value.as_bytes());
            Field {
                kind: "string",
                tag: 4,
                argument: json!(hex(value.as_bytes())),
                value: json!(value),
                payload,
            }
        }
        "data" => {
            let bytes: Vec<u8> = [0xff, 0, 0x80, 0x12, 0x7f]
                .into_iter()
                .cycle()
                .take(count)
                .collect();
            let mut payload = Vec::new();
            append_sized(&mut payload, &bytes);
            scalar_field("data", 10, json!(hex(&bytes)), &payload)
        }
        "i32_array" => {
            let numbers: Vec<i32> = [i32::MIN, -1, 0, 0x1020_3040, i32::MAX]
                .into_iter()
                .cycle()
                .take(count)
                .collect();
            let mut payload = Vec::new();
            append_count(&mut payload, count);
            for number in &numbers {
                payload.extend_from_slice(&number.to_le_bytes());
            }
            scalar_field("i32-array", 6, json!(numbers), &payload)
        }
        "string_array" => {
            let strings: Vec<&str> = ["", "é", "e\u{301}", "a\0b", "🙂"]
                .into_iter()
                .cycle()
                .take(count)
                .collect();
            let mut payload = Vec::new();
            append_count(&mut payload, count);
            for string in &strings {
                append_sized(&mut payload, string.as_bytes());
            }
            Field {
                kind: "string-array",
                tag: 12,
                argument: json!(strings
                    .iter()
                    .map(|string| hex(string.as_bytes()))
                    .collect::<Vec<_>>()),
                value: json!(strings),
                payload,
            }
        }
        _ => unreachable!(),
    }
}

fn scenario(id: &str, family: &str, key_shape: &str, sample: &str, order: &str) {
    let (key, neighbor) = field_keys(key_shape);
    let field = matrix_field(family, sample);
    let mut target = Vec::new();
    append_field(&mut target, &key, field.tag, &field.payload);

    let mut surrounding_fields = Vec::new();
    append_field(&mut surrounding_fields, &neighbor, 2, &[1]);
    append_field(&mut surrounding_fields, "tail", 0, &194_i32.to_le_bytes());

    let target_operation = json!([field.kind, key, field.argument]);
    let neighbor_operation = json!(["bool", neighbor, true]);
    let tail_operation = json!(["i32", "tail", 194]);
    let (operations, wire) = match order {
        "target_first" => (
            [target_operation, neighbor_operation, tail_operation],
            [target, surrounding_fields].concat(),
        ),
        "target_last" => (
            [neighbor_operation, tail_operation, target_operation],
            [surrounding_fields, target].concat(),
        ),
        _ => unreachable!(),
    };

    let mut rows = Vec::new();
    push(
        &mut rows,
        id,
        json!([
            "coding",
            "encode",
            operations[0],
            operations[1],
            operations[2]
        ]),
        json!([hex(&wire)]),
        json!([]),
    );
    push(
        &mut rows,
        id,
        json!([
            "coding",
            "decode",
            hex(&wire),
            ["i32", "tail"],
            [field.kind, key],
            ["contains", neighbor],
            ["bool", neighbor],
            ["contains", "missing"],
            ["value-data", key],
            [field.kind, key]
        ]),
        json!([
            194,
            field.value,
            true,
            true,
            false,
            hex(&field.payload),
            field.value
        ]),
        json!([]),
    );
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/coding_matrix.rs"));
