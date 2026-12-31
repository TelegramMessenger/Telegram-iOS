use std::fs;

use postbox_core::value_box::{
    consecutive_open_failures, should_wipe_after_open_failure, Filter, KeyType, Options, TableSpec, ValueBox,
};
use serde_json::{json, Value};

use crate::{bytes, hex, long, text, unsupported};

fn table(layout: &str) -> TableSpec {
    match layout {
        "binary" => TableSpec::binary(1),
        "compact" => TableSpec::compact(2),
        "int64" => TableSpec::int64(3),
        "spare" => TableSpec::binary(4),
        _ => panic!("unknown table layout {layout}"),
    }
}

pub fn decode(value: &Value, spec: TableSpec) -> Vec<u8> {
    match spec.key_type {
        KeyType::Binary => bytes(value),
        KeyType::Int64 => text(value).parse::<i64>().expect("integer key").to_be_bytes().into(),
    }
}

pub fn encode(key: &[u8], spec: TableSpec) -> String {
    match spec.key_type {
        KeyType::Binary => hex(key),
        KeyType::Int64 => i64::from_be_bytes(key.try_into().expect("integer key")).to_string(),
    }
}

fn open(path: &str, temporary: bool, read_only: bool, owner: bool) -> Option<ValueBox> {
    let options = Options {
        is_temporary: temporary,
        is_read_only: read_only,
        use_caches: true,
        remove_on_error: owner,
        encryption: None,
    };
    ValueBox::open(path, options).ok()
}

fn recovery_probe(action: &[Value], path: &str) -> Value {
    let database = format!("{path}/db_sqlite");
    match text(&action[0]) {
        "failure" => {
            let code = match text(&action[1]) {
                "permission" => 1,
                "io" => 5,
                name => panic!("unknown open failure {name}"),
            };
            let wipes = should_wipe_after_open_failure(&database, code);
            json!([wipes, consecutive_open_failures(&database)])
        }
        "open" => {
            let flag = |index: usize| action[index].as_bool().expect("flag");
            let store = open(path, flag(1), flag(2), flag(3));
            json!([store.is_some(), store.as_ref().map(ValueBox::owns_files), consecutive_open_failures(&database)])
        }
        name => panic!("unknown recovery action {name}"),
    }
}

pub fn run(directory: &str, op: &[Value]) -> Vec<Value> {
    let actions = op[2..].iter().map(|action| action.as_array().expect("action").as_slice());
    let path = format!("{directory}/valuebox");
    match text(&op[1]) {
        "key" => unsupported("storage key"),
        "recovery" => {
            fs::create_dir_all(&path).expect("directory");
            actions.map(|action| recovery_probe(action, &path)).collect()
        }
        layout => {
            let store = open(&path, false, false, false).expect("store");
            let spec = table(layout);
            let mut reads = Vec::new();
            for action in actions {
                perform(action, &store, spec, &mut reads);
            }
            reads
        }
    }
}

fn perform(action: &[Value], store: &ValueBox, spec: TableSpec, reads: &mut Vec<Value>) {
    let at = |index: usize| decode(&action[index], spec);
    match text(&action[0]) {
        "begin" => store.begin().expect("begin"),
        "commit" => store.commit().expect("commit"),
        "checkpoint" => store.checkpoint(),
        "set" => store.set(spec, &at(1), &bytes(&action[2])),
        "setOrIgnore" => store.set_or_ignore(spec, &at(1), &bytes(&action[2])),
        "get" => reads.push(json!(store.get(spec, &at(1)).map(|value| hex(&value)))),
        "exists" => reads.push(json!(store.exists(spec, &at(1)))),
        "remove" => store.remove(spec, &at(1), action[2].as_bool().expect("flag")),
        "removeRange" => store.remove_range(spec, &at(1), &at(2)),
        "count" => reads.push(json!(store.count(spec))),
        "countRange" => reads.push(json!(store.count_range(spec, &at(1), &at(2)))),
        "copy" => {
            let target = table(text(&action[2]));
            store.copy(spec, &at(1), target, &decode(&action[3], target));
        }
        "rename" => store.rename(spec, table(text(&action[1]))),
        "clear" => store.remove_all(spec),
        "removeTable" => store.remove_table(spec),
        "drop" => store.drop_database().expect("reopen"),
        name @ ("range" | "rangeKeys") => {
            let (limit, stop) = (long(&action[3]), long(&action[4]));
            let mut rows = Vec::new();
            let mut push = |row: Value| {
                rows.push(row);
                stop <= 0 || (rows.len() as i64) < stop
            };
            if name == "range" {
                store.range(spec, &at(1), &at(2), limit, |key, value| push(json!([encode(key, spec), hex(value)])));
            } else {
                store.range_keys(spec, &at(1), &at(2), limit, |key| push(json!(encode(key, spec))));
            }
            reads.push(Value::Array(rows));
        }
        name @ ("filteredRange" | "filteredRangeKeys") => {
            let skipped = action[4].as_array().expect("skipped keys");
            let (mut visited, mut accepted) = (Vec::new(), Vec::new());
            let mut filter = |key: String, row: Value| {
                let key = json!(key);
                visited.push(key.clone());
                if key == action[5] {
                    Filter::Stop
                } else if skipped.contains(&key) {
                    Filter::Skip
                } else {
                    accepted.push(row);
                    Filter::Accept
                }
            };
            let limit = long(&action[3]);
            if name == "filteredRange" {
                store.filtered_range(spec, &at(1), &at(2), limit, |key, value| {
                    let key = encode(key, spec);
                    let row = json!([key, hex(value)]);
                    filter(key, row)
                });
            } else {
                store.filtered_range_keys(spec, &at(1), &at(2), limit, |key| {
                    let key = encode(key, spec);
                    let row = json!(key);
                    filter(key, row)
                });
            }
            reads.push(json!([accepted, visited]));
        }
        name @ ("scan" | "scanKeys") => {
            let stop = long(&action[1]);
            let mut rows = Vec::new();
            let mut push = |row: Value| {
                rows.push(row);
                stop <= 0 || (rows.len() as i64) < stop
            };
            if name == "scan" {
                store.scan(spec, |key, value| push(json!([encode(key, spec), hex(value)])));
            } else {
                store.scan_keys(spec, |key| push(json!(encode(key, spec))));
            }
            reads.push(Value::Array(rows));
        }
        name => panic!("unknown storage action {name}"),
    }
}
