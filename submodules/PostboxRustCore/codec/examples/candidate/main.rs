mod codable;
mod codec;
mod format;
mod plain;
mod values;

use std::io::Write;

use postbox_codec::json::Json;

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    let [_, folder, mode] = arguments.as_slice() else { panic!("candidate <folder> create|reopen") };
    let is_empty = std::fs::read_dir(folder).unwrap().next().is_none();
    assert!(mode == "reopen" || mode == "create" && is_empty, "{mode} {folder}");
    let mut output = std::io::stdout().lock();
    for line in std::io::stdin().lines() {
        let request = Json::parse(&line.unwrap()).expect("a request in JSON");
        let field = |key: &str| request.get(key).unwrap_or_else(|| panic!("no {key} in the request")).clone();
        assert_eq!(field("version"), 1.into());
        let reply = Json::map([
            ("version", 1.into()),
            ("case", field("case")),
            ("step", field("step")),
            ("status", "ok".into()),
            ("reads", Json::List(answer(list(&field("op"))))),
            ("events", Json::List(vec![])),
        ]);
        writeln!(output, "{reply}").unwrap();
    }
}

fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "encode" => plain::encode_record(rest),
        "decode" => plain::decode_record(rest),
        "coding" => plain::answer(rest),
        "adapted" => codable::envelope(rest),
        "array-record" => codable::array_record(rest),
        "codec" => codec::answer(rest),
        "codegaps" => codable::answer(rest),
        "values" => values::answer(rest),
        "singlechecks" => values::coding_path(rest),
        "p3fmt" => format::answer(rest),
        other => panic!("unknown operation {other}"),
    }
}

fn text(value: &Json) -> &str {
    value.as_str().expect("a text")
}

fn list(value: &Json) -> &[Json] {
    value.as_list().expect("a list")
}

fn i32(value: &Json) -> i32 {
    value.as_i32().expect("a number with 32 bits")
}

fn i64(value: &Json) -> i64 {
    value.as_i64().or_else(|| value.as_str()?.parse().ok()).expect("a number with 64 bits")
}

fn f64(value: f64) -> Json {
    Json::Number(value.to_string())
}

fn all<T>(value: &Json, read: impl Fn(&Json) -> T) -> Vec<T> {
    list(value).iter().map(read).collect()
}

fn bytes(value: &Json) -> Vec<u8> {
    let digits = text(value).as_bytes();
    assert!(digits.len().is_multiple_of(2));
    digits.chunks(2).map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()).collect()
}

fn hex(bytes: impl AsRef<[u8]>) -> String {
    bytes.as_ref().iter().map(|byte| format!("{byte:02x}")).collect()
}
