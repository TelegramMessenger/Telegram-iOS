mod common;

use serde_json::Value;
use std::collections::HashSet;
use std::fs;
use std::path::Path;

#[test]
fn replay_every_fixture_against_the_selected_core() {
    let root =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("SwiftTests/TelegramCoreRustTests/Fixtures");
    let mut suites: Vec<_> = fs::read_dir(root)
        .unwrap()
        .map(|item| item.unwrap().path())
        .filter(|path| path.is_dir())
        .collect();
    suites.sort();
    assert!(!suites.is_empty());
    let mut ids = HashSet::new();
    for directory in suites {
        let suite = directory.file_name().unwrap().to_str().unwrap();
        let mut fixtures = fs::read_to_string(directory.join("cases.jsonl")).unwrap();
        let extra = directory.join("release.jsonl");
        if !cfg!(debug_assertions) && extra.exists() {
            fixtures.push('\n');
            fixtures.push_str(&fs::read_to_string(extra).unwrap());
        }
        if std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some() {
            for name in ["failures.jsonl", "debug-traps.jsonl"] {
                let path = directory.join(name);
                if path.exists() && (name == "failures.jsonl" || cfg!(debug_assertions)) {
                    fixtures.push('\n');
                    fixtures.push_str(&fs::read_to_string(path).unwrap());
                }
            }
        }
        let rows: Vec<Value> = fixtures
            .lines()
            .filter(|s| !s.is_empty())
            .map(|s| serde_json::from_str(s).unwrap())
            .collect();
        assert!(!rows.is_empty(), "{suite}");
        let inputs: Vec<_> = rows
            .iter()
            .map(|row| row.get("input").unwrap().clone())
            .collect();
        let outputs = common::batch(suite, &inputs);
        for (row, actual) in rows.iter().zip(outputs) {
            let id = row["id"].as_str().unwrap();
            assert!(ids.insert(id.to_owned()), "duplicate {id}");
            let expected = row.get("expected").unwrap();
            if let Some(failure) = expected.get("failure") {
                assert_eq!(
                    actual,
                    serde_json::json!({"failure": failure, "id": id}),
                    "{id}"
                );
            } else {
                assert_eq!(&actual, expected, "{id}");
            }
        }
    }
    println!("{} cases passed", ids.len());
}

#[test]
fn sequence_partial_overlap_never_advances_the_cursor() {
    let input = serde_json::json!({"seqStart":10,"seq":12,"local":10,"afterHole":false});
    let actual = common::invoke("sequence", input);
    assert_eq!(
        actual,
        serde_json::json!({"classification":"gap","end":12,"count":3})
    );
}
