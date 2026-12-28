use super::*;

pub fn cases() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    let mut cases = coding();
    cases.extend(storage());
    cases.extend(schema());
    cases.extend(preferences());
    cases
}

fn restart() -> (Value, Value) {
    (json!(["restart"]), json!([]))
}

fn coding() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    let text = "é".repeat(128);
    let payload = "c3a9".repeat(128);
    let min_wire = format!("016e000000008001730400010000{payload}017a0b");
    let max_wire = "016e00ffffff7f0173040100000000017a0b";
    let max_key = format!("{}x", "é".repeat(63));
    let max_key_wire = format!("7f{}780b01610201", "c3a9".repeat(63));
    let duplicate_wire = "01780001000000017800feffffff01780003000000";
    vec![
        (
            "SP-D01-empty",
            vec![
                (json!(["coding", "encode"]), json!([""])),
                (json!(["decode", ""]), json!([null, null, false])),
                (
                    json!(["encode", 0, ""]),
                    json!(["016e000000000001730400000000017a0b"]),
                ),
                (
                    json!(["decode", "016e000000000001730400000000017a0b"]),
                    json!([0, "", true]),
                ),
            ],
        ),
        (
            "SP-D01-duplicate",
            vec![
                (
                    json!([
                        "coding",
                        "encode",
                        ["i32", "x", 1],
                        ["i32", "x", -2],
                        ["i32", "x", 3]
                    ]),
                    json!([duplicate_wire]),
                ),
                (
                    json!([
                        "coding",
                        "decode",
                        duplicate_wire,
                        ["contains", "x"],
                        ["i32", "x"],
                        ["contains", "x"],
                        ["i32", "x"],
                        ["i32", "x"],
                        ["i32", "x"]
                    ]),
                    json!([true, 1, true, -2, 3, 1]),
                ),
                (
                    json!([
                        "coding",
                        "decode",
                        "01780b01780007000000",
                        ["i32", "x", -1],
                        ["i32", "x"],
                        ["nil", "x"]
                    ]),
                    json!([-1, 7, true]),
                ),
            ],
        ),
        (
            "SP-D01-boundary",
            vec![
                (json!(["encode", i32::MIN, payload]), json!([min_wire])),
                (json!(["decode", min_wire]), json!([i32::MIN, text, true])),
                (json!(["encode", i32::MAX, "00"]), json!([max_wire])),
                (json!(["decode", max_wire]), json!([i32::MAX, "\0", true])),
                (
                    json!(["coding", "encode", ["nil", max_key], ["bool", "a", true]]),
                    json!([max_key_wire]),
                ),
                (
                    json!([
                        "coding",
                        "decode",
                        max_key_wire,
                        ["bool", "a"],
                        ["contains", max_key],
                        ["nil", max_key]
                    ]),
                    json!([true, true, true]),
                ),
            ],
        ),
        (
            "SP-D01-ordering",
            vec![(
                json!([
                    "coding",
                    "decode",
                    "017a0b0173040100000061016e002a000000",
                    ["i32", "n"],
                    ["i32", "missing", -1],
                    ["nil", "z"],
                    ["string", "s"],
                    ["i32", "n"],
                    ["string", "s"]
                ]),
                json!([42, -1, true, "a", 42, "a"]),
            )],
        ),
        (
            "SP-D01-invalid",
            vec![
                (
                    json!(["decode", "016e020101730001000000017a040100000078"]),
                    json!([null, null, false]),
                ),
                (
                    json!(["decode", "016e00f9ffffff01730402000000c0af017a0b"]),
                    json!([-7, null, true]),
                ),
                (
                    json!(["encode", 1, "ff"]),
                    json!(["016e000100000001730403000000efbfbd017a0b"]),
                ),
            ],
        ),
        (
            "SP-D01-failure",
            vec![
                (json!(["decode", "016eff"]), json!([null, null, false])),
                (
                    json!(["decode", "016e002a0000000173"]),
                    json!([42, null, false]),
                ),
                (
                    json!([
                        "coding",
                        "decode",
                        "01730401000000ff017a0b",
                        ["string", "s", "fallback"],
                        ["nil", "z"]
                    ]),
                    json!(["fallback", true]),
                ),
            ],
        ),
    ]
}

