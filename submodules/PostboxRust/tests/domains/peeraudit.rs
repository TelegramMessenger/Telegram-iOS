use super::*;

fn request(rows: &mut Vec<Value>, case: &str, args: Value, reads: Value) {
    let mut op = vec![json!("peeraudit")];
    op.extend(args.as_array().unwrap().iter().cloned());
    push(rows, case, json!(op), reads, json!([]));
}

#[test]
fn explicit_peer_view_refreshes_reread_associations_and_topic_drafts() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-refresh",
        json!(["refresh"]),
        json!([
            [false, false, false, false, true, true, true],
            [false, false, false, false, false, false, true],
            1,
            true,
            [2],
            ["topic draft", 2, 77, 41],
            false
        ]),
    );
    check(rows);
}

#[test]
fn repeated_cached_peer_updates_preserve_the_additional_peer() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-cache-replay",
        json!(["cacheReplay"]),
        json!([[[1, 2], null], [[1, 2, 4], [4]]]),
    );
    check(rows);
}

#[test]
fn rendered_peer_equality_checks_peer_count_and_associated_media() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-rendered",
        json!(["rendered"]),
        json!([false, false, false, false, true]),
    );
    check(rows);
}

#[test]
fn removed_chat_state_and_unreadable_contact_rows_preserve_other_entries() {
    let mut rows = vec![];
    let case = "D10-peer-audit-table";
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["chatState", 1, "temporary"],
            ["chatState", 2, "persistent"],
            ["readChatState", 1],
            ["readChatState", 2],
            ["incompatibleContact", "01"],
            ["contact", "02", "later"],
            ["contacts"]
        ]),
        json!(["temporary", "persistent", [["02", "later"]]]),
    );
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["chatState", 1, null],
            ["readChatState", 1],
            ["readChatState", 2]
        ]),
        json!([null, "persistent"]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["readChatState", 1],
            ["readChatState", 2],
            ["contacts"]
        ]),
        json!([null, "persistent", [["02", "later"]]]),
    );
    check(rows);
}

#[test]
fn settings_are_cleared_from_an_existing_view_until_its_peer_arrives() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-settings-before-peer",
        json!(["absentPeer"]),
        json!([[[[], 7]], [7, [[[], null]]], [7, []], [[[91], 8]]]),
    );
    check(rows);
}

#[test]
fn cached_message_views_ignore_read_replay_and_unrelated_removals() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-cached-message-replay",
        json!(["messageReplay"]),
        json!([
            [[[1], [1]]],
            [2, []],
            [[true, false], []],
            [[false, false], [[[], []]]]
        ]),
    );
    check(rows);
}
