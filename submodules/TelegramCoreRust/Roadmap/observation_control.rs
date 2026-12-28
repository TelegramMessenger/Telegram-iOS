use serde_json::{json, Value};
use std::env;
use std::fs;
use std::io::{self, BufRead};

fn perturb(value: &mut Value, path: &mut Vec<String>) {
    match value {
        Value::Array(items) if !items.is_empty() => {
            path.push("0".into());
            perturb(&mut items[0], path);
        }
        Value::Object(items) if !items.is_empty() => {
            let (key, item) = items.iter_mut().next().unwrap();
            path.push(key.clone());
            perturb(item, path);
        }
        Value::Bool(flag) => *flag = !*flag,
        Value::String(text) => text.push('!'),
        Value::Number(number) => *value = json!(if number.as_f64() == Some(0.0) { 1 } else { 0 }),
        Value::Null => *value = json!(true),
        _ => *value = Value::Null,
    }
}

fn main() {
    let suite = env::args().nth(1).unwrap();
    let log = fs::read_to_string(env::var_os("OBSERVATION_LOG").unwrap()).unwrap();
    let cursor = env::var_os("OBSERVATION_CURSOR").unwrap();
    let index: usize = fs::read_to_string(&cursor).unwrap().parse().unwrap();
    let record = log.lines().nth(index).expect("extra adapter invocation");
    let (name, inputs, mut results): (String, Vec<Value>, Vec<Value>) =
        serde_json::from_str(record).unwrap();
    let received: Vec<Value> = io::stdin()
        .lock()
        .lines()
        .map(|line| serde_json::from_str(&line.unwrap()).unwrap())
        .collect();
    assert_eq!(name, suite);
    assert_eq!(received, inputs);
    assert_eq!(results.len(), inputs.len());
    fs::write(cursor, (index + 1).to_string()).unwrap();
    if index == 0 {
        if let Some(output) = env::var_os("OBSERVATION_CHANGE") {
            let mut path = vec!["0".to_string()];
            perturb(&mut results[0], &mut path);
            fs::write(output, serde_json::to_vec(&path).unwrap()).unwrap();
        }
    }
    for result in results {
        println!("{result}");
    }
}
