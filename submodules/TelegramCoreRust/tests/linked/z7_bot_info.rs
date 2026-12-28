use serde_json::{json, Value};

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z7_bot_info", &[input])
        .pop()
        .unwrap()
}

#[test]
fn update_bot_name_about_and_description_syncs_editable_and_public_fields() {
    let actual = run(json!({
        "kind": "bot_info",
        "boolTrue": words(&[0x997275b5])
    }));
    assert_eq!(
        actual,
        json!({
            "ok": [true, true, true, true],
            "requests": 4,
            "snap": {
                "p5FirstName": "NewBot",
                "c5EditableName": "NewBot",
                "c5About": "NewAbout",
                "c5EditableAbout": "NewAbout",
                "c5BotDesc": "NewDesc",
                "c5EditableDesc": "NewDesc",
                "c6BotInfoNil": true,
                "c6EditableDesc": "New6"
            }
        })
    );
}

#[test]
fn update_peer_title_error_color_updates_too_long_and_star_gift_extra_attribute() {
    let actual = run(json!({
        "kind": "peer_info_edges",
        "updatesTooLong": words(&[0xe317af7e])
    }));
    assert_eq!(
        actual,
        json!({
            "titleErr": "generic",
            "colorOk": true,
            "giftOk": true
        })
    );
}

#[test]
fn peer_color_emoji_status_and_birthday_dependency_tags_match_same_scope_only() {
    let actual = run(json!({
        "kind": "dependency_tags",
        "updatesTooLong": words(&[0xe317af7e]),
        "boolTrue": words(&[0x997275b5])
    }));
    assert_eq!(
        actual,
        json!([
            [true, false, false, false, false, false, false],
            [false, true, false, false, false, false, false],
            [false, false, true, false, false, false, false],
            [false, false, false, true, false, false, false],
            [false, false, false, false, true, false, false],
            [false, false, false, false, false, true, true],
            [false, false, false, false, false, true, true]
        ])
    );
}

#[test]
fn managed_contact_birthdays_completes_cycle_on_frozen_account() {
    let actual = run(json!({"kind": "birthdays_frozen"}));
    assert_eq!(actual, json!(1));
}
