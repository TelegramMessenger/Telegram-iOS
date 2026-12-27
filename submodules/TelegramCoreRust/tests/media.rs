mod common;

use common::invoke;
use serde_json::json;

#[test]
fn image_selection_skips_exact_width_and_keeps_first_progressive_image() {
    let input = json!({
        "target": [120, 70],
        "representations": [
            {"id": "exactWidth", "dimensions": [120, 150]},
            {"id": "largeFit", "dimensions": [180, 120], "progressiveSizes": [2, 3]},
            {"id": "smallFit", "dimensions": [141, 81], "progressiveSizes": [5, 9]},
            {"id": "tiny", "dimensions": [20, 20]}
        ]
    });
    let actual = invoke("image-representations", input);
    assert_eq!(
        actual,
        json!({
            "smallestImage": "tiny", "largestImage": "exactWidth", "largerThan": "smallFit",
            "progressive": "largeFit", "smallestVideo": "tiny"
        })
    );
}

#[test]
fn image_selection_falls_back_to_first_when_all_dimensions_are_incomparable() {
    let input = json!({
        "target": [160, 160],
        "representations": [
            {"id": "portrait", "dimensions": [30, 350]},
            {"id": "landscape", "dimensions": [350, 30]},
            {"id": "exactTarget", "dimensions": [160, 160]}
        ]
    });
    let actual = invoke("image-representations", input);
    assert_eq!(
        actual,
        json!({
            "smallestImage": "portrait", "largestImage": "portrait", "largerThan": "portrait",
            "progressive": null, "smallestVideo": "portrait"
        })
    );
}

#[test]
fn image_selection_retains_first_equal_size_but_accepts_later_progressive_image() {
    let input = json!({
        "target": [0, 0],
        "representations": [
            {"id": "first", "dimensions": [0, 1], "progressiveSizes": [9]},
            {"id": "onlyProgressive", "dimensions": [0, 1], "progressiveSizes": [0, 0]},
            {"id": "positiveWidth", "dimensions": [10, 20]}
        ]
    });
    let actual = invoke("image-representations", input);
    assert_eq!(
        actual,
        json!({
            "smallestImage": "first", "largestImage": "positiveWidth", "largerThan": "positiveWidth",
            "progressive": "onlyProgressive", "smallestVideo": "first"
        })
    );
}

#[test]
fn video_metadata_normalizes_signed_event_flags_independently_of_layout_flags() {
    let input = json!({"events": [
        {"kind": "layout", "pts": "9223372036854775806", "flags": -2147483648, "dataFlags": 11},
        {"kind": "pipCorner", "pts": "-7", "flags": -1, "dataFlags": 10}
    ]});
    let actual = invoke("video-metadata", input);
    assert_eq!(
        actual,
        json!({
            "decoded": [
                {"kind": "layout", "pts": "9223372036854775806", "instant": false, "swapped": true, "pip": true},
                {"kind": "pipCorner", "pts": "-7", "instant": true, "left": false, "bottom": true}
            ],
            "wireFlags": [{"event": 0, "data": 3}, {"event": 1, "data": 2}],
            "roundTrips": true
        })
    );
}

#[test]
fn video_metadata_uses_secondary_track_presence_to_set_outgoing_flag() {
    let input = json!({"events": [
        {"kind": "trackMap", "pts": "0", "flags": 0, "dataFlags": -1, "primary": [5, 4, 3, 2]},
        {"kind": "trackMap", "pts": "0", "flags": 1, "dataFlags": 8, "primary": [0, 1, 2, 3], "secondary": [-4, 5, 6, 7]}
    ]});
    let actual = invoke("video-metadata", input);
    assert_eq!(
        actual,
        json!({
            "decoded": [
                {"kind": "trackMap", "pts": "0", "instant": false, "primary": [5, 4, 3, 2], "secondary": null},
                {"kind": "trackMap", "pts": "0", "instant": true, "primary": [0, 1, 2, 3], "secondary": [-4, 5, 6, 7]}
            ],
            "wireFlags": [{"event": 0, "data": 0}, {"event": 1, "data": 1}],
            "roundTrips": true
        })
    );
}