fn value_box(layout: &str, actions: Value, reads: Value) -> (Value, Value) {
    let mut op = vec![json!("storage"), json!(layout)];
    op.extend(actions.as_array().unwrap().iter().cloned());
    (Value::Array(op), reads)
}

fn storage() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    let mut empty = Vec::new();
    let mut duplicate = Vec::new();
    let mut boundary = Vec::new();
    let mut ordering = Vec::new();
    let mut restart_writes = Vec::new();
    let mut restart_reads = Vec::new();
    for layout in ["binary", "compact"] {
        empty.push(value_box(
            layout,
            json!([
                ["get", ""],
                ["exists", ""],
                ["scan", 0],
                ["range", "", "ff", 0, 0],
                ["begin"],
                ["remove", "", true],
                ["set", "", ""],
                ["commit"],
                ["get", ""],
                ["exists", ""],
                ["get", "00"],
                ["count"],
                ["scan", 0]
            ]),
            json!([null, false, [], [], "", true, null, 1, [["", ""]]]),
        ));
        duplicate.push(value_box(
            layout,
            json!([
                ["begin"],
                ["setOrIgnore", "ab", ""],
                ["setOrIgnore", "ab", "11"],
                ["get", "ab"],
                ["set", "ab", "22"],
                ["set", "ab", "33"],
                ["setOrIgnore", "ab", "44"],
                ["commit"],
                ["count"],
                ["scan", 0]
            ]),
            json!(["", 1, [["ab", "33"]]]),
        ));
        boundary.push(value_box(
            layout,
            json!([
                ["begin"],
                ["set", "", "01"],
                ["set", "00", "02"],
                ["set", "0000", "03"],
                ["set", "ff", "04"],
                ["set", "ff00", "05"],
                ["commit"],
                ["range", "", "ff00", 0, 0],
                ["range", "ff00", "", -1, 2],
                ["rangeKeys", "ff00", "", 1, 2],
                ["rangeKeys", "00", "0000", 0, 0],
                ["range", "ff", "ff", 0, 0],
                ["countRange", "", "ff00"],
                ["countRange", "ff00", ""],
                ["countRange", "ff", "ff"]
            ]),
            json!([
                [["00", "02"], ["0000", "03"], ["ff", "04"]],
                [["ff", "04"], ["0000", "03"]],
                ["ff"],
                [],
                [],
                3,
                0,
                0
            ]),
        ));
        ordering.push(value_box(
            layout,
            json!([
                ["begin"],
                ["set", "ff", "01"],
                ["set", "80", "02"],
                ["set", "0000", "03"],
                ["set", "7f", "04"],
                ["set", "00", "05"],
                ["commit"],
                ["scan", 0],
                ["scanKeys", 2],
                ["filteredRangeKeys", "00", "ff", 1, ["0000"], null],
                ["filteredRangeKeys", "ff", "00", 0, ["80"], "0000"]
            ]),
            json!([
                [
                    ["00", "05"],
                    ["0000", "03"],
                    ["7f", "04"],
                    ["80", "02"],
                    ["ff", "01"]
                ],
                ["00", "0000"],
                [["7f"], ["0000", "7f"]],
                [["7f"], ["80", "7f", "0000"]]
            ]),
        ));
        restart_writes.push(value_box(
            layout,
            json!([
                ["begin"],
                ["set", "00", "aa"],
                ["set", "0000", ""],
                ["set", "ff", "ff"],
                ["commit"],
                ["begin"],
                ["remove", "00", true],
                ["setOrIgnore", "ff", "80"],
                ["commit"],
                ["get", "00"],
                ["get", "0000"],
                ["get", "ff"]
            ]),
            json!([null, "", "ff"]),
        ));
        restart_reads.push(value_box(
            layout,
            json!([["get", "00"], ["get", "0000"], ["get", "ff"], ["scan", 0]]),
            json!([null, "", "ff", [["0000", ""], ["ff", "ff"]]]),
        ));
    }
    restart_writes.push(restart());
    restart_writes.extend(restart_reads);
    vec![
        ("SP-D02-empty", empty),
        ("SP-D02-duplicate", duplicate),
        ("SP-D02-boundary", boundary),
        ("SP-D02-ordering", ordering),
        (
            "SP-D02-invalid",
            vec![
                (
                    json!(["sqlnext", "columns", i32::MIN, i64::MAX.to_string()]),
                    json!([
                        [
                            i32::MIN,
                            i64::MAX.to_string(),
                            i64::MAX.to_string(),
                            i64::MAX.to_string()
                        ],
                        [null, "é\0x", null, null],
                        ["c3a90078", "c3a90078"],
                        true,
                        [true, true, true]
                    ]),
                ),
                (
                    json!(["sqlnext", "constraint", "4294967297", "-4294967297"]),
                    json!([0, 19, false, 0, ["-4294967297", "4294967297"]]),
                ),
                (
                    json!([
                        "p3mig",
                        "open-chain",
                        25,
                        [[35, "82", "a1"]],
                        [
                            ["corrupt-db", "6e6f74206120646174616261736521"],
                            ["open", "non-owner", false],
                            ["file-head", 16]
                        ]
                    ]),
                    json!([true, ["error", []], "6e6f74206120646174616261736521"]),
                ),
            ],
        ),
        (
            "SP-D02-failure",
            vec![
                value_box(
                    "binary",
                    json!([
                        ["begin"],
                        ["set", "01", "11"],
                        ["set", "02", "22"],
                        ["commit"]
                    ]),
                    json!([]),
                ),
                value_box(
                    "binary",
                    json!([
                        ["begin"],
                        ["set", "01", "aa"],
                        ["remove", "02", false],
                        ["set", "03", ""],
                        ["scan", 0]
                    ]),
                    json!([[["01", "aa"], ["03", ""]]]),
                ),
                value_box(
                    "binary",
                    json!([["scan", 0], ["get", "03"]]),
                    json!([[["01", "11"], ["02", "22"]], null]),
                ),
                value_box(
                    "recovery",
                    json!([
                        ["failure", "permission"],
                        ["failure", "io"],
                        ["failure", "permission"],
                        ["failure", "io"],
                        ["failure", "io"],
                        ["open", false, false, false]
                    ]),
                    json!([
                        [false, 0],
                        [false, 1],
                        [false, 1],
                        [false, 2],
                        [true, 3],
                        [true, false, 3]
                    ]),
                ),
                value_box(
                    "binary",
                    json!([["scan", 0], ["get", "03"]]),
                    json!([[["01", "11"], ["02", "22"]], null]),
                ),
            ],
        ),
        ("SP-D02-restart", restart_writes),
    ]
}

