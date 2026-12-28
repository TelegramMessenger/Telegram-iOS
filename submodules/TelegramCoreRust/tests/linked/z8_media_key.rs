use serde_json::{json, Value};

const CREATE: &str = "CREATE TABLE IF NOT EXISTS t0 (key INTEGER PRIMARY KEY, value BLOB)";

fn observe(statements: &[&str]) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z8_media_key", &[json!({"statements": statements})])
        .pop()
        .unwrap()
}

#[test]
fn a_new_media_key_is_stored_and_configures_the_media_box() {
    assert_eq!(
        observe(&[CREATE]),
        json!({"configured": true, "storedLength": 36})
    );
}

#[test]
fn a_media_key_the_database_does_not_keep_is_not_used() {
    let drop = "CREATE TRIGGER z8_drop BEFORE INSERT ON t0 WHEN new.key = 4 BEGIN SELECT RAISE(IGNORE); END";
    assert_eq!(
        observe(&[CREATE, drop]),
        json!({"configured": false, "storedLength": 0})
    );
}
