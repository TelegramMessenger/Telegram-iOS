use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

#[test]
fn group_boundary_peer_maps_cloud_namespaces_and_falls_back_to_account() {
    super::require_linked_backend();
    let inputs = vec![json!({
        "kind": "groupBoundaryPeer",
        "accountPeer": [0, 1000],
        "peers": [[0, 17], [1, 29], [2, 53], [3, 88]]
    })];
    let expected = vec![json!([
        ["user", 17],
        ["chat", 29],
        ["channel", 53],
        ["user", 1000]
    ])];
    assert_eq!(crate::common::batch("linked-z3a_holes", &inputs), expected);
}

#[test]
fn write_fetched_chat_list_page_preserves_non_cloud_ttl_cached_data() {
    super::require_linked_backend();
    let inputs = vec![json!({
        "kind": "writeFetchedChatListPageTtl",
        "secretPeer": [3, 77],
        "userPeer": [0, 78]
    })];
    let expected = vec![json!({
        "secretTitle": "keep",
        "userTtl": 120
    })];
    assert_eq!(crate::common::batch("linked-z3a_holes", &inputs), expected);
}

#[test]
fn managed_message_history_holes_logs_pending_entry_description_and_fills_hole() {
    super::require_linked_backend();
    let empty_messages = words(&[
        0x1d73e7ea, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0,
    ]);
    let inputs = vec![json!({
        "kind": "managedHolesLog",
        "historyReply": empty_messages
    })];
    let expected = vec![json!({
        "sawAdding": true,
        "requests": 1
    })];
    assert_eq!(crate::common::batch("linked-z3a_holes", &inputs), expected);
}
