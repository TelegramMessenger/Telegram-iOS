use super::*;

#[test]
fn history_signals_complete_and_hidden_chat_disposal_is_safe_after_close() {
    let mut rows = vec![];
    push(
        &mut rows,
        "VCK01",
        json!(["viewchecks", "after-close"]),
        json!([
            true,
            true,
            true,
            false,
            [["complete"], ["complete"], ["complete"]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn a_contact_update_preserves_changes_to_its_existing_associated_peer() {
    let mut rows = vec![];
    push(
        &mut rows,
        "VCK02",
        json!(["viewchecks", "contact-identity"]),
        json!([true, false, "Renamed", [21903]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn chat_index_persists_unlisted_inclusion_and_additional_items_skip_short_rows() {
    let mut rows = vec![];
    push(
        &mut rows,
        "VCK03",
        json!(["viewchecks", "chat-rows"]),
        json!([[true, true, true], true, [[21905, true]]]),
        json!([]),
    );
    check(rows);
}