#[test]
fn video_metadata_keeps_same_timestamp_shape_changes_in_input_order() {
    let input = json!({"events": [
        {"kind": "shape", "pts": "9007199254740995", "flags": 1, "shape": 3},
        {"kind": "pipMove", "pts": "-3", "flags": 0, "x": -2147483647, "y": 2147483646},
        {"kind": "shape", "pts": "9007199254740995", "flags": 0, "shape": 0}
    ]});
    let actual = invoke("video-metadata", input);
    assert_eq!(
        actual,
        json!({
            "decoded": [
                {"kind": "shape", "pts": "9007199254740995", "instant": true, "shape": 3},
                {"kind": "pipMove", "pts": "-3", "instant": false, "x": -2147483647, "y": 2147483646},
                {"kind": "shape", "pts": "9007199254740995", "instant": false, "shape": 0}
            ],
            "wireFlags": [{"event": 1, "data": null}, {"event": 0, "data": null}, {"event": 0, "data": null}],
            "roundTrips": true
        })
    );
}

#[test]
fn buffered_fetch_appends_bytes_by_arrival_until_upstream_completes() {
    let input = json!({"events": [
        {"kind": "data", "offset": "7", "bytes": [9, 0], "range": ["1", "2"], "complete": true},
        {"kind": "data", "offset": "0", "bytes": [255, 128], "range": ["0", "2"], "complete": false},
        {"kind": "size", "value": "9"},
        {"kind": "complete"}
    ]});
    let actual = invoke("buffered-fetch", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "file", "after": 4, "name": "data", "bytes": [9, 0, 255, 128]}, {"kind": "complete", "after": 4}],
            "allocated": ["data"]
        })
    );
}

#[test]
fn buffered_fetch_zero_size_discards_pending_bytes_before_upstream_finishes() {
    let input = json!({"events": [
        {"kind": "size", "value": "3"},
        {"kind": "data", "offset": "0", "bytes": [12, 13, 14], "range": ["0", "3"], "complete": false},
        {"kind": "size", "value": "0"},
        {"kind": "complete"}
    ]});
    let actual = invoke("buffered-fetch", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "file", "after": 3, "name": "file", "bytes": []}, {"kind": "complete", "after": 3}],
            "allocated": ["file"]
        })
    );
}

#[test]
fn buffered_fetch_forwards_existing_file_then_reports_upstream_error() {
    let input = json!({"events": [
        {"kind": "data", "offset": "0", "bytes": [99], "range": ["0", "1"], "complete": false},
        {"kind": "file", "bytes": [1, 16, 128]},
        {"kind": "error"}
    ]});
    let actual = invoke("buffered-fetch", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "file", "after": 2, "name": "upstream-2", "bytes": [1, 16, 128]}, {"kind": "error", "after": 3, "value": "generic"}],
            "allocated": []
        })
    );
}

#[test]
fn buffered_fetch_reports_file_reference_when_empty_completion_write_fails() {
    let input = json!({"blockWrites": ["data"], "events": [
        {"kind": "size", "value": "5"}, {"kind": "complete"}
    ]});
    let actual = invoke("buffered-fetch", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "file", "after": 2, "name": "data", "bytes": null}, {"kind": "complete", "after": 2}],
            "allocated": ["data"]
        })
    );
}

#[test]
fn storage_misc_counts_all_bytes_but_keeps_one_entry_for_a_shared_message() {
    let input = json!({"contentTypes": {
        "5": {"size": "8", "messages": {"shared": "4", "first": "4"}},
        "8": {"size": "4", "messages": {"shared": "4"}},
        "255": {"size": "7", "messages": {"last": "7"}},
        "6": {"size": "3", "messages": {"shared": "3"}}
    }});
    let actual = invoke("storage", input);
    assert_eq!(
        actual,
        json!({
            "misc": {"size": "19", "messages": {"shared": "4", "first": "4", "last": "7"}},
            "stickers": {"size": "3", "messages": {"shared": "3"}}
        })
    );
}

