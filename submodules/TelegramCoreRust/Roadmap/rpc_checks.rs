use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs;
use std::io::{self, BufRead, BufReader};

fn packet(value: &Value) -> Option<Vec<u8>> {
    if let Some(hex) = value.as_str() {
        if !hex.is_ascii() || hex.len() % 2 != 0 {
            return None;
        }
        return (0..hex.len())
            .step_by(2)
            .map(|at| u8::from_str_radix(&hex[at..at + 2], 16).ok())
            .collect();
    }
    serde_json::from_value(value.clone()).ok()
}

fn valid(bytes: &[u8], expected: u32) -> bool {
    bytes.len() % 4 == 0 && bytes.starts_with(&expected.to_le_bytes())
}

fn main() {
    let schema = fs::read_to_string("../TelegramApi/swift_scheme.tl").unwrap();
    let mut ids = BTreeMap::new();
    ids.insert("help.test", 0xc0e202f7u32);
    for line in schema.lines() {
        if let Some((name, hex)) = line
            .split_whitespace()
            .next()
            .and_then(|v| v.split_once('#'))
        {
            if let Ok(id) = u32::from_str_radix(hex, 16) {
                assert!(ids.insert(name, id).is_none(), "{name}");
            }
        }
    }
    let traces = env::args().nth(1).unwrap();
    let mut count = 0;
    for name in io::stdin().lock().lines().map(Result::unwrap) {
        let file = fs::File::open(format!("{traces}/{name}")).unwrap();
        for (batch, line) in BufReader::new(file).lines().enumerate() {
            let (suite, inputs, outputs): (String, Vec<Value>, Vec<Value>) =
                serde_json::from_str(&line.unwrap()).unwrap();
            assert_eq!(inputs.len(), outputs.len());
            for (index, (input, output)) in inputs.iter().zip(outputs).enumerate() {
                let Some(methods) = input.get("methods").and_then(Value::as_array) else {
                    continue;
                };
                let expected: BTreeSet<_> = methods.iter().map(|v| v.as_str().unwrap()).collect();
                for key in ["requests", "rpc", "payloads"] {
                    let Some(map) = output.get(key).and_then(Value::as_object) else {
                        continue;
                    };
                    let actual: BTreeSet<_> = map.keys().map(String::as_str).collect();
                    assert_eq!(actual, expected, "{name} {batch} {index} {key}");
                    let mut counts = 0;
                    if let Some(first) = actual.first() {
                        let mut missing = actual.clone();
                        missing.remove(first);
                        assert_ne!(missing, expected);
                    }
                    let mut packets = 0;
                    let mut empty = 0;
                    for (method, values) in map {
                        if matches!(suite.as_str(), "linked-z3e_calls" | "linked-z3e_contacts") {
                            assert!(values.is_u64(), "{name} {method}");
                            counts += 1;
                            continue;
                        }
                        let list = values
                            .as_array()
                            .unwrap_or_else(|| panic!("{name} {method}: {values}"));
                        if list.is_empty() {
                            empty += 1;
                        }
                        for value in list {
                            let mut bytes =
                                packet(value).unwrap_or_else(|| panic!("{name} {method}"));
                            let id = *ids
                                .get(method.as_str())
                                .unwrap_or_else(|| panic!("{name} {method}"));
                            assert!(
                                valid(&bytes, id),
                                "{name} {method} {id:x} {:?}",
                                bytes.get(..4)
                            );
                            bytes[0] ^= 1;
                            assert!(!valid(&bytes, id), "{name} {method}");
                            packets += 1;
                        }
                    }
                    println!(
                        "{name},{suite},{batch},{index},{key},{},{empty},{packets},{counts}",
                        map.len()
                    );
                    count += 1;
                }
            }
        }
    }
    assert_ne!(count, 0);
}
