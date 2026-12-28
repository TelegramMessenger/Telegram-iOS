use crate::common::batch;
use serde_json::{json, Value};

const NULL: u32 = 0x3f6d7b68;
const BOOL: u32 = 0xc7345e6a;
const NUMBER: u32 = 0x2be0dfa4;
const STRING: u32 = 0xb71e767a;
const ARRAY: u32 = 0xf7444763;
const OBJECT: u32 = 0x99c1d49d;
const OBJECT_VALUE: u32 = 0xc0de1bd9;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let results = batch("linked-input_json", &inputs);
    assert_eq!(results, expected);
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut output = vec![value.len() as u8];
    output.extend_from_slice(value.as_bytes());
    while output.len() % 4 != 0 {
        output.push(0);
    }
    output
}

fn list(constructor: u32, items: &[Vec<u8>]) -> Vec<u8> {
    [
        word(constructor),
        word(VECTOR),
        word(items.len() as u32),
        items.concat(),
    ]
    .concat()
}

fn null() -> Vec<u8> {
    word(NULL)
}

fn boolean(value: bool) -> Vec<u8> {
    [word(BOOL), word(if value { TRUE } else { FALSE })].concat()
}

fn number(value: f64) -> Vec<u8> {
    [word(NUMBER), value.to_le_bytes().to_vec()].concat()
}

fn string(value: &str) -> Vec<u8> {
    [word(STRING), text(value)].concat()
}

fn member(key: &str, value: Vec<u8>) -> Vec<u8> {
    [word(OBJECT_VALUE), text(key), value].concat()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn from_api(bytes: Vec<u8>) -> Value {
    json!({"op":"fromApi","data":hex(&bytes)})
}

fn to_api(text: &str) -> Value {
    json!({"op":"toApi","text":text})
}

#[test]
fn every_integer_width_becomes_a_number_in_literals() {
    let values = [
        "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64",
    ];
    let mut inputs: Vec<Value> = values.iter().map(|kind| json!([kind, 7])).collect();
    inputs.extend([
        json!(["double", 1.5]),
        json!(["bool", 1]),
        json!(["string", "x"]),
        json!(["null", 0]),
    ]);
    let pair =
        |value: Value| json!([["array", [value.clone()]], ["dictionary", { "k": value.clone() }]]);
    let mut expected: Vec<Value> = values.iter().map(|_| pair(json!(["number", 7]))).collect();
    expected.extend([
        pair(json!(["number", 1.5])),
        pair(json!(["bool", true])),
        pair(json!(["string", "x"])),
        pair(json!(["null"])),
    ]);
    check(
        vec![json!({"op":"typed","values":inputs})],
        vec![json!(expected)],
    );
}

#[test]
fn server_json_values_are_accepted_only_under_an_array_or_object_root() {
    let nested = list(
        OBJECT,
        &[
            member("n", number(2.5)),
            member(
                "a",
                list(ARRAY, &[null(), boolean(true), boolean(false), string("s")]),
            ),
            member("n", number(3.5)),
        ],
    );
    check(
        vec![
            from_api(nested),
            from_api(list(ARRAY, &[])),
            from_api(null()),
            from_api(boolean(true)),
            from_api(number(1.5)),
            from_api(string("s")),
        ],
        vec![
            json!(["dictionary", {
                "n":["number",3.5],
                "a":["array",[["null"],["bool",true],["bool",false],["string","s"]]]
            }]),
            json!(["array", []]),
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
        ],
    );
}

#[test]
fn local_json_is_serialized_to_server_json_values() {
    check(
        vec![to_api(r#"["s",2,{"k":"v"},[]]"#), to_api(r#"{"k":["a"]}"#)],
        vec![
            json!(hex(&list(
                ARRAY,
                &[
                    string("s"),
                    number(2.0),
                    list(OBJECT, &[member("k", string("v"))]),
                    list(ARRAY, &[]),
                ]
            ))),
            json!(hex(&list(
                OBJECT,
                &[member("k", list(ARRAY, &[string("a")]))]
            ))),
        ],
    );
}

#[test]
fn null_and_bool_values_serialize_only_below_the_root() {
    let tree = |tree: Value| json!({"op":"treeToApi","tree":tree});
    check(
        vec![
            tree(json!([
                "array",
                [["null"], ["bool", true], ["bool", false], ["number", -1.5]]
            ])),
            tree(json!(["null"])),
            tree(json!(["number", 1])),
            tree(json!(["string", "s"])),
            tree(json!(["bool", true])),
        ],
        vec![
            json!(hex(&list(
                ARRAY,
                &[null(), boolean(true), boolean(false), number(-1.5)]
            ))),
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
        ],
    );
}

#[test]
fn lookups_outside_the_container_find_nothing() {
    let lookup = |text: &str, keys: Value| json!({"op":"lookup","text":text,"keys":keys});
    check(
        vec![
            lookup(r#"["a","b"]"#, json!([1, 2, -1, "0"])),
            lookup(r#"{"k":"v"}"#, json!(["k", "absent", 0])),
        ],
        vec![
            json!(["b", "missing", "missing", "missing"]),
            json!(["v", "missing", "missing"]),
        ],
    );
}
