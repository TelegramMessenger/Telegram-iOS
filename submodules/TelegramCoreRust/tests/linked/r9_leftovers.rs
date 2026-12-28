use crate::common::batch;
use serde_json::json;

#[test]
fn a_classic_sound_is_stored_by_number_and_read_back_as_its_cloud_file() {
    super::require_linked_backend();
    let output = batch(
        "linked-r9_leftovers",
        &[json!({"case": "classic_sound", "id": 7})],
    );
    assert_eq!(
        output[0],
        json!({"fields": {"e": 1, "p": 0, "s.v": 2, "s.i": 7}, "restored": ["cloud", "5078299559046677207"]})
    );
}

#[test]
fn a_recent_reactions_update_changes_no_account_state() {
    super::require_linked_backend();
    let output = batch(
        "linked-r9_leftovers",
        &[json!({"case": "ignored_update", "update": 0x6f78_63f4_u32.to_le_bytes()})],
    );
    assert_eq!(
        output[0],
        json!({"update": "updateRecentReactions", "operations": 0})
    );
}