#[test]
fn storage_merges_wide_byte_counts_without_recalculating_from_messages() {
    let input = json!({"contentTypes": {
        "0": {"size": "9007199254740993", "messages": {"large": "9007199254740992"}},
        "8": {"size": "9", "messages": {}},
        "1": {"size": "0", "messages": {}}
    }});
    let actual = invoke("storage", input);
    assert_eq!(
        actual,
        json!({
            "misc": {"size": "9007199254741002", "messages": {"large": "9007199254740992"}},
            "photos": {"size": "0", "messages": {}}
        })
    );
}

#[test]
fn storage_preserves_unattributed_bytes_and_zero_byte_message_entries() {
    let input = json!({"contentTypes": {
        "2": {"size": "32", "messages": {}},
        "3": {"size": "0", "messages": {"shared": "0"}},
        "9": {"size": "7", "messages": {"shared": "7"}}
    }});
    let actual = invoke("storage", input);
    assert_eq!(
        actual,
        json!({
            "videos": {"size": "32", "messages": {}},
            "music": {"size": "0", "messages": {"shared": "0"}},
            "stories": {"size": "7", "messages": {"shared": "7"}}
        })
    );
}

#[test]
fn cloud_retry_keeps_media_timers_and_drops_paid_stars_and_removed_peer_timer() {
    let input = json!({
        "operation": "roundTrip", "secret": false, "peerTimeout": 0, "currentPeerTimeout": null,
        "attributes": [
            {"kind": "entities", "value": "caption"},
            {"kind": "autoremove", "timeout": 17, "countdown": 0},
            {"kind": "paidStars"},
            {"kind": "autoremove", "timeout": 2147483647, "countdown": 150}
        ]
    });
    let actual = invoke("timers", input);
    assert_eq!(
        actual,
        json!({
            "stored": [
                {"kind": "entities", "value": "caption"},
                {"kind": "autoclear", "timeout": 17, "countdown": null},
                {"kind": "paidStars"},
                {"kind": "autoclear", "timeout": 2147483647, "countdown": null},
                {"kind": "autoremove", "timeout": 0, "countdown": null}
            ],
            "resend": [
                {"kind": "entities", "value": "caption"},
                {"kind": "autoremove", "timeout": 17, "countdown": null},
                null,
                {"kind": "autoremove", "timeout": 2147483647, "countdown": null},
                null
            ],
            "requeued": [
                {"kind": "entities", "value": "caption"},
                {"kind": "autoclear", "timeout": 17, "countdown": null},
                {"kind": "autoclear", "timeout": 2147483647, "countdown": null}
            ]
        })
    );
}

#[test]
fn secret_retry_preserves_explicit_timers_and_suppresses_current_peer_timer() {
    let input = json!({
        "operation": "roundTrip", "secret": true, "peerTimeout": 15, "currentPeerTimeout": 99,
        "attributes": [
            {"kind": "autoremove", "timeout": 0, "countdown": 13},
            {"kind": "effect"},
            {"kind": "autoremove", "timeout": 8, "countdown": null}
        ]
    });
    let actual = invoke("timers", input);
    let expected_attributes = json!([
        {"kind": "autoremove", "timeout": 0, "countdown": 13},
        {"kind": "effect"},
        {"kind": "autoremove", "timeout": 8, "countdown": null}
    ]);
    assert_eq!(
        actual,
        json!({
            "stored": expected_attributes,
            "resend": expected_attributes,
            "requeued": expected_attributes
        })
    );
}

#[test]
fn outgoing_metadata_keeps_only_exact_layout_keys_in_attribute_order() {
    let input = json!({
        "operation": "outgoing", "secret": false, "peerTimeout": 0,
        "attributes": [
            {"kind": "derived", "data": {"dualRoundVideo": "", "summary": "discarded"}},
            {"kind": "derived", "data": {"dualRoundVideo ": "ignored"}},
            {"kind": "replyMarkup"},
            {"kind": "derived", "data": {"dualRoundVideo": "layout", "transcript": "discarded"}}
        ]
    });
    let actual = invoke("timers", input);
    assert_eq!(
        actual,
        json!([
            {"kind": "derived", "data": {"dualRoundVideo": ""}},
            {"kind": "replyMarkup"},
            {"kind": "derived", "data": {"dualRoundVideo": "layout"}},
            {"kind": "autoremove", "timeout": 0, "countdown": null}
        ])
    );
}
