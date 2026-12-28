mod common;

use serde_json::Value;

fn compare(observed: &Value, expected: &Value, path: &str) {
    match expected {
        Value::Object(fields) => {
            let actual = observed
                .as_object()
                .unwrap_or_else(|| panic!("{path} expected object, got {observed}"));
            assert!(!fields.is_empty(), "{path}");
            for (key, v) in fields {
                compare(
                    actual
                        .get(key)
                        .unwrap_or_else(|| panic!("{path}.{key} missing in {observed}")),
                    v,
                    &format!("{path}.{key}"),
                );
            }
        }
        Value::Array(items) => {
            let actual = observed
                .as_array()
                .unwrap_or_else(|| panic!("{path} expected array, got {observed}"));
            assert_eq!(actual.len(), items.len(), "{path} {observed}");
            for (i, (a, b)) in actual.iter().zip(items).enumerate() {
                compare(a, b, &format!("{path}[{i}]"));
            }
        }
        _ => assert_eq!(observed, expected, "{path}"),
    }
}

fn check(table: &str, probe: &str, count: usize) {
    let cases = table
        .lines()
        .map(|s| s.split('\t').collect::<Vec<_>>())
        .collect::<Vec<_>>();
    assert_eq!(cases.len(), count);
    for batch in cases.chunks(48) {
        let inputs = batch
            .iter()
            .flat_map(|r| r[3].split('|'))
            .collect::<Vec<_>>();
        let mut out = common::run(probe, &inputs)
            .into_iter()
            .map(|s| serde_json::from_str::<Value>(&s).unwrap());
        for row in batch {
            let size = row[3].split('|').count();
            let obs = if size == 1 {
                out.next().unwrap()
            } else {
                Value::Array(out.by_ref().take(size).collect())
            };
            let expected = serde_json::from_str(row[4]).unwrap();
            compare(
                &obs,
                &expected,
                &format!("{}:{} {}", row[0], row[1], row[3]),
            );
        }
    }
}

#[test]
fn wire_answers() {
    check(
        include_str!("../checks/guards/answers.tsv"),
        "GuardAnswers",
        50,
    );
}

#[test]
fn store_writes() {
    check(include_str!("../checks/guards/store.tsv"), "GuardStore", 36);
}
