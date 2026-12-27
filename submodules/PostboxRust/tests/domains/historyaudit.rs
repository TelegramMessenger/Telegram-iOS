use super::*;

fn audit(case: &str, mode: &str, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        case,
        json!(["historyaudit", mode]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn associated_unread_anchor_loads_the_hole_at_the_read_boundary() {
    audit("HA01", "unread", json!([true, true, true, []]));
}

#[test]
fn external_read_boundaries_skip_foreign_peers_and_advance_over_outgoing_messages() {
    audit(
        "HA02",
        "external",
        json!([[1, 2, 3], [false, false, false], 3, 3, 3]),
    );
}

#[test]
fn nearest_hole_in_a_migrated_chat_wins_by_local_distance() {
    audit(
        "HA03",
        "ranges",
        json!([false, false, false, [1, 2, 3], 7, i32::MAX - 1, 0]),
    );
}

#[test]
fn refilling_a_tagged_album_excludes_the_retained_upper_boundary() {
    audit("HA04", "refill", json!([true, [2, 3]]));
}

#[test]
fn new_space_tracks_associated_peers_and_removes_stale_reply_references() {
    audit(
        "HA05",
        "references",
        json!([
            false,
            [true, true],
            true,
            ["Revised", "Revised"],
            "Revised",
            true,
            true,
            null
        ]),
    );
}

#[test]
fn media_patch_preserves_unrelated_attachments() {
    audit("HA06", "media", json!([true, [10, 21]]));
}

#[test]
fn custom_tag_replay_keeps_album_siblings_and_ignores_unrelated_removals() {
    audit(
        "HA07",
        "replay",
        json!([[true, [1]], [true, [1, 2]], [false, [1, 2]], false]),
    );
}

#[test]
fn loading_forum_anchor_drops_cached_thread_reads_once_and_responds_to_peer_updates() {
    audit(
        "HA08",
        "threadLoading",
        json!([[true], true, false, true, true, [2], [false]]),
    );
}

#[test]
fn closer_hole_switches_between_migrated_peers_in_both_directions() {
    audit("HA09", "distance", json!([7, 2, 7]));
}

#[test]
fn combined_external_history_keeps_external_indices_on_local_removal() {
    audit("HA10", "externalReplay", json!([false, false, [1, 2, 3]]));
}
