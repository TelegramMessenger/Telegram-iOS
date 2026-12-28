use serde_json::{json, Value};
use std::io::{self, BufRead};

#[path = "../tests/support/reply.rs"]
mod reply;

fn changed(value: &Value) -> Value {
    match value {
        Value::Null => json!(false),
        Value::Bool(b) => json!(!b),
        Value::Number(n) if n.as_i64() == Some(0) => json!(1),
        Value::Number(_) => json!(0),
        Value::String(s) => json!(format!("{s}0")),
        Value::Array(a) if a.is_empty() => json!(["unexpected"]),
        Value::Array(_) => json!([]),
        Value::Object(m) if m.is_empty() => json!({"unexpected":true}),
        Value::Object(_) => json!({}),
    }
}

fn main() {
    for line in io::stdin().lock().lines() {
        let (id, expected, mut observed): (usize, Value, Value) =
            serde_json::from_str(&line.unwrap()).unwrap();
        let compare = |actual: &Value| {
            reply::compare(
                std::slice::from_ref(&expected),
                std::slice::from_ref(actual),
            )
        };
        compare(&observed).unwrap();
        let mut paths = vec![];
        for field in ["reads", "events"] {
            let items = observed[field].as_array().unwrap();
            if items.is_empty() {
                paths.push(format!("/{field}"));
            } else {
                paths.extend((0..items.len()).map(|index| format!("/{field}/{index}")));
            }
        }
        paths.push("/status".into());
        if observed.get("error").is_some() {
            paths.push("/error".into());
        }
        for path in &paths {
            let slot = observed.pointer_mut(path).unwrap();
            let wrong = changed(slot);
            let original = std::mem::replace(slot, wrong);
            assert!(compare(&observed).is_err(), "{id} {path}");
            *observed.pointer_mut(path).unwrap() = original;
        }
        compare(&observed).unwrap();
        println!("{}", json!([id, paths]));
    }
}
