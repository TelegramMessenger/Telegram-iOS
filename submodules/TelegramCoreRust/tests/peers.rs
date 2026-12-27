mod common;

use common::invoke;
use serde_json::json;

#[test]
fn folder_membership_edit_keeps_secret_pin_with_same_numeric_id() {
    let input = json!({
        "peers": ["0:42", "1:11"],
        "pinned": ["0:42"],
        "operations": [
            {"kind": "addPinnedPeer", "peer": "3:42"},
            {"kind": "setPeers", "peers": ["1:11"]}
        ]
    });
    let actual = invoke("chat-list-filter-include-peers", input);
    assert_eq!(
        actual,
        json!({
            "peers": ["1:11"],
            "pinned": ["3:42"],
            "steps": [
                {"return": true, "peers": ["0:42", "1:11"], "pinned": ["3:42", "0:42"]},
                {"return": null, "peers": ["1:11"], "pinned": ["3:42"]}
            ]
        })
    );
}

#[test]
fn folder_pin_reorder_compares_membership_sets_and_leaves_explicit_peers_alone() {
    let input = json!({
        "initializer": "raw",
        "peers": ["2:9", "0:8", "2:9", "1:7"],
        "pinned": ["0:8", "0:8"],
        "operations": [
            {"kind": "reorderPinnedPeers", "peers": ["0:8", "2:9"]},
            {"kind": "reorderPinnedPeers", "peers": ["0:8"]}
        ]
    });
    let actual = invoke("chat-list-filter-include-peers", input);
    assert_eq!(
        actual,
        json!({
            "peers": ["0:8", "0:8", "2:9", "2:9", "1:7"],
            "pinned": ["0:8"],
            "steps": [
                {"return": null, "peers": ["0:8", "0:8", "2:9", "2:9", "1:7"], "pinned": ["0:8", "0:8"]},
                {"return": null, "peers": ["0:8", "0:8", "2:9", "2:9", "1:7"], "pinned": ["0:8"]}
            ]
        })
    );
}

#[test]
fn folder_pin_of_new_member_prepends_both_arrays_and_unpin_retains_member() {
    let input = json!({
        "peers": ["0:19", "2:20"],
        "pinned": ["2:20"],
        "operations": [
            {"kind": "addPinnedPeer", "peer": "0:19"},
            {"kind": "addPinnedPeer", "peer": "1:21"},
            {"kind": "removePinnedPeer", "peer": "0:19"}
        ]
    });
    let actual = invoke("chat-list-filter-include-peers", input);
    assert_eq!(
        actual,
        json!({
            "peers": ["1:21", "0:19", "2:20"],
            "pinned": ["1:21", "2:20"],
            "steps": [
                {"return": true, "peers": ["0:19", "2:20"], "pinned": ["0:19", "2:20"]},
                {"return": true, "peers": ["1:21", "0:19", "2:20"], "pinned": ["1:21", "0:19", "2:20"]},
                {"return": null, "peers": ["1:21", "0:19", "2:20"], "pinned": ["1:21", "2:20"]}
            ]
        })
    );
}

#[test]
fn folder_merge_preserves_concurrent_edits_and_deletions_on_both_sides() {
    let input = json!({
        "operation": "mergeOntoCurrent",
        "current": [{"id": 3, "title": "Local edit"}, {"id": 2, "title": "Removed remotely"}],
        "read": [{"id": 2, "title": "Removed remotely"}, {"id": 3, "title": "Before"}, {"id": 4, "title": "Removed locally"}],
        "merged": [{"id": 4, "title": "Still remote"}, {"id": 3, "title": "Remote edit"}, {"id": 5, "title": "New remote"}]
    });
    let actual = invoke("chat-list-filter-sync", input);
    assert_eq!(
        actual,
        json!([
            {"id": 3, "title": "Local edit"},
            {"id": 5, "title": "New remote"}
        ])
    );
}

#[test]
fn acknowledged_folder_reorder_keeps_failed_deletions_in_relative_order() {
    let input = json!({
        "operation": "knownToServer",
        "remote": [{"id": 8, "title": "Keep eight"}, {"id": 3, "title": "Old three"}, {"id": 6, "title": "Keep six"}, {"id": 2, "title": "Old two"}],
        "merged": [{"id": 5, "title": "New five"}, {"id": 2, "title": "New two"}, {"id": 3, "title": "New three"}],
        "deletions": [8, 6],
        "deleted": [],
        "updates": [2, 3, 5],
        "updated": [3, 5],
        "reordered": true
    });
    let actual = invoke("chat-list-filter-sync", input);
    assert_eq!(
        actual,
        json!([
            {"id": 5, "title": "New five"},
            {"id": 2, "title": "Old two"},
            {"id": 3, "title": "New three"},
            {"id": 8, "title": "Keep eight"},
            {"id": 6, "title": "Keep six"}
        ])
    );
}

