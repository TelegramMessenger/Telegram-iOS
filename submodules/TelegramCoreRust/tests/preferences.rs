mod common;

use common::invoke;
use serde_json::json;

#[test]
fn paid_privacy_keeps_the_exact_signed_whole_amount_on_disk() {
    let input = json!({
        "operation": "paidRoundTrip",
        "stars": "-9007199254740993",
        "nanos": 123456789
    });
    let actual = invoke("global-privacy", input);
    assert_eq!(
        actual,
        json!({
            "mode": "paidMessages",
            "stars": "-9007199254740993",
            "nanos": 0,
            "stored": {"t": 2, "stars": "-9007199254740993"}
        })
    );
}

#[test]
fn premium_privacy_decodes_with_an_unrelated_malformed_stars_field() {
    let input = json!({
        "operation": "privacy",
        "stored": {"t": 1, "stars": ["invalid"]}
    });
    let actual = invoke("global-privacy", input);
    assert_eq!(
        actual,
        json!({"mode": "requirePremium", "stored": {"t": 1}})
    );
}

#[test]
fn wire_gift_mask_keeps_supported_categories_and_drops_unknown_bit() {
    let input = json!({"operation": "giftWireFlags", "flags": 53});
    let actual = invoke("global-privacy", input);
    assert_eq!(actual, json!({"v": 21}));
}

#[test]
fn stored_gift_mask_round_trips_unknown_high_bit() {
    let input = json!({"operation": "giftStoredFlags", "stored": {"v": -2147483627}});
    let actual = invoke("global-privacy", input);
    assert_eq!(actual, json!({"v": -2147483627}));
}

#[test]
fn privacy_user_and_chat_exceptions_use_separate_namespaces() {
    let input = json!({
        "rules": ["allowContacts", {"allowUsers": ["45"]}, {"disallowChats": ["45"]}],
        "peers": {"user:45": 1, "group:45": 15, "channel:45": 150}
    });
    let actual = invoke("privacy", input);
    assert_eq!(
        actual,
        json!({
            "mode": "contacts",
            "enable": {"user:45": 1},
            "disable": {"group:45": 15, "channel:45": 150},
            "premium": false,
            "bots": false
        })
    );
}

#[test]
fn privacy_everyone_mode_keeps_original_denial_when_merging() {
    let input = json!({
        "rules": ["allowContacts", {"allowUsers": ["7"]}, {"disallowUsers": ["8"]}, "allowAll", "allowPremium"],
        "peers": {"user:7": 1, "user:8": 2},
        "addDisabled": {"user:8": 99, "group:12": 25}
    });
    let actual = invoke("privacy", input);
    assert_eq!(
        actual,
        json!({"mode": "everyone", "disable": {"user:8": 2, "group:12": 25}})
    );
}

#[test]
fn privacy_clearing_bot_grant_preserves_premium_and_peer_exceptions() {
    let input = json!({
        "rules": ["allowContacts", "allowBots", "allowPremium", {"allowUsers": ["5"]}, {"disallowUsers": ["5"]}],
        "peers": {"user:5": 4},
        "setBots": null
    });
    let actual = invoke("privacy", input);
    assert_eq!(
        actual,
        json!({
            "mode": "contacts",
            "enable": {"user:5": 4},
            "disable": {"user:5": 4},
            "premium": true,
            "bots": false
        })
    );
}

#[test]
fn explicit_privacy_peer_count_overrides_group_fallback() {
    let input = json!({
        "comparePeers": [
            {"id": "group:12", "groupCount": 21, "participantCount": 2147483647},
            {"id": "group:12", "groupCount": 21}
        ]
    });
    let actual = invoke("privacy", input);
    assert_eq!(
        actual,
        json!({"equal": false, "leftUserCount": 2147483647, "rightUserCount": 21})
    );
}

#[test]
fn stored_web_proxy_preserves_path_and_normalizes_port() {
    let input = json!({
        "operation": "server",
        "value": {
            "host": "MixedCase.invalid",
            "port": -1,
            "connection": {"_t": 3, "secret": "AA==", "path": "/api"}
        }
    });
    let actual = invoke("proxy-settings", input);
    assert_eq!(
        actual,
        json!({
            "encoded": {
                "host": "MixedCase.invalid",
                "port": 443,
                "connection": {"_t": 3, "secret": "AA==", "path": "/api"}
            },
            "webAddress": "MixedCase.invalid//api"
        })
    );
}

#[test]
fn disabled_proxy_persists_normalized_selection() {
    let input = json!({
        "operation": "settings",
        "value": {
            "enabled": 0,
            "useForCalls": -1,
            "servers": [],
            "activeServer": {"host": "selected.invalid", "connection": {"_t": 3, "secret": "AA==", "path": ""}}
        }
    });
    let actual = invoke("proxy-settings", input);
    assert_eq!(
        actual,
        json!({
            "encoded": {
                "enabled": 0,
                "useForCalls": 1,
                "servers": [],
                "activeServer": {"host": "selected.invalid", "port": 443, "connection": {"_t": 2, "secret": "AA=="}}
            },
            "effective": null
        })
    );
}

#[test]
fn proxy_update_treats_equivalent_web_encodings_as_unchanged() {
    let input = json!({
        "operation": "update",
        "initial": {
            "enabled": 1,
            "servers": [{"host": "same.invalid", "port": -1, "connection": {"_t": 3, "secret": "AA==", "path": ""}}]
        },
        "values": [{
            "enabled": -1,
            "servers": [{"host": "same.invalid", "port": 443, "connection": {"_t": 2, "secret": "AA=="}}]
        }]
    });
    let actual = invoke("proxy-settings", input);
    assert_eq!(
        actual,
        json!({
            "changes": [false],
            "writes": 1,
            "encoded": {
                "enabled": 1,
                "useForCalls": 0,
                "servers": [{"host": "same.invalid", "port": 443, "connection": {"_t": 2, "secret": "AA=="}}]
            }
        })
    );
}

#[test]
fn proxy_identity_distinguishes_empty_credentials_from_absent_credentials() {
    let input = json!({
        "operation": "distinct",
        "value": [
            {"host": "socks.invalid", "port": 1080, "connection": {"_t": 0}},
            {"host": "socks.invalid", "port": 1080, "username": ""},
            {"host": "socks.invalid", "port": 1080, "connection": {"_t": 0, "username": ""}}
        ]
    });
    let actual = invoke("proxy-settings", input);
    assert_eq!(actual, json!(2));
}

#[test]
fn app_log_accepts_event_at_both_age_and_byte_limits() {
    let input = json!({"operation": "accepts", "time": 0, "now": 86400, "bytes": 16384});
    let actual = invoke("app-log", input);
    assert_eq!(actual, json!(true));
}

#[test]
fn app_log_rejects_a_fractionally_expired_event() {
    let input = json!({"operation": "accepts", "time": -0.25, "now": 86400, "bytes": 16384});
    let actual = invoke("app-log", input);
    assert_eq!(actual, json!(false));
}

#[test]
fn app_log_flush_marker_keeps_an_explicit_empty_collection_id() {
    let input = json!({"operation": "stored", "stored": {"a": "", "c": {"r": 1}}});
    let actual = invoke("app-log", input);
    assert_eq!(
        actual,
        json!({"stored": {"a": "", "c": {"r": 1}}, "bytes": 20})
    );
}

#[test]
fn app_log_payload_size_includes_persisted_event_envelope() {
    let input = json!({"operation": "payloadSize", "length": 16302});
    let actual = invoke("app-log", input);
    assert_eq!(actual, json!({"bytes": 16383, "accepted": true}));
}
