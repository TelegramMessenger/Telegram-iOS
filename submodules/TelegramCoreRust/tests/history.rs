mod common;
use common::invoke;
use serde_json::json;

#[test]
fn legacy_indices_start_after_the_full_main_count() {
    let input = json!({
        "op": "merge", "hold": true, "focus": ["42", 7, 80],
        "main": {"peer": "41", "positions": [[7, 120, 2]], "count": 8, "leading": true},
        "legacy": {"peer": "42", "positions": [[7, 80, 1]], "count": 4, "leading": true}
    });
    let actual = invoke("sparse-list", input);
    assert_eq!(
        actual,
        json!({
            "items": [[2, "placeholder", "41", 7, 120], [9, "placeholder", "42", 7, 80]],
            "count": 12, "loading": false, "held": null
        })
    );
}

#[test]
fn provisional_main_count_holds_legacy_focus_even_with_matching_local_id() {
    let input = json!({
        "op": "merge", "hold": true, "focus": ["42", 7, 80],
        "main": {"peer": "41", "top": [["41", 7]]},
        "legacy": {"peer": "42", "positions": [[7, 80, 1]], "count": 4, "leading": true}
    });
    let actual = invoke("sparse-list", input);
    assert_eq!(
        actual,
        json!({
            "items": [], "count": 0, "loading": true, "held": ["42", 7, 80]
        })
    );
}

#[test]
fn changing_the_legacy_peer_drops_focus_on_the_previous_peer() {
    let input = json!({"op": "change", "current": "42", "updated": "43", "focus": ["42", 7, 80]});
    let actual = invoke("sparse-list", input);
    assert_eq!(actual, json!([true, null]));
}

#[test]
fn calendar_replaces_a_repeated_day_per_peer_before_merging_peers() {
    let input = json!({
        "main": "41", "peers": ["41", "42"], "steps": [
            {"peers": ["41", "42"], "pages": [
                {"peer": "41", "next": 8, "bounds": [110, 10], "days": [[1, 120, 6]]},
                {"peer": "42", "next": 3, "bounds": [80, 4], "days": [[1, 100, 2]]}
            ]},
            {"peers": ["41", "42"], "pages": [
                {"peer": "41", "next": null, "days": [[1, 110, 4]]}
            ]}
        ]
    });
    let actual = invoke("sparse-calendar", input);
    assert_eq!(
        actual,
        json!({
            "loaded": true, "more": true, "min": 80, "days": [[1, 100, 6]],
            "cursors": [["41", null], ["42", 3]], "requests": [["42", 3]]
        })
    );
}

#[test]
fn calendar_removes_both_timestamp_endpoints_without_changing_server_bounds() {
    let input = json!({
        "main": "41", "peers": ["41"], "steps": [
            {"peers": ["41"], "pages": [{
                "peer": "41", "next": null, "bounds": [10, 6],
                "days": [[1, 10, 1], [2, 20, 2], [3, 30, 3]]
            }]},
            {"remove": [10, 20]}
        ]
    });
    let actual = invoke("sparse-calendar", input);
    assert_eq!(
        actual,
        json!({
            "loaded": true, "more": false, "min": 10, "days": [[3, 30, 3]],
            "cursors": [["41", null]], "requests": []
        })
    );
}

#[test]
fn removing_the_only_open_calendar_peer_ends_paging() {
    let input = json!({
        "main": "41", "peers": ["41"], "steps": [
            {"peers": ["41", "42"], "pages": [{"peer": "41", "next": null}, {"peer": "42", "next": 9}]},
            {"peers": ["41"], "pages": []}
        ]
    });
    let actual = invoke("sparse-calendar", input);
    assert_eq!(
        actual,
        json!({
            "loaded": true, "more": false, "min": null, "days": [],
            "cursors": [["41", null], ["42", null]], "requests": []
        })
    );
}

#[test]
fn combined_sequence_includes_the_last_int32_value() {
    let input =
        json!({"seqStart": 2147483645, "seq": 2147483647, "local": 2147483644, "afterHole": false});
    let actual = invoke("sequence", input);
    assert_eq!(
        actual,
        json!({"end": 2147483647, "count": 3, "classification": "apply"})
    );
}

