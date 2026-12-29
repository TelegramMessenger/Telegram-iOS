#![forbid(unsafe_code)]

mod keys;
mod queries;
mod rotation;
mod storage;

use std::io::{self, BufRead, Write};

use postbox_sqlite::Error;
use serde_json::{json, Value};

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn bytes(value: &Value) -> Vec<u8> {
    let digits = text(value).as_bytes();
    assert_eq!(digits.len() % 2, 0, "hex text has whole bytes");
    let digit = |value: u8| (value as char).to_digit(16).expect("hex digit") as u8;
    digits.chunks(2).map(|pair| digit(pair[0]) << 4 | digit(pair[1])).collect()
}

pub fn text(value: &Value) -> &str {
    value.as_str().expect("text")
}

pub fn long(value: &Value) -> i64 {
    value.as_i64().expect("number")
}

pub fn int(value: &Value) -> i32 {
    i32::try_from(long(value)).expect("32-bit number")
}

pub fn list(value: &Value) -> &[Value] {
    value.as_array().expect("list")
}

pub fn unsupported(name: &str) -> ! {
    eprintln!("unsupported operation {name}");
    std::process::exit(2);
}

fn run(directory: &str, op: &[Value]) -> Result<Vec<Value>, Error> {
    Ok(match text(&op[0]) {
        "restart" => Vec::new(),
        "storage" => storage::run(directory, op),
        "p2mediab" => rotation::run(directory, text(&op[1])),
        "queries" => queries::run(directory, op),
        "sqlnext" => queries::statements(op),
        "durability" => keys::durability(directory, op),
        "recovery" => keys::recovery(directory, op),
        "storegaps" => keys::gaps(directory, op),
        "storeaudit" => keys::audit(directory, op)?,
        "databasechecks" => keys::checks(directory, op),
        "walnext" => keys::wal(directory, op),
        "snapshotnext" => keys::snapshot(directory, op),
        name => unsupported(name),
    })
}

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    let [_, directory, mode] = arguments.as_slice() else { panic!("usage: postbox-probe <directory> create|reopen") };
    assert!(matches!(mode.as_str(), "create" | "reopen"), "unknown mode {mode}");
    let mut output = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let mut reply: Value = serde_json::from_str(&line.expect("request")).expect("request JSON");
        let request = reply.as_object_mut().expect("request object");
        let op = request.remove("op").expect("operation");
        let (status, reads) = match run(directory, list(&op)) {
            Ok(reads) => ("ok", reads),
            Err(_) => {
                request.insert("error".into(), json!("transaction.begin.busy"));
                ("error", Vec::new())
            }
        };
        request.insert("status".into(), json!(status));
        request.insert("reads".into(), Value::Array(reads));
        request.insert("events".into(), json!([]));
        writeln!(output, "{reply}").and_then(|()| output.flush()).expect("reply");
    }
}