fn schema() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    let mut registry = vec![json!([11, null])];
    for version in 12..=24 {
        let kind = if version == 21 {
            "standalone"
        } else {
            "inplace"
        };
        registry.push(json!([version, kind]));
    }
    registry.extend([json!([25, null]), json!([26, null])]);
    let mut invalid = Vec::new();
    for (version, key, value) in [(11, "11", "01d1"), (26, "26", "f00e")] {
        invalid.push((
            json!([
                "p3mig",
                "open-chain",
                version,
                [[35, key, value]],
                [
                    ["open", "temporary", false],
                    ["open", "reader", false],
                    ["inspect", [[35, key]]]
                ]
            ]),
            json!([["error", []], ["error", []], [version, 7777, value]]),
        ));
    }
    let inspect = json!([
        "inspect",
        [[30, "count"], [30, "01"], [31, "02"], [35, "ff"]]
    ]);
    let pre_upgrade = json!([12, 7777, 1, "10", "20", ""]);
    vec![
        (
            "SP-D03-empty",
            vec![
                (
                    json!([
                        "p3mig",
                        "open-chain",
                        null,
                        [],
                        [
                            ["inspect", [[35, "ff"]]],
                            ["open", "owner", false],
                            ["tx-get-pref", "ff"],
                            ["close"],
                            ["inspect", [[35, "ff"]]]
                        ]
                    ]),
                    json!([
                        [null, 7777, null],
                        ["open", []],
                        null,
                        true,
                        [25, 7777, null]
                    ]),
                ),
                (
                    json!([
                        "p3mig",
                        "step",
                        12,
                        [],
                        [[30, "count"], [31, "count"], [35, "ff"]],
                        7777
                    ]),
                    json!(["inplace", 12, 13, 7777, true, [], 0, 0, null]),
                ),
            ],
        ),
        (
            "SP-D03-duplicate",
            vec![(
                json!([
                    "p3mig",
                    "open-chain",
                    24,
                    [[35, "01", "aa"], [35, "01", ""], [35, "0100", "bb"]],
                    [
                        ["open", "owner", false],
                        ["tx-get-pref", "01"],
                        ["close"],
                        ["open", "owner", false],
                        ["tx-get-pref", "0100"],
                        ["close"],
                        [
                            "inspect",
                            [[35, "count"], [35, "01"], [35, "0100"], [35, "02"]]
                        ]
                    ]
                ]),
                json!([
                    ["open", []],
                    "",
                    true,
                    ["open", []],
                    "bb",
                    true,
                    [25, 7777, 2, "", "bb", null]
                ]),
            )],
        ),
        (
            "SP-D03-boundary",
            vec![(json!(["p3mig", "registry"]), Value::Array(registry))],
        ),
        (
            "SP-D03-ordering",
            vec![(
                json!([
                    "p3mig",
                    "step-chain",
                    12,
                    25,
                    [[35, "80", "aa"], [35, "0000", ""], [35, "00", "bb"]],
                    [[35, "keys"], [35, "00"], [35, "0000"], [35, "80"]]
                ]),
                json!([
                    [
                        [12, "inplace", 13, []],
                        [13, "inplace", 14, []],
                        [14, "inplace", 15, []],
                        [15, "inplace", 16, []],
                        [16, "inplace", 17, []],
                        [17, "inplace", 18, []],
                        [18, "inplace", 19, [0]],
                        [19, "inplace", 20, []],
                        [20, "inplace", 21, [0, 10000]],
                        [21, "standalone", 22, []],
                        [22, "inplace", 23, [0, 10000]],
                        [23, "inplace", 24, []],
                        [24, "inplace", 25, []]
                    ],
                    25,
                    4242,
                    ["00", "0000", "80"],
                    "bb",
                    "",
                    "aa"
                ]),
            )],
        ),
        ("SP-D03-invalid", invalid),
        (
            "SP-D03-failure",
            vec![
                (
                    json!([
                        "p3mig",
                        "open-chain",
                        12,
                        [[30, "01", "10"], [31, "02", "20"], [35, "ff", ""]],
                        [inspect, ["uncommitted-upgrade", 12], inspect]
                    ]),
                    json!([pre_upgrade, [12, []], pre_upgrade]),
                ),
                (
                    json!([
                        "p3mig",
                        "open-chain",
                        23,
                        [[35, "23", "f0"]],
                        [
                            ["busy-open-attempt", "temporary"],
                            ["inspect", [[35, "23"]]],
                            ["open", "owner", false],
                            ["tx-get-pref", "23"],
                            ["close"],
                            ["inspect", [[59, "0000000100000000"], [35, "23"]]]
                        ]
                    ]),
                    json!([
                        [[true, true, true], "error", [], [true, true]],
                        [23, 7777, "f0"],
                        ["open", []],
                        "f0",
                        true,
                        [25, 7777, "", "f0"]
                    ]),
                ),
            ],
        ),
        (
            "SP-D03-restart",
            vec![
                (
                    json!([
                        "open",
                        "seed",
                        "schema-store",
                        21,
                        [["01", ""], ["0100", "b1"]]
                    ]),
                    json!([]),
                ),
                (
                    json!([
                        "open",
                        "connect",
                        "schema-store",
                        "writer",
                        "owner",
                        0,
                        false
                    ]),
                    json!(["open", [0, 1], false]),
                ),
                (
                    json!(["open", "tx", "writer", ["get", "01"], ["put", "02", "c1"]]),
                    json!([""]),
                ),
                (json!(["open", "disconnect", "writer"]), json!([])),
                restart(),
                (
                    json!([
                        "open",
                        "inspect",
                        "schema-store",
                        ["01", "0100", "02", "03"]
                    ]),
                    json!([25, 1234, true, false, ["", "b1", "c1", null]]),
                ),
                (
                    json!([
                        "open",
                        "connect",
                        "schema-store",
                        "reader",
                        "reader",
                        0,
                        false
                    ]),
                    json!(["open", [], false]),
                ),
                (
                    json!(["open", "tx", "reader", ["get", "02"]]),
                    json!(["c1"]),
                ),
                (json!(["open", "disconnect", "reader"]), json!([])),
            ],
        ),
    ]
}

