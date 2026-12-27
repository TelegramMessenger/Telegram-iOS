use super::*;

fn storage_step(
    rows: &mut Vec<Value>,
    case: &str,
    layout: &str,
    actions: Vec<Value>,
    reads: Vec<Value>,
) {
    let mut op = vec![json!("storage"), json!(layout)];
    op.extend(actions);
    push(rows, case, Value::Array(op), Value::Array(reads), json!([]));
}

fn restart_storage(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

fn hex_bytes(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn value_box_key_comparison_and_binary_operations() {
    let samples = [
        &[][..],
        &[0x00],
        &[0x00, 0x01],
        &[0x00, 0xff],
        &[0x01],
        &[0x7f],
        &[0x80],
        &[0xff],
        &[0xff, 0x00],
    ];
    let mut actions = Vec::new();
    let mut reads = Vec::new();
    for lhs in samples {
        for rhs in samples {
            actions.push(json!(["compare", hex_bytes(lhs), hex_bytes(rhs)]));
            reads.push(json!([lhs < rhs, lhs == rhs, rhs.starts_with(lhs)]));
        }
    }
    for (action, observed) in [
        (json!(["successor", "007fff"]), json!("008000")),
        (json!(["successor", "ffffff"]), json!("000000")),
        (json!(["predecessor", "010000"]), json!("00ffff")),
        (json!(["predecessor", "0000"]), json!("00")),
        (json!(["reverse", "001280ff"]), json!("ff801200")),
        (json!(["concat", "0080", "ff00"]), json!("0080ff00")),
        (
            json!(["slice", "00ff808102", 1, 3]),
            json!(["00", "ff8081", "ff8081", "00ff808102"]),
        ),
        (
            json!(["string", "é\0中", 3, 6]),
            json!(["c3a900e4b8ad", "é\0中", "中"]),
        ),
        (json!(["string", "é", 1, 2]), json!(["c3a9", "é", null])),
    ] {
        actions.push(action);
        reads.push(observed);
    }
    for (u8_value, i8_value, i32_value, u32_value, i64_value, u16_value, suffix) in [
        (
            0xf0_u8,
            i8::MIN,
            i32::MIN,
            u32::MAX,
            i64::MIN,
            0x1234_u16,
            [0x80, 0xff],
        ),
        (
            0,
            i8::MAX,
            i32::MAX,
            0x80ff,
            i64::MAX,
            u16::MAX,
            [0xff, 0x00],
        ),
        (u8::MAX, -1, -256, 0, -257, 0, [0x00, 0x00]),
    ] {
        let mut encoded = vec![u8_value, i8_value as u8];
        encoded.extend(i32_value.to_be_bytes());
        encoded.extend(u32_value.to_be_bytes());
        encoded.extend(i64_value.to_be_bytes());
        encoded.extend(u16_value.to_ne_bytes());
        encoded.extend(suffix);
        actions.push(json!([
            "integers",
            u8_value,
            i8_value,
            i32_value,
            u32_value,
            i64_value.to_string(),
            u16_value,
            hex_bytes(&suffix)
        ]));
        reads.push(json!([
            hex_bytes(&encoded),
            u8_value,
            i8_value,
            i32_value,
            u32_value,
            i64_value.to_string(),
            u16_value,
            hex_bytes(&suffix)
        ]));
    }
    let mut rows = Vec::new();
    storage_step(&mut rows, "D02-key", "key", actions, reads);
    check(rows);
}

fn check_ordered_table<K: Clone + Ord>(
    layout: &str,
    case: &str,
    keys: &[K],
    bounds: &[K],
    encode: impl Fn(&K) -> String,
) {
    let mut rows = Vec::new();
    let first = encode(&keys[0]);
    storage_step(
        &mut rows,
        case,
        layout,
        vec![
            json!(["get", first]),
            json!(["exists", first]),
            json!(["scan", 0]),
            json!(["rangeKeys", encode(&bounds[0]), encode(&bounds[1]), 0, 0]),
        ],
        vec![json!(null), json!(false), json!([]), json!([])],
    );

    let mut table = BTreeMap::new();
    let mut actions = vec![json!(["begin"])];
    for (index, key) in keys.iter().enumerate() {
        let value = if index == 0 {
            String::new()
        } else {
            format!("{index:04x}ff00")
        };
        actions.push(json!(["set", encode(key), value]));
        table.insert(key.clone(), value);
    }
    actions.extend([
        json!(["setOrIgnore", first, "ab"]),
        json!(["get", first]),
        json!(["exists", first]),
        json!(["count"]),
        json!(["commit"]),
    ]);
    storage_step(
        &mut rows,
        case,
        layout,
        actions,
        vec![json!(""), json!(true), json!(table.len())],
    );

    restart_storage(&mut rows, case);
    let mut actions = vec![json!(["scan", 0]), json!(["scanKeys", 3])];
    let mut reads = vec![
        json!(table
            .iter()
            .map(|(key, value)| [encode(key), value.clone()])
            .collect::<Vec<_>>()),
        json!(table.keys().take(3).map(&encode).collect::<Vec<_>>()),
    ];
    for start in bounds {
        for end in bounds {
            let (lower, upper) = if start <= end {
                (start, end)
            } else {
                (end, start)
            };
            let mut between: Vec<_> = table
                .iter()
                .filter(|(key, _)| lower < *key && *key < upper)
                .collect();
            if start > end {
                between.reverse();
            }
            actions.push(json!(["countRange", encode(start), encode(end)]));
            reads.push(json!(if start < end { between.len() } else { 0 }));
            for (limit, stop) in [(0, 0), (-1, 2), (1, 0), (3, 2), (5, 0)] {
                let count = [limit, stop]
                    .into_iter()
                    .filter(|bound| *bound > 0)
                    .map(|bound| bound as usize)
                    .min()
                    .unwrap_or(usize::MAX);
                let window = between.iter().take(count);
                actions.push(json!(["range", encode(start), encode(end), limit, stop]));
                reads.push(json!(window
                    .clone()
                    .map(|(key, value)| [encode(key), value.to_string()])
                    .collect::<Vec<_>>()));
                actions.push(json!([
                    "rangeKeys",
                    encode(start),
                    encode(end),
                    limit,
                    stop
                ]));
                reads.push(json!(window
                    .map(|(key, _)| encode(key))
                    .collect::<Vec<_>>()));
            }
        }
    }
    storage_step(&mut rows, case, layout, actions, reads);
    check(rows);
}

#[test]
fn value_box_binary_ranges_in_both_layouts() {
    let keys = [
        &[][..],
        &[0x80],
        &[0x00, 0x00],
        &[0xff],
        &[0x00],
        &[0x01, 0xff],
        &[0x01],
        &[0x00, 0xff],
        &[0x7f],
        &[0xff, 0xff],
    ];
    let bounds = [
        &[][..],
        &[0x00],
        &[0x00, 0x80],
        &[0x00, 0xff],
        &[0x01],
        &[0x80],
        &[0xff, 0xff, 0x00],
    ];
    for (layout, case) in [("binary", "D02-binary"), ("compact", "D02-compact")] {
        check_ordered_table(layout, case, &keys, &bounds, |key| hex_bytes(key));
    }
}

#[test]
fn value_box_int64_ranges_in_signed_numeric_order() {
    let keys = [
        256,
        -1,
        i64::MAX,
        i64::MIN,
        0,
        -257,
        1,
        255,
        -256,
        -128,
        128,
    ];
    let bounds = [i64::MIN, -257, -1, 0, 1, 256, i64::MAX];
    check_ordered_table("int64", "D02-int64", &keys, &bounds, i64::to_string);
}

#[test]
fn value_box_filtered_ranges_page_skips_and_honor_stop() {
    let mut rows = Vec::new();
    let mut actions = vec![json!(["begin"])];
    for (key, value) in [
        ("01", "a1"),
        ("02", "a2"),
        ("03", "a3"),
        ("04", "a4"),
        ("05", "a5"),
    ] {
        actions.push(json!(["set", key, value]));
    }
    actions.extend([
        json!(["commit"]),
        json!(["filteredRange", "00", "06", 2, ["01", "02", "04"], null]),
        json!(["filteredRangeKeys", "06", "00", 2, ["05", "04"], null]),
        json!(["filteredRange", "06", "00", 0, ["05"], "02"]),
        json!(["filteredRangeKeys", "00", "06", 0, ["01", "03"], "05"]),
        json!(["filteredRange", "00", "03", 1, ["01", "02"], null]),
        json!(["range", "00", "06", 0, 1]),
        json!(["scan", 2]),
        json!(["scanKeys", 0]),
    ]);
    storage_step(
        &mut rows,
        "D02-filter",
        "compact",
        actions,
        vec![
            json!([[["03", "a3"], ["05", "a5"]], ["01", "02", "03", "04", "05"]]),
            json!([["03", "02"], ["05", "04", "03", "02"]]),
            json!([[["04", "a4"], ["03", "a3"]], ["05", "04", "03", "02"]]),
            json!([["02", "04"], ["01", "02", "03", "04", "05"]]),
            json!([[], ["01", "02"]]),
            json!([["01", "a1"]]),
            json!([["01", "a1"], ["02", "a2"]]),
            json!(["01", "02", "03", "04", "05"]),
        ],
    );
    check(rows);
}

#[test]
fn value_box_mutations_and_committed_table_lifecycle() {
    let mut rows = Vec::new();
    let case = "D02-mutations";
    let large = "004280ff".repeat(6_001);
    storage_step(
        &mut rows,
        case,
        "binary",
        vec![
            json!(["begin"]),
            json!(["setOrIgnore", "01", ""]),
            json!(["exists", "01"]),
            json!(["get", "01"]),
            json!(["setOrIgnore", "01", "ff"]),
            json!(["get", "01"]),
            json!(["set", "01", "01"]),
            json!(["set", "02", large]),
            json!(["set", "0200", "a0"]),
            json!(["set", "03", "03"]),
            json!(["set", "04", "04"]),
            json!(["remove", "ff", true]),
            json!(["removeRange", "03", "02"]),
            json!(["copy", "02", "compact", "02"]),
            json!(["copy", "04", "compact", "03"]),
            json!(["copy", "01", "int64", i64::MIN.to_string()]),
            json!(["remove", "04", false]),
            json!(["count"]),
            json!(["commit"]),
            json!(["checkpoint"]),
        ],
        vec![json!(true), json!(""), json!(""), json!(1)],
    );
    restart_storage(&mut rows, case);
    storage_step(
        &mut rows,
        case,
        "binary",
        vec![
            json!(["scan", 0]),
            json!(["exists", "02"]),
            json!(["get", "0200"]),
            json!(["get", "03"]),
            json!(["get", "04"]),
        ],
        vec![
            json!([["01", "01"]]),
            json!(false),
            json!(null),
            json!(null),
            json!(null),
        ],
    );
    storage_step(
        &mut rows,
        case,
        "compact",
        vec![
            json!(["scan", 0]),
            json!(["begin"]),
            json!(["rename", "spare"]),
            json!(["commit"]),
            json!(["scanKeys", 0]),
        ],
        vec![json!([["03", "04"]]), json!([])],
    );
    storage_step(
        &mut rows,
        case,
        "int64",
        vec![
            json!(["get", i64::MIN.to_string()]),
            json!(["begin"]),
            json!(["set", "-4", "a4"]),
            json!(["set", "-3", "a3"]),
            json!(["set", "-2", large]),
            json!(["set", "-1", "a1"]),
            json!(["set", "0", ""]),
            json!(["get", "-2"]),
            json!(["removeRange", "-2", "-3"]),
            json!(["removeRange", "-4", "-4"]),
            json!(["commit"]),
            json!(["scan", 0]),
        ],
        vec![
            json!("01"),
            json!(large),
            json!([[i64::MIN.to_string(), "01"], ["-1", "a1"], ["0", ""]]),
        ],
    );
    restart_storage(&mut rows, case);
    storage_step(
        &mut rows,
        case,
        "spare",
        vec![
            json!(["count"]),
            json!(["get", "03"]),
            json!(["begin"]),
            json!(["clear"]),
            json!(["count"]),
            json!(["set", "04", "01"]),
            json!(["removeTable"]),
            json!(["exists", "04"]),
            json!(["set", "05", "02"]),
            json!(["commit"]),
            json!(["scan", 0]),
        ],
        vec![
            json!(1),
            json!("04"),
            json!(0),
            json!(false),
            json!([["05", "02"]]),
        ],
    );
    storage_step(
        &mut rows,
        case,
        "spare",
        vec![json!(["drop"]), json!(["scanKeys", 0])],
        vec![json!([])],
    );
    restart_storage(&mut rows, case);
    storage_step(
        &mut rows,
        case,
        "int64",
        vec![json!(["scan", 0]), json!(["get", i64::MIN.to_string()])],
        vec![json!([]), json!(null)],
    );
    check(rows);
}

#[test]
fn value_box_open_failure_counter_and_non_owner_policy() {
    let case = "D02-recovery";
    let mut rows = Vec::new();
    storage_step(
        &mut rows,
        case,
        "binary",
        vec![
            json!(["begin"]),
            json!(["set", "01", "abcd"]),
            json!(["commit"]),
        ],
        vec![],
    );
    storage_step(
        &mut rows,
        case,
        "recovery",
        vec![
            json!(["failure", "permission"]),
            json!(["failure", "permission"]),
            json!(["failure", "io"]),
            json!(["failure", "permission"]),
            json!(["failure", "io"]),
        ],
        vec![
            json!([false, 0]),
            json!([false, 0]),
            json!([false, 1]),
            json!([false, 1]),
            json!([false, 2]),
        ],
    );
    restart_storage(&mut rows, case);
    storage_step(
        &mut rows,
        case,
        "recovery",
        vec![
            json!(["open", true, false, true]),
            json!(["open", true, true, true]),
            json!(["open", false, true, true]),
            json!(["failure", "io"]),
            json!(["open", false, false, true]),
            json!(["failure", "io"]),
            json!(["open", false, false, true]),
        ],
        vec![
            json!([true, false, 2]),
            json!([true, false, 2]),
            json!([true, false, 2]),
            json!([true, 3]),
            json!([true, true, 0]),
            json!([false, 1]),
            json!([true, true, 0]),
        ],
    );
    storage_step(
        &mut rows,
        case,
        "binary",
        vec![json!(["get", "01"]), json!(["count"])],
        vec![json!("abcd"), json!(1)],
    );
    check(rows);
}
