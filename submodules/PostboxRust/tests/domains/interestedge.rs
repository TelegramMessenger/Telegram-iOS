use super::*;

fn run_edge(case: &str, mode: &str, actions: Value, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        case,
        json!(["interestedge", mode, actions]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn index_anchor_preserves_inline_media_and_refreshes_contacts_after_shared_peer_change() {
    let snapshot = |label: &str, linked: i32, contact: bool| {
        json!([[
            null,
            [
                [2, "inline", [], contact],
                [2, label, [linked], contact],
                [3, label, [linked], false]
            ],
            [false, true]
        ]])
    };
    run_edge(
        "IE01",
        "media",
        json!([["patch", "next", 621], ["patch", "next", 621]]),
        json!([
            snapshot("old", 620, true),
            [false, true, true],
            snapshot("next", 621, false),
            []
        ]),
    );
}

#[test]
fn unread_anchor_stays_loading_until_the_hole_containing_its_id_closes() {
    run_edge(
        "IE02",
        "loading",
        json!([["close", 1, 2], ["close", 3, i32::MAX - 1]]),
        json!([[[[3], [], []]], [], [[null, [], []]]]),
    );
}

#[test]
fn associated_chat_preload_reloads_when_the_previous_chat_is_filled() {
    let end = i32::MAX - 1;
    run_edge(
        "IE03",
        "associated",
        json!([["close", 1, end]]),
        json!([[[[end, 1], [], []]], [[null, [], []]]]),
    );
}