fn preferences() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    let long_key = "ff".repeat(256);
    let long_value = "00ff".repeat(128);
    vec![
        (
            "SP-D04-empty",
            vec![
                (
                    json!([
                        "tx",
                        ["get", "aa"],
                        ["delete", "aa"],
                        ["get", "aa"],
                        ["scan"]
                    ]),
                    json!([null, null, []]),
                ),
                (
                    json!(["tx", ["put", "aa", ""], ["get", "aa"], ["scan"]]),
                    json!(["", []]),
                ),
                (
                    json!(["tx", ["get", "aa"], ["get", "ab"], ["scan"]]),
                    json!(["", null, [""]]),
                ),
            ],
        ),
        (
            "SP-D04-duplicate",
            vec![
                (
                    json!([
                        "tx",
                        ["replace", "ab", "11"],
                        ["put", "ab", "11"],
                        ["replace", "ab", "22"],
                        ["delete", "ab"],
                        ["delete", "ab"],
                        ["get", "ab"],
                        ["replace", "ab", "33"],
                        ["get", "ab"],
                        ["scan"]
                    ]),
                    json!([null, "11", null, null, "33", []]),
                ),
                (
                    json!([
                        "tx",
                        ["get", "ab"],
                        ["put", "ab", "33"],
                        ["get", "ab"],
                        ["scan"]
                    ]),
                    json!(["33", "33", ["33"]]),
                ),
            ],
        ),
        (
            "SP-D04-boundary",
            vec![
                (
                    json!([
                        "tx",
                        ["put", "ff00", "04"],
                        ["put", "ff", "03"],
                        ["put", "00", "02"],
                        ["put", "", "01"],
                        ["put", long_key, long_value]
                    ]),
                    json!([]),
                ),
                (
                    json!([
                        "tx",
                        ["get", ""],
                        ["get", "00"],
                        ["get", "0000"],
                        ["get", "ff"],
                        ["get", "ff00"],
                        ["get", long_key],
                        ["scan"]
                    ]),
                    json!([
                        "01",
                        "02",
                        null,
                        "03",
                        "04",
                        long_value,
                        ["01", "02", "03", "04", long_value]
                    ]),
                ),
            ],
        ),
        (
            "SP-D04-ordering",
            vec![
                (
                    json!([
                        "tx",
                        ["put", "80", "c0"],
                        ["put", "01", "b0"],
                        ["put", "0100", "a0"]
                    ]),
                    json!([]),
                ),
                (
                    json!([
                        "tx",
                        ["scan"],
                        ["delete", "01"],
                        ["put", "0100", "a1"],
                        ["put", "00", "d0"],
                        ["get", "01"],
                        ["get", "0100"],
                        ["get", "00"],
                        ["scan"]
                    ]),
                    json!([["b0", "a0", "c0"], null, "a1", "d0", ["b0", "a0", "c0"]]),
                ),
                (json!(["tx", ["scan"]]), json!([["d0", "a1", "c0"]])),
            ],
        ),
        (
            "SP-D04-opaque-bytes",
            vec![
                (
                    json!([
                        "tx",
                        ["put", "00", "015fff"],
                        ["put", "01", "fffe"],
                        ["get", "00"]
                    ]),
                    json!(["015fff"]),
                ),
                (
                    json!(["tx", ["get", "00"], ["get", "01"], ["get", "02"], ["scan"]]),
                    json!(["015fff", "fffe", null, ["015fff", "fffe"]]),
                ),
            ],
        ),
        (
            "SP-D04-restart",
            vec![
                (
                    json!([
                        "tx",
                        ["put", "01", "aa"],
                        ["put", "0100", ""],
                        ["put", "ff", "f0"]
                    ]),
                    json!([]),
                ),
                (
                    json!([
                        "tx",
                        ["delete", "01"],
                        ["replace", "ff", "f1"],
                        ["get", "01"],
                        ["get", "ff"]
                    ]),
                    json!(["f0", null, "f1"]),
                ),
                restart(),
                (
                    json!([
                        "tx",
                        ["get", "01"],
                        ["get", "0100"],
                        ["get", "ff"],
                        ["scan"]
                    ]),
                    json!([null, "", "f1", ["", "f1"]]),
                ),
            ],
        ),
    ]
}
