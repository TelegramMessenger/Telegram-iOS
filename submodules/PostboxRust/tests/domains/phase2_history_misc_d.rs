// Phase 2 Bucket D: MessageHistory + Holes + Tags + Misc Swift reference parity tests
use super::*;
use std::collections::BTreeSet;

fn p2d_observe(id: &str, op: Value, reads: Value, normalize: impl Fn(&[Value]) -> Value) {
    let mut rows = vec![];
    push(&mut rows, id, op, reads, json!([]));
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let observed = replies[0]["reads"]
            .as_array()
            .expect("raw history observations");
        replies[0]["reads"] = normalize(observed);
        compare(&want, &replies).unwrap_or_else(|error| panic!("{exe}: {error}"));
    }
}

#[test]
fn chat_list_renaming_top_message_topic_reaches_row() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D01",
        json!(["p2histd", "chatlist-rename-top-topic"]),
        json!(["Old", ["Old", "General"], "New", ["New", "General"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn chat_list_outgoing_topic_read_reaches_row() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D02",
        json!(["p2histd", "chatlist-outgoing-topic-read"]),
        json!([2, "Old"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn thread_index_entry_carries_topic_counters() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D03",
        json!(["p2histd", "thread-index-topic-counters"]),
        json!([4, null, 5]),
        json!([]),
    );
    check(rows);
}

#[test]
fn combined_read_state_regular_chat_follows_read_state() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D04",
        json!(["p2histd", "forum-regular-chat-read-state"]),
        json!([4, 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn hole_indexes_answer_first_hole_strictly_above_id() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D05",
        json!(["p2histd", "hole-containing-strictly-above"]),
        json!([
            [{"everywhere": [50, 100]}, {}],
            [{"everywhere": [50, 100]}, {}]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn message_text_keeps_leading_bom() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D06",
        json!(["p2histd", "bom-message-keeps-leading", "efbbbff09f988078"]),
        json!([[0xFEFF, 0xD83D, 0xDE00, 0x78], "efbbbff09f988078"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn message_text_without_single_leading_bom_unchanged() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D07",
        json!([
            "p2histd",
            "bom-message-otherwise-unchanged",
            ["79f09f988078", "efbbbfefbbbf78", "61efbbbf62", ""]
        ]),
        json!([
            [[0x79, 0xD83D, 0xDE00, 0x78], "79f09f988078"],
            [[0xFEFF, 0xFEFF, 0x78], "efbbbfefbbbf78"],
            [[0x61, 0xFEFF, 0x62], "61efbbbf62"],
            [[], ""]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn leading_bom_restored_only_when_dropped() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D08",
        json!(["p2histd", "bom-restore-only-when-dropped"]),
        json!([
            [0xFEFF, 0x78],
            [0xFEFF, 0x78],
            [0xFEFF, 0xFEFF, 0x78],
            [0xFEFF, 0xFEFF, 0x78],
            [0x78]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn failed_table_get_all_lists_every_chat() {
    p2d_observe(
        "P2D09",
        json!(["p2histd", "failed-table-get-all"]),
        json!([152, true, false, [[1, 7], [3, 9]]]),
        |reads| {
            let mut ids: Vec<[i64; 4]> =
                serde_json::from_value(json!(reads)).expect("full message IDs");
            ids.sort_unstable();
            let mut wanted: Vec<_> = (1..=150).map(|id| [0, 123_456, 1, id]).collect();
            wanted.extend([[1, 9_876_543_210, 1, 7], [1, 9_876_543_210, 3, 9]]);
            assert_eq!(ids, wanted, "failed-message table membership or duplicates");
            let channel_ids: Vec<_> = ids
                .iter()
                .filter(|id| id[..2] == [1, 9_876_543_210])
                .map(|id| [id[2], id[3]])
                .collect();
            json!([
                ids.len(),
                true,
                ids.contains(&[1, 9_876_543_210, 1, 8]),
                channel_ids
            ])
        },
    );
}

#[test]
fn sync_read_state_persisted_ops_read_by_fresh_table() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D10",
        json!(["p2histd", "sync-read-state-fresh-table"]),
        json!([3, "validate", "push:nil:true", "push:nil:false"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_edit_in_place_reports_remove_then_insert() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D11",
        json!(["p2histd", "global-tags-edit-in-place"]),
        json!([[1], true, [[1, 1]], [1, 2], ["missed call"], [1], [1]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_readd_changed_tags_reports_remove_then_insert() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D12",
        json!(["p2histd", "global-tags-readd-changed"]),
        json!([true, [2], [1, 2]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_drop_all_reports_only_remove() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D13",
        json!(["p2histd", "global-tags-drop-all"]),
        json!([[3], 0, 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_edit_new_timestamp_removes_old_inserts_new() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D14",
        json!(["p2histd", "global-tags-edit-new-timestamp"]),
        json!([true, [1006], [5000], [5000]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_update_untagged_reports_nothing() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D15",
        json!(["p2histd", "global-tags-update-untagged"]),
        json!([0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_change_timestamp_reports_single_update() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D16",
        json!(["p2histd", "global-tags-change-timestamp"]),
        json!([1, ["updateTimestamp", 1, 5, 5000], [5000]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn global_tags_move_below_hole_reports_only_remove() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D17",
        json!(["p2histd", "global-tags-move-below-hole"]),
        json!([1, [1007], 0, 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_readd_unchanged_keeps_shared_count() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D18",
        json!(["p2histd", "media-ref-readd-unchanged"]),
        json!([2, 2]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_edit_in_place_keeps_shared_count() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D19",
        json!(["p2histd", "media-ref-edit-in-place"]),
        json!([2, 2]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_shared_row_freed_when_all_removed() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D20",
        json!(["p2histd", "media-ref-freed-all-gone"]),
        json!([2, null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_changing_multiplicity_keeps_exact_count() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D21",
        json!(["p2histd", "media-ref-multiplicity"]),
        json!([2, 3, 2, 1]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_change_timestamp_keeps_shared_count() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D22",
        json!(["p2histd", "media-ref-change-timestamp"]),
        json!([2, 2, 1]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_replace_media_releases_old_reference() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D23",
        json!(["p2histd", "media-ref-replace-media"]),
        json!([2, 1, "ref:100:0:1"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_readd_embedded_keeps_it_embedded() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D24",
        json!(["p2histd", "media-ref-readd-embedded"]),
        json!(["ref:100:0:3", null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_ref_second_message_promotes_embedded_to_counted() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D25",
        json!(["p2histd", "media-ref-promote-embedded"]),
        json!([2, 1]),
        json!([]),
    );
    check(rows);
}

#[test]
fn unembed_sharing_last_keeps_others() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D26",
        json!(["p2histd", "unembed-last"]),
        json!([
            ["first", "second", "shared"],
            ["first", "second", "shared"],
            ["shared"],
            2
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn unembed_sharing_first_keeps_others() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D27",
        json!(["p2histd", "unembed-first"]),
        json!([["shared", "after"], ["after", "shared"], ["shared"], 2]),
        json!([]),
    );
    check(rows);
}

#[test]
fn unembed_sharing_middle_keeps_neighbors() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D28",
        json!(["p2histd", "unembed-middle"]),
        json!([["before", "other", "shared"], 2, "ref:500:0:1"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn unembed_sharing_only_leaves_no_embedded() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D29",
        json!(["p2histd", "unembed-only"]),
        json!([["shared"], ["shared"], 2, 0, 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn thread_holes_view_follows_holes_and_newest_message() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D30",
        json!(["p2histd", "thread-holes-view-follows"]),
        json!([[], null, 7, [[3, 6]], 8, [[3, 6]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn thread_holes_view_does_not_initialize_index() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D31",
        json!(["p2histd", "thread-holes-view-lazy-init"]),
        json!([true, [[1, 2147483646]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn threads_table_thread_ids_reads_few_keys_per_thread() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D32",
        json!(["p2histd", "threads-table-thread-ids-bound"]),
        json!([[-5, 1, 2, 7], [3, 7], [9], true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn additional_data_initial_cached_peers_match_keys() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D33",
        json!(["p2histd", "additional-data-initial-cached-peers"]),
        json!([[[499, 499], [501, 501]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn additional_data_updated_cached_peers_agree_with_initial() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D34",
        json!(["p2histd", "additional-data-updated-cached-peers"]),
        json!([[[499, 499], [501, 501]], [[499, 499], [502, 502]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_stored_anchor_inside_hole() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D35",
        json!(["p2histd", "anchor-loading-inside-hole"]),
        json!([true, true, true, true, true, ["post"], 5]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_album_siblings_carried() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D36",
        json!(["p2histd", "anchor-loading-album-siblings"]),
        json!([true, [5, 6], ["a", "b"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_partial_view_makes_no_read_claim() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D37",
        json!(["p2histd", "anchor-loading-no-read-claim"]),
        json!([true, true, ["post"], null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_edit_updates_entry() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D38",
        json!(["p2histd", "anchor-loading-edit-updates"]),
        json!([true, ["edited"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_removing_hole_loads_anchor_once() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D39",
        json!(["p2histd", "anchor-loading-remove-hole"]),
        json!([false, false, ["post"], [5], 5]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_loaded_view_with_hole_below_not_partial() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D40",
        json!(["p2histd", "anchor-loading-loaded-hole-below"]),
        json!([false, false, true, ["a", "b", "c"], 6]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_anchor_only_copy_carries_anchor() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D41",
        json!(["p2histd", "anchor-loading-copy-anchor"]),
        json!([["b"], true, true, true, true, true, 6]),
        json!([]),
    );
    check(rows);
}

#[test]
fn anchor_while_loading_anchor_only_copy_keeps_album() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D42",
        json!(["p2histd", "anchor-loading-copy-album"]),
        json!([[5, 6], ["a", "b"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn combined_location_hole_below_channel_clips_group() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D43",
        json!(["p2histd", "combined-location-hole-clips-group"]),
        json!([["channel 0:10", "channel 0:11"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn combined_location_one_peer_namespaces_keep_own_numbering() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D44",
        json!(["p2histd", "combined-location-namespaces"]),
        json!([[
            "channel 0:1 0 of 2",
            "channel 1:1 0 of 1",
            "channel 0:2 1 of 2"
        ]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn hold_back_new_view_handed_ids_holds_back_newer_and_reports_hole() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D45",
        json!(["p2histd", "holdback-new-view-reports-hole"]),
        json!([[1, 2, 3, 4, 5], true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn hold_back_clipped_message_still_holds_newer_back() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D46",
        json!(["p2histd", "holdback-clipped-holds-newer"]),
        json!([[1, 2, 3, 4, 5], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5, 6, 7]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn hold_back_message_stored_below_over_added_hole_held_back() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D47",
        json!(["p2histd", "holdback-below-added-hole"]),
        json!([[], [14], [14], [7, 8, 9, 10, 11, 12, 13, 14]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn kept_messages_still_report_hole_for_fill() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D48",
        json!(["p2histd", "kept-messages-report-hole"]),
        json!([false, [1, 2, 3, 4, 5, 6, 7, 8, 9], true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn late_associated_readd_reply_attaches_cross_peer_target() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D49",
        json!(["p2histd", "late-associated-cross-peer-readd"]),
        json!([null, "m7"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interest_media_after_unread_anchor_ordered_up_to_three() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D50",
        json!(["p2histd", "interest-media-after-anchor"]),
        json!([["4:r4.0.0", "6:e6.0.0", "6:e6.1.0"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interest_media_in_read_anchor_message_counts() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D51",
        json!(["p2histd", "interest-media-in-anchor"]),
        json!([["2:e2.0", "2:r2.0"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interest_media_removed_and_replaced_by_edit() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D52",
        json!(["p2histd", "interest-media-edit-remove-replace"]),
        json!([["2:e2.0.0", "3:r3.0.0"], ["3:r3.0.0"], ["3:e3.0.1"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interest_media_renamed_chat_reports_new_peer() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D53",
        json!(["p2histd", "interest-media-rename-chat"]),
        json!(["Chat", "Renamed"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interest_media_raw_entries_might_carry_media() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D54",
        json!(["p2histd", "interest-media-raw-predicate"]),
        json!([[false, true, true, true, true], false]),
        json!([]),
    );
    check(rows);
}

fn p2d_interest_media_labels(messages: &[Value], anchor: usize, unread_count: i64) -> Vec<String> {
    if unread_count == 0 {
        return vec![];
    }
    let mut ordered: Vec<_> = messages.iter().collect();
    ordered.sort_unstable_by_key(|message| {
        (message[1].as_i64().unwrap(), message[0].as_u64().unwrap())
    });
    let start = ordered
        .iter()
        .rposition(|message| message[0].as_u64().unwrap() <= anchor as u64)
        .unwrap_or(0);
    let mut labels = vec![];
    for message in &ordered[start..] {
        let id = message[0].as_u64().unwrap();
        for item in message[2].as_array().expect("rendered message media") {
            if !item.is_null() {
                labels.push(format!("{id}:{}", item.as_str().expect("media label")));
            }
        }
        if labels.len() >= 3 {
            break;
        }
    }
    labels
}

fn p2d_interest_media_random_action(
    next: &mut impl FnMut(usize) -> usize,
    present: &mut BTreeSet<usize>,
    anchor: &mut usize,
) -> Vec<usize> {
    let op = next(6);
    let mut action = vec![op];
    match op {
        0 => {
            let id = 1 + next(10);
            action.push(id);
            if present.insert(id) {
                action.push(next(8));
            }
        }
        1 | 2 | 3 | 5 => {
            let candidates: Vec<_> = present
                .iter()
                .copied()
                .filter(|&id| op != 1 || id != *anchor)
                .collect();
            if candidates.is_empty() {
                return action;
            }
            let id = candidates[next(candidates.len())];
            action.push(id);
            match op {
                1 => {
                    present.remove(&id);
                }
                2 | 3 => action.push(next(8)),
                5 => *anchor = id,
                _ => unreachable!(),
            }
        }
        4 => {}
        _ => unreachable!(),
    }
    action
}

fn p2d_interest_media_random_case(id: &str, seed: u64, first: &[&str], last: &[&str]) {
    let seed_string = seed.to_string();
    p2d_observe(
        id,
        json!(["p2histd", "interest-media-random", seed_string]),
        json!([0, 0, 300, first, last]),
        |reads| {
            assert_eq!(reads.len(), 3);
            assert_eq!(reads[0], seed_string);
            let samples = reads[1].as_array().expect("initial and per-edit samples");
            assert_eq!(samples.len(), 301);
            let mut state = seed;
            let mut next = |bound: usize| {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
                ((state >> 33) % bound as u64) as usize
            };
            let mut present = BTreeSet::new();
            for id in 1..=10 {
                if next(3) != 0 || id == 5 {
                    next(8);
                    present.insert(id);
                }
            }
            let mut anchor = 5;
            for (position, value) in samples.iter().enumerate() {
                let sample = value.as_array().expect("interest media sample");
                assert_eq!(sample.len(), 6, "{id} sample {position}");
                let action = if position == 0 {
                    vec![]
                } else {
                    p2d_interest_media_random_action(&mut next, &mut present, &mut anchor)
                };
                assert_eq!(sample[0], json!(action), "{id} action at sample {position}");
                assert_eq!(
                    sample[1],
                    json!(anchor),
                    "{id} read anchor at sample {position}"
                );
                let read_state = sample[2].as_array().expect("persisted read state");
                assert_eq!(read_state.len(), 2);
                assert_eq!(
                    read_state[0],
                    json!(anchor),
                    "{id} stored read anchor at sample {position}"
                );
                let unread_count = read_state[1].as_i64().expect("combined unread count");
                let messages = sample[3].as_array().expect("direct message reads");
                let message_ids: Vec<_> = messages
                    .iter()
                    .map(|message| {
                        assert_eq!(message.as_array().expect("message record").len(), 3);
                        message[0].as_u64().expect("message ID") as usize
                    })
                    .collect();
                assert_eq!(
                    message_ids,
                    present.iter().copied().collect::<Vec<_>>(),
                    "{id} stored messages at sample {position}"
                );
                assert_eq!(
                    sample[4],
                    json!(p2d_interest_media_labels(messages, anchor, unread_count)),
                    "{id} media at sample {position} after {action:?}"
                );
                assert!(
                    sample[5].is_null(),
                    "{id} unexpected hole at sample {position}: {}",
                    sample[5]
                );
            }
            json!([0, 0, samples.len() - 1, samples[0][4], reads[2]])
        },
    );
}

#[test]
fn interest_media_random_edits_match_rendered_seed_default() {
    p2d_interest_media_random_case(
        "P2D55",
        11_400_714_819_323_198_485,
        &["8:r8.0.0", "8:r8.1.0", "10:r10.0.0"],
        &["6:s.298", "8:r8.0.299", "8:r8.1.299"],
    );
}

#[test]
fn interest_media_random_edits_match_rendered_seed_2() {
    p2d_interest_media_random_case("P2D56", 2, &["6:s.0", "7:e7.0.0"], &[]);
}

#[test]
fn interest_media_random_edits_match_rendered_seed_deadbeef() {
    p2d_interest_media_random_case(
        "P2D57",
        3_735_928_559,
        &["6:e6.0.0", "6:e6.1.0", "7:r7.0.0", "7:r7.1.0"],
        &["3:e3.0.294", "3:e3.1.294"],
    );
}

#[test]
fn interest_media_random_edits_match_rendered_seed_424242() {
    p2d_interest_media_random_case(
        "P2D58",
        424_242,
        &["5:e5.0.0", "6:e6.0.0", "6:e6.1.0"],
        &["3:e3.0.293", "3:e3.1.293"],
    );
}

#[test]
fn interest_media_random_edits_match_rendered_seed_7() {
    p2d_interest_media_random_case(
        "P2D59",
        7,
        &["5:e5.0.0", "5:e5.1.0", "6:e6.0.0", "6:e6.1.0"],
        &["1:e1.0.277", "1:e1.1.277", "2:e2.0.298", "2:e2.1.298"],
    );
}

#[test]
fn coding_decode_array_reads_codable_adapter_output() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D60",
        json!(["p2histd", "coding-decode-array-codable"]),
        json!([[[10, "ten"], [20, "twenty"]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn view_key_hash_messages_keys_hash_apart() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D61",
        json!(["p2histd", "view-key-hash-apart"]),
        json!([100, 100]),
        json!([]),
    );
    check(rows);
}

#[test]
fn view_key_hash_equal_messages_keys_hash_equal() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D62",
        json!(["p2histd", "view-key-hash-equal"]),
        json!([true, [0, 0]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_records_ids_global_ids_and_ranges() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D63",
        json!(["p2histd", "recent-del-records"]),
        json!([true, false, false, true, false, true, true, true, false, false, false, false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_entries_expire_after_lifetime() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D64",
        json!(["p2histd", "recent-del-expire"]),
        json!([[true, true, true], [false, false, false], [true, false]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_oldest_dropped_past_capacity() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D65",
        json!(["p2histd", "recent-del-capacity"]),
        json!([[false, true, true], [false, true, true]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_rerecording_id_keeps_it_recorded() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D66",
        json!(["p2histd", "recent-del-rerecord"]),
        json!([[true, true], [false, true, true], true, false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_delete_messages_records_every_requested_id() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D67",
        json!(["p2histd", "recent-del-delete-messages"]),
        json!([[2, 50]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_forget_chat_drops_its_ids_and_ranges_only() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D68",
        json!(["p2histd", "recent-del-forget-chat"]),
        json!([[false, false, true, true, true], true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_forgotten_ids_do_not_count_toward_capacity() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D69",
        json!(["p2histd", "recent-del-forgotten-capacity"]),
        json!([true, true, true, false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_deleted_transaction_forgets_chat_recent_deletions() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D70",
        json!(["p2histd", "recent-del-tx-forget"]),
        json!([[]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_edited_keeps_latest_edit_per_chat() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D71",
        json!(["p2histd", "recent-edit-latest"]),
        json!(["second", null, null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_edited_parts_recorded_apart_and_superseded_by_edit() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D72",
        json!(["p2histd", "recent-edit-parts"]),
        json!([["a", "poll", null, null, null], [null, null], "b", null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn recently_edited_transaction_records_and_returns_for_earlier_fetch() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D73",
        json!(["p2histd", "recent-edit-tx"]),
        json!(["edited", null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn secret_chat_read_by_id_alone_schedules_push_zero_max_date() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D74",
        json!(["p2histd", "secret-read-id-only"]),
        json!([null, "push", 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn secret_chat_read_by_full_index_schedules_push_message_date() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D75",
        json!(["p2histd", "secret-read-full-index"]),
        json!([null, "push", 1700000001]),
        json!([]),
    );
    check(rows);
}

#[test]
fn secret_chat_read_unknown_namespace_schedules_bare_push() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D76",
        json!(["p2histd", "secret-read-unknown-ns"]),
        json!([null, "push", 0, 1]),
        json!([]),
    );
    check(rows);
}

#[test]
fn secret_chat_mark_never_read_unread_schedules_push_zero_max_date() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D77",
        json!(["p2histd", "secret-read-mark-unread"]),
        json!([null, "push", 0]),
        json!([]),
    );
    check(rows);
}

#[test]
fn simple_dictionary_filtered_out_keeps_non_excluded() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D78",
        json!(["p2histd", "simple-dict-keeps-non-excluded"]),
        json!([true, 3, [2, 3, 4], ["b", "c", "d"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn simple_dictionary_filtered_out_removes_excluded_preserves_order() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D79",
        json!(["p2histd", "simple-dict-removes-preserves-order"]),
        json!([[1, 3, 5], ["a", "c", "e"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn simple_dictionary_filtered_out_returns_nil_when_no_match() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D80",
        json!(["p2histd", "simple-dict-no-match-nil"]),
        json!([true, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn space_newest_id_benchmark_workloads_correctness() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D81",
        json!(["p2histd", "bench-space-newest-id"]),
        json!([
            [[300, 300, 300], [300, 300, 300]],
            [[10, 10, 10], [10, 10, 10]],
            [[10, 10, 10], [10, 10, 10]],
            [[200, 200, 200], [200, 200, 200]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn thread_tag_hole_spaces_benchmark_workloads_correctness() {
    p2d_observe(
        "P2D82",
        json!(["p2histd", "bench-thread-tag-spaces"]),
        json!([true, true, [20, 0, 20]]),
        |reads| {
            assert_eq!(reads.len(), 3);
            let tags = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];
            for (observed, tag_start) in reads[..2].iter().zip([10_200, 10_000]) {
                let expected_tags: Vec<_> = tags
                    .iter()
                    .map(|tag| json!([tag, [[tag_start, tag_start + 50]]]))
                    .collect();
                let expected_topics: Vec<_> = [1, 15, 30]
                    .into_iter()
                    .map(|topic| json!([topic, [[10_000, 10_050]], expected_tags]))
                    .collect();
                assert_eq!(
                    observed,
                    &json!(expected_topics),
                    "holes for tag window {tag_start}"
                );
            }
            let stored: Vec<_> = (2..=21).collect();
            assert_eq!(
                reads[2],
                json!([stored, [], [[2, 21]]]),
                "in-order history and hole spaces"
            );
            json!([true, true, [stored.len(), 0, 20]])
        },
    );
}

#[test]
fn transaction_after_commit_order_disposed_and_before_result() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D83",
        json!(["p2histd", "tx-after-commit-order"]),
        json!([
            "body",
            "first action, transaction closed",
            "second action",
            "result",
            "next transaction"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn transaction_history_view_state_shows_no_hole() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P2D84",
        json!(["p2histd", "tx-view-state-no-hole"]),
        json!([true, 0]),
        json!([]),
    );
    check(rows);
}
