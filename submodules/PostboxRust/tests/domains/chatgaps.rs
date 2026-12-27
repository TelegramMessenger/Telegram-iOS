use super::*;

fn gap_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn chatgaps_chat_inclusion_moves_preserve_independent_fields() {
    gap_case(
        "chatgaps-move",
        vec![(
            json!(["chatgaps", ["move", 3, 4, 250]]),
            json!([null, null, [3, 4, null], [3, 4, 250], [0, null, 250]]),
        )],
    );
}

#[test]
fn chatgaps_associated_media_skip_missing_and_deduplicate() {
    gap_case(
        "chatgaps-media",
        vec![
            (
                json!(["chatgaps", ["media", [2, 3]]]),
                json!([[[], [], []]]),
            ),
            (json!(["chatgaps", ["store", [2, 3, 8, 10]]]), json!([])),
            (
                json!(["chatgaps", ["media", [2, 3]], ["media", [3, 9]]]),
                json!([
                    [[2, 3, 10], [2, 3, 10], [2, 3, 10]],
                    [[3, 10], [3, 10], [3, 10]]
                ]),
            ),
        ],
    );
}

#[test]
fn chatgaps_equality_accounts_for_metadata_and_kind() {
    gap_case(
        "chatgaps-equality",
        vec![
            (
                json!(["chatgaps", ["seed", 1, 0, false], ["seed", 2, 1, false]]),
                json!([]),
            ),
            (json!(["chatgaps", ["read", 1, 5]]), json!([])),
            (
                json!(["chatgaps", ["compare"]]),
                json!([[
                    [true, false, false, false, true, false],
                    [false, false],
                    [false, false, false, false, false, false],
                    [false, false, false]
                ]]),
            ),
        ],
    );
}

#[test]
fn chatgaps_archive_refresh_updates_account_preferences_and_latest_eight() {
    let mut seed = vec![json!("chatgaps"), json!(["account", "new", "ab"])];
    for n in 2..=10 {
        seed.push(json!(["seed", n, 1, n == 10, 90]));
    }
    let recent: Vec<_> = (3..=10).rev().map(|n| json!([n, n == 10])).collect();
    gap_case(
        "chatgaps-archive",
        vec![
            (
                json!(["chatgaps", ["account", "old", "01"], ["seed", 1, 1, false]]),
                json!([]),
            ),
            (
                json!(["chatgaps", ["hold"], ["snapshot"]]),
                json!([["old", "01", [[[1, false]]]]]),
            ),
            (Value::Array(seed), json!([])),
            (json!(["chatgaps", ["topic", 10, 4]]), json!([])),
            (
                json!(["chatgaps", ["snapshot"], ["refresh"], ["snapshot"]]),
                json!([["old", "01", [[[1, false]]]], true, ["new", "ab", [recent]]]),
            ),
        ],
    );
}

#[test]
fn chatgaps_forum_unread_filter_tracks_display_mode() {
    let filtered = json!(["chatgaps", ["filtered"]]);
    gap_case(
        "chatgaps-forum",
        vec![
            (json!(["chatgaps", ["seed", 7, 0, true]]), json!([])),
            (json!(["chatgaps", ["read", 7, 5]]), json!([])),
            (filtered.clone(), json!([[0, []]])),
            (json!(["chatgaps", ["topic", 7, 4]]), json!([])),
            (filtered.clone(), json!([[1, [[7, 1]]]])),
            (json!(["chatgaps", ["regular", 7, true]]), json!([])),
            (filtered.clone(), json!([[5, [[7, 5]]]])),
            (json!(["chatgaps", ["read", 7, 3]]), json!([])),
            (filtered.clone(), json!([[3, [[7, 3]]]])),
            (json!(["chatgaps", ["regular", 7, false]]), json!([])),
            (filtered.clone(), json!([[1, [[7, 1]]]])),
            (json!(["chatgaps", ["reindex"]]), json!([])),
            (filtered, json!([[1, [[7, 1]]]])),
        ],
    );
}

#[test]
fn chatgaps_filtered_windows_resort_global_pins_and_keep_folder_order() {
    let mut seed = vec![json!("pages"), json!("tx")];
    for peer in 1..=6 {
        seed.push(json!(["seed", peer, 1, peer * 100, 0]));
    }
    let pins = json!([2, 6, 3, 1, 5, 4]);
    let mut steps = vec![
        (Value::Array(seed), json!([])),
        (json!(["chats", "tx", ["pin", 0, pins]]), json!([])),
    ];
    for folder in [false, true] {
        let folder_pins = if folder { pins.clone() } else { json!([]) };
        let rows: Vec<_> = if folder {
            pins.as_array()
                .unwrap()
                .iter()
                .enumerate()
                .rev()
                .map(|(pin, peer)| json!([peer, 1, peer.as_i64().unwrap() * 100, pin]))
                .collect()
        } else {
            (1..=6)
                .map(|peer| json!([peer, 1, peer * 100, -1]))
                .collect()
        };
        steps.push((
            json!(["pages", "watch", 0, null, 3, [], [], folder_pins]),
            json!([[null, &rows[..2], rows[2]]]),
        ));
        steps.push((
            json!(["pages", "watch", 0, "tail", 3, [], [], folder_pins]),
            json!([[rows[3], &rows[4..], null]]),
        ));
    }
    steps.push((json!(["pages", "stop"]), json!([])));
    gap_case("chatgaps-pins", steps);
}

#[test]
fn chatgaps_lower_anchor_tracks_hole_with_newer_rows() {
    gap_case(
        "chatgaps-lower-hole",
        vec![
            (
                json!([
                    "pages",
                    "tx",
                    ["seed", 1, 1, 100, 0],
                    ["seed", 2, 1, 200, 0]
                ]),
                json!([]),
            ),
            (json!(["folders", "tx", ["hole", 0, 150]]), json!([])),
            (
                json!(["pages", "watch", 0, null, 6]),
                json!([[null, [["hole", 150], [2, 1, 200, -1]], null]]),
            ),
            (json!(["replaychats", "holes"]), json!([[0, 150]])),
            (json!(["pages", "stop"]), json!([])),
            (json!(["replaychats", "holes"]), json!([])),
        ],
    );
}
