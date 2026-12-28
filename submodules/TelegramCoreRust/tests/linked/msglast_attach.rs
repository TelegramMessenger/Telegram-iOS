use serde_json::{json, Value};

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-msglast_attach", &[input]).remove(0)
}
fn with(base: &Value, field: &str, value: Value) -> Value {
    let mut changed = base.clone();
    changed[field] = value;
    changed
}
fn pairs(kind: &str, base: &Value, changes: &[(&str, Value)]) -> Vec<Value> {
    let mut rows = vec![json!({"kind": kind, "lhs": base, "rhs": base})];
    rows.extend(
        changes.iter().map(|(field, value)| {
            json!({"kind": kind, "lhs": base, "rhs": with(base, field, value.clone())})
        }),
    );
    rows
}
fn bot() -> Value {
    json!({"peerId": 41, "name": "Menu", "icon": 7, "peerTypes": 2, "flags": 1})
}

#[test]
fn every_stored_bot_field_takes_part_in_equality() {
    let changes = [
        ("peerId", json!(42)),
        ("name", json!("Other")),
        ("icon", json!(8)),
        ("peerTypes", json!(4)),
        ("flags", json!(2)),
    ];
    let menu = json!({"hash": 5, "bots": [bot()]});
    let mut rows = pairs("bot", &bot(), &changes);
    rows.extend(pairs(
        "menu",
        &menu,
        &[("hash", json!(6)), ("bots", json!([]))],
    ));
    assert_eq!(
        run(json!({"op": "equality", "pairs": rows})),
        json!([true, false, false, false, false, false, true, false, false])
    );
}

#[test]
fn every_bot_app_field_takes_part_in_equality() {
    let app = json!({
        "id": 1, "accessHash": 2, "shortName": "game", "title": "Game", "description": "Play",
        "photo": 3, "document": 4, "hash": 5, "flags": 1
    });
    let changes = [
        ("id", json!(9)),
        ("accessHash", json!(9)),
        ("shortName", json!("other")),
        ("title", json!("Other")),
        ("description", json!("Watch")),
        ("photo", json!(null)),
        ("document", json!(null)),
        ("hash", json!(9)),
        ("flags", json!(2)),
    ];
    assert_eq!(
        run(json!({"op": "equality", "pairs": pairs("app", &app, &changes)})),
        json!([true, false, false, false, false, false, false, false, false, false])
    );
}

#[test]
fn peer_type_sets_cover_every_chat_kind_and_default_to_private_ones() {
    assert_eq!(run(json!({"op": "flags"})), json!([31, 7]));
}

#[test]
fn a_cache_written_without_flags_derives_them_from_the_settings_marker() {
    let out = run(json!({"op": "legacy", "hash": 11, "bots": [
        {"peerId": 41, "name": "Old", "hasSettings": true},
        {"peerId": 42, "hasSettings": false},
        {"peerId": 43}
    ]}));
    assert_eq!(
        out,
        json!([
            11,
            [[41, "Old", 0, 7, 1], [42, "", 0, 7, 0], [43, "", 0, 7, 0]]
        ])
    );
}

#[test]
fn an_api_bot_app_converts_unless_it_is_not_modified() {
    let app = json!({
        "id": 10, "accessHash": 20, "shortName": "game", "title": "Game", "description": "Play",
        "photo": 30, "document": 40, "hash": 50
    });
    assert_eq!(
        run(json!({"op": "apiApp", "apps": [app, {}]})),
        json!([[10, 20, "game", "Game", "Play", 50, 0, null, null], null])
    );
}

#[test]
fn the_managed_refresh_reports_only_stored_answers() {
    let request = [words(&[0x16fcc2cb]), 0_i64.to_le_bytes().to_vec()].concat();
    let empty = [
        words(&[0x3c4301c0]),
        9_i64.to_le_bytes().to_vec(),
        words(&[0x1cb5c415, 0, 0x1cb5c415, 0]),
    ]
    .concat();
    assert_eq!(
        run(json!({"op": "managed", "replies": [empty], "expectValue": true})),
        json!([1, false, [request]])
    );
    assert_eq!(
        run(json!({"op": "managed", "replies": ["DENIED"], "expectValue": false})),
        json!([0, false, [request]])
    );
}