#[test]
fn folder_refresh_restores_local_secret_pins_and_exclusions_independently() {
    let input = json!({
        "operation": "graftLocalPeers",
        "remote": {"id": 2, "title": "Server name", "peers": ["2:7"], "pinned": ["2:7", "3:12"], "excluded": ["0:22"], "excludeRead": true},
        "local": {"id": 2, "title": "Local name", "peers": ["0:5"], "pinned": ["0:5", "3:7", "3:8"], "excluded": ["3:9", "0:99", "3:-10"]}
    });
    let actual = invoke("chat-list-filter-sync", input);
    assert_eq!(
        actual,
        json!({
            "id": 2,
            "title": "Server name",
            "peers": ["2:7"],
            "pinned": ["2:7", "3:7", "3:8"],
            "excluded": ["3:9", "0:22", "3:-10"],
            "excludeRead": true
        })
    );
}

#[test]
fn folder_membership_edits_remove_all_exclusions_and_unpin_excluded_secret_peer() {
    let input = json!({
        "operation": "editMembership",
        "folder": {"id": 9, "pinned": ["3:12"], "excluded": ["0:20", "0:21", "0:20"]},
        "edits": [{"kind": "include", "peer": "0:20"}, {"kind": "exclude", "peer": "3:12"}]
    });
    let actual = invoke("chat-list-filter-sync", input);
    assert_eq!(
        actual,
        json!([
            {"changed": true, "folder": {"id": 9, "peers": ["0:20"], "pinned": ["3:12"], "excluded": ["0:21"]}},
            {"changed": true, "folder": {"id": 9, "peers": ["0:20"], "excluded": ["0:21", "3:12"]}}
        ])
    );
}

#[test]
fn root_pin_uses_separate_secret_quota_and_syncs_previous_order() {
    let input = json!({
        "limits": {"dialogs_pinned_limit_default": 2},
        "root": ["0:3", "3:4"],
        "peer": "3:22"
    });
    let actual = invoke("pinned-chats", input);
    assert_eq!(
        actual,
        json!({
            "result": {"kind": "done"},
            "root": ["3:22", "0:3", "3:4"],
            "archive": [],
            "folders": [],
            "pinEffects": [
                {"kind": "sync", "group": "root", "pins": ["0:3", "3:4"]},
                {"kind": "write", "group": "root", "pins": ["3:22", "0:3", "3:4"]}
            ]
        })
    );
}

#[test]
fn root_unpin_removes_expanded_community_even_above_zero_limit() {
    let input = json!({
        "limits": {"dialogs_pinned_limit_default": 0},
        "root": ["2:8", "2:9", "2:10"],
        "peer": "2:8",
        "communities": [{"peer": "2:8", "collapsed": false}]
    });
    let actual = invoke("pinned-chats", input);
    assert_eq!(
        actual,
        json!({
            "result": {"kind": "done"},
            "root": ["2:9", "2:10"],
            "archive": [],
            "folders": [],
            "pinEffects": [
                {"kind": "sync", "group": "root", "pins": ["2:8", "2:9", "2:10"]},
                {"kind": "write", "group": "root", "pins": ["2:9", "2:10"]}
            ]
        })
    );
}

#[test]
fn over_capacity_folder_rejects_pin_of_existing_explicit_member() {
    let input = json!({
        "limits": {"dialog_filters_chats_limit_default": 1},
        "folder": 7,
        "folders": [{"id": 7, "peers": ["0:18", "1:27"], "pinned": ["1:27"]}],
        "peer": "0:18"
    });
    let actual = invoke("pinned-chats", input);
    assert_eq!(
        actual,
        json!({
            "result": {"kind": "limitExceeded", "count": 2, "limit": 1},
            "root": [],
            "archive": [],
            "folders": [{"id": 7, "peers": ["0:18", "1:27"], "pinned": ["1:27"]}],
            "pinEffects": []
        })
    );
}

#[test]
fn archive_reorder_writes_new_order_before_sync_and_keeps_root_pins() {
    let input = json!({
        "operation": "reorder",
        "group": "archive",
        "root": ["2:8"],
        "archive": ["0:2", "1:3"],
        "order": ["1:3", "0:2"]
    });
    let actual = invoke("pinned-chats", input);
    assert_eq!(
        actual,
        json!({
            "result": true,
            "root": ["2:8"],
            "archive": ["1:3", "0:2"],
            "folders": [],
            "pinEffects": [
                {"kind": "write", "group": "archive", "pins": ["1:3", "0:2"]},
                {"kind": "sync", "group": "archive", "pins": ["1:3", "0:2"]}
            ]
        })
    );
}

