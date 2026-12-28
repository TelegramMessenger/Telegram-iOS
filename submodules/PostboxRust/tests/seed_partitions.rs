use serde_json::{json, Value};
use std::{env, fs, io::Write, path::PathBuf};

#[path = "seeded/partitions.rs"]
mod partitions;
#[path = "seeded/runner.rs"]
mod runner;

fn perturb(actual: &mut Value, expected: &Value, pointer: &str, controls: &mut Vec<String>) {
    let value = actual.pointer(pointer).unwrap();
    let wrong = match value {
        Value::Array(items) if !items.is_empty() => {
            for i in 0..items.len() {
                perturb(actual, expected, &format!("{pointer}/{i}"), controls);
            }
            return;
        }
        Value::Object(fields) if !fields.is_empty() => {
            let keys: Vec<_> = fields
                .keys()
                .map(|k| k.replace('~', "~0").replace('/', "~1"))
                .collect();
            for key in keys {
                perturb(actual, expected, &format!("{pointer}/{key}"), controls);
            }
            return;
        }
        Value::Null => json!(0),
        Value::Bool(b) => json!(!b),
        Value::Number(n) if n.as_i64() == Some(0) => json!(1),
        Value::Number(_) => json!(0),
        Value::String(s) => json!(format!("{s}0")),
        Value::Array(_) => json!(["extra"]),
        Value::Object(_) => json!({"extra":true}),
    };
    let original = std::mem::replace(actual.pointer_mut(pointer).unwrap(), wrong);
    assert_eq!(
        runner::mismatch(std::slice::from_ref(expected), std::slice::from_ref(actual)),
        Some(0)
    );
    *actual.pointer_mut(pointer).unwrap() = original;
    controls.push(pointer.to_owned());
}

fn run(domain: &str) {
    let probe = PathBuf::from(env::var_os("POSTBOX_SWIFT").expect("Set POSTBOX_SWIFT"));
    let folder = PathBuf::from(env::var_os("POSTBOX_PARTITIONS").expect("Set POSTBOX_PARTITIONS"));
    let mut out = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(folder.join(format!("{domain}.jsonl")))
        .unwrap();
    let mut count = 0;
    for (id, steps) in partitions::cases() {
        if !id.starts_with(&format!("SP-{domain}-")) {
            continue;
        }
        let mut observed = runner::execute(&probe, id, &steps).unwrap_or_else(|(index, error)| {
            fs::write(
                folder.join(format!("{id}.failure.json")),
                json!({"id":id,"first_bad_index":index,"steps":steps,"error":error}).to_string(),
            )
            .unwrap();
            panic!("{id} at step {}: {error}", index + 1);
        });
        let mut controls = Vec::new();
        for (index, (reply, (_, reads))) in observed.iter_mut().zip(&steps).enumerate() {
            let expected = json!({"version":1,"case":id,"step":index+1,"status":"ok","reads":reads,"events":[]});
            let mut paths = vec![];
            for key in ["/reads", "/events", "/status"] {
                perturb(reply, &expected, key, &mut paths);
            }
            assert_eq!(*reply, expected);
            controls.push(paths);
        }
        writeln!(
            out,
            "{}",
            json!({"id":id,"steps":steps,"observed":observed,"controls":controls})
        )
        .unwrap();
        count += 1;
    }
    assert!(count > 0, "missing {domain}");
}

macro_rules! domains {
    ($($name:ident=$domain:literal),*) => {$(#[test] fn $name(){run($domain);})*};
}
domains!(
    d01 = "D01",
    d02 = "D02",
    d03 = "D03",
    d04 = "D04",
    d05 = "D05",
    d06 = "D06",
    d07 = "D07",
    d08 = "D08",
    d09 = "D09",
    d10 = "D10",
    d11 = "D11",
    d12 = "D12",
    d13 = "D13",
    d14 = "D14",
    d15 = "D15"
);