#[test]
fn partially_applied_sequence_requires_gap_recovery() {
    let input = json!({"seqStart": 18, "seq": 21, "local": 18, "afterHole": false});
    let actual = invoke("sequence", input);
    assert_eq!(
        actual,
        json!({"end": 21, "count": 4, "classification": "gap"})
    );
}

#[test]
fn earlier_hole_blocks_an_otherwise_contiguous_update() {
    let input = json!({"end": 23, "count": 2, "local": 21, "afterHole": true});
    let actual = invoke("sequence", input);
    assert_eq!(
        actual,
        json!({"end": 23, "count": 2, "classification": "gap"})
    );
}

#[test]
fn duplicate_sequence_stays_applied_after_a_hole() {
    let input = json!({"end": 21, "count": 4, "local": 21, "afterHole": true});
    let actual = invoke("sequence", input);
    assert_eq!(
        actual,
        json!({"end": 21, "count": 4, "classification": "alreadyApplied"})
    );
}

#[test]
fn main_poll_sends_the_stored_date_and_allows_advancement() {
    let input = json!({"policy": "mainApp", "storedDate": 1700000123});
    let actual = invoke("policy", input);
    assert_eq!(
        actual,
        json!({
            "requestDate": 1700000123, "replayPolicy": "verified",
            "verifiesTransaction": true, "keepsStoredDate": false
        })
    );
}

#[test]
fn notification_poll_requests_the_latest_date_and_preserves_local_date() {
    let input = json!({"policy": "notificationExtension", "storedDate": 1700000123});
    let actual = invoke("policy", input);
    assert_eq!(
        actual,
        json!({
            "requestDate": 2147483647, "replayPolicy": "verifiedKeepingStoredDate",
            "verifiesTransaction": true, "keepsStoredDate": true
        })
    );
}

#[test]
fn channel_reset_has_no_poll_date_or_transaction_verification() {
    let input = json!({"policy": "unverifiedChannelReset"});
    let actual = invoke("policy", input);
    assert_eq!(
        actual,
        json!({
            "replayPolicy": "unverifiedChannelReset", "verifiesTransaction": false, "keepsStoredDate": false
        })
    );
}

#[test]
fn feed_read_position_breaks_date_ties_by_peer_before_message_id() {
    let input = json!({
        "op": "read", "current": {"date": 600, "peer": "54", "id": 100},
        "candidate": {"date": 600, "peer": "55", "id": 1}
    });
    let actual = invoke("feed", input);
    assert_eq!(actual, json!({"date": 600, "peer": "55", "id": 1}));
}

#[test]
fn feed_read_position_rejects_an_older_message_in_the_same_second() {
    let input = json!({
        "op": "read", "current": {"date": 600, "peer": "54", "id": 100},
        "candidate": {"date": 600, "peer": "54", "id": 99}
    });
    let actual = invoke("feed", input);
    assert_eq!(actual, json!(null));
}

#[test]
fn noncontiguous_album_member_credits_the_opened_recommendation() {
    let input = json!({
        "op": "visit", "peer": "54", "album": [91, 94, 99], "rank": 7,
        "recommendation": "9007199254740993", "readPeer": "54", "readId": 94
    });
    let actual = invoke("feed", input);
    assert_eq!(
        actual,
        json!({
            "role": "opened", "source": 91, "rank": 7, "recommendation": "9007199254740993"
        })
    );
}

#[test]
fn a_message_between_album_ids_is_a_neighbour() {
    let input = json!({
        "op": "visit", "peer": "54", "album": [91, 94, 99], "rank": 7,
        "recommendation": "9007199254740993", "readPeer": "54", "readId": 95
    });
    let actual = invoke("feed", input);
    assert_eq!(
        actual,
        json!({
            "role": "neighbour", "source": 91, "rank": 7, "recommendation": "9007199254740993"
        })
    );
}