#[test]
fn admin_privacy_refusal_reports_missing_forbidden_peer_payload() {
    let input = json!({"errorDescription": "USER_PRIVACY_RESTRICTED"});
    let actual = invoke("admin-errors", input);
    assert_eq!(
        actual,
        json!({"kind": "addMemberError", "cause": "restricted", "hasForbiddenPeer": false})
    );
}

#[test]
fn admin_ban_requirement_reports_kicked_member() {
    let input = json!({"errorDescription": "CHAT_ADMIN_BAN_REQUIRED"});
    let actual = invoke("admin-errors", input);
    assert_eq!(actual, json!({"kind": "addMemberError", "cause": "kicked"}));
}

#[test]
fn admin_invite_requirement_reports_missing_invite_rights() {
    let input = json!({"errorDescription": "CHAT_ADMIN_INVITE_REQUIRED"});
    let actual = invoke("admin-errors", input);
    assert_eq!(actual, json!({"kind": "notMemberCannotInvite"}));
}

#[test]
fn admin_error_classifier_requires_exact_rpc_name() {
    let input = json!({"errorDescription": "CHAT_ADMIN_INVITE_REQUIRED\n"});
    let actual = invoke("admin-errors", input);
    assert_eq!(actual, json!({"kind": "generic"}));
}

#[test]
fn username_lookup_honors_negative_cache_at_inclusive_age_boundary() {
    let input = json!({
        "name": "@Mira",
        "ageLimit": 5,
        "cache": [{"name": "Mira", "peer": null, "timestamp": 199995}]
    });
    let actual = invoke("resolve-peer-by-name", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "result", "peer": null}],
            "requests": [],
            "cacheReads": ["Mira"],
            "cacheWrites": [],
            "cache": [{"name": "Mira", "peer": null, "timestamp": 199995}],
            "peerUpdates": []
        })
    );
}

#[test]
fn username_lookup_with_empty_referrer_attempts_rpc_and_preserves_cache_on_failure() {
    let input = json!({
        "name": "@Mira",
        "referrer": "",
        "cache": [{"name": "Mira", "peer": "101", "timestamp": 200000}]
    });
    let actual = invoke("resolve-peer-by-name", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "progress"}, {"kind": "result", "peer": null}],
            "requests": [{"flags": 1, "username": "Mira", "referer": ""}],
            "cacheReads": ["Mira"],
            "cacheWrites": [],
            "cache": [{"name": "Mira", "peer": "101", "timestamp": 200000}],
            "peerUpdates": []
        })
    );
}

#[test]
fn username_lookup_strips_one_at_sign_and_updates_only_that_cache_key() {
    let input = json!({
        "name": "@@Delta",
        "ageLimit": 10,
        "cache": [
            {"name": "@Delta", "peer": "104", "timestamp": 199989},
            {"name": "Delta", "peer": "204", "timestamp": 200000}
        ],
        "rpc": {"peer": "9007199254740993", "chats": ["902"], "users": ["9007199254740993"]}
    });
    let actual = invoke("resolve-peer-by-name", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "progress"}, {"kind": "result", "peer": "9007199254740993"}],
            "requests": [{"flags": 0, "username": "@Delta", "referer": null}],
            "cacheReads": ["@Delta"],
            "cacheWrites": ["@Delta"],
            "cache": [
                {"name": "@Delta", "peer": "9007199254740993", "timestamp": 200000},
                {"name": "Delta", "peer": "204", "timestamp": 200000}
            ],
            "peerUpdates": [["902", "9007199254740993"]]
        })
    );
}

#[test]
fn username_lookup_caches_missing_rpc_target_without_committing_other_peers() {
    let input = json!({
        "name": "Mira",
        "cache": [{"name": "Mira", "peer": "101", "timestamp": 200001}],
        "rpc": {"peer": "104", "chats": ["102"], "users": ["103"]}
    });
    let actual = invoke("resolve-peer-by-name", input);
    assert_eq!(
        actual,
        json!({
            "events": [{"kind": "progress"}, {"kind": "result", "peer": null}],
            "requests": [{"flags": 0, "username": "Mira", "referer": null}],
            "cacheReads": ["Mira"],
            "cacheWrites": ["Mira"],
            "cache": [{"name": "Mira", "peer": null, "timestamp": 200000}],
            "peerUpdates": []
        })
    );
}
