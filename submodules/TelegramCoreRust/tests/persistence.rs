mod common;

use common::invoke;
use serde_json::json;

#[test]
fn legacy_channel_id_widens_and_narrow_access_hash_defaults() {
    let input = json!({"fields": {"_r": 2, "i": -2147483647, "h": 31}});

    let actual = invoke("reference", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {"kind": "channel", "id": "-2147483647", "accessHash": "0"},
            "encoded": [{"_r": 2}, {"i": "-2147483647"}, {"h": "0"}]
        })
    );
}

#[test]
fn group_retains_wide_id_and_omits_unrelated_access_hash() {
    let input = json!({"fields": {"_r": 1, "i": "9007199254740995", "h": "17"}});

    let actual = invoke("reference", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {"kind": "group", "id": "9007199254740995"},
            "encoded": [{"_r": 1}, {"i": "9007199254740995"}]
        })
    );
}

#[test]
fn legacy_and_canonical_channel_references_deduplicate() {
    let input = json!({
        "op": "equality",
        "left": {"_r": 2, "i": -42, "h": 17},
        "right": {"_r": 2, "i": "-42", "h": "0"}
    });

    let actual = invoke("reference", input);

    assert_eq!(actual, json!({"equal": true, "setCount": 1}));
}

#[test]
fn remove_chat_normalizes_flags_and_preserves_independent_message_peer() {
    let input = json!({"fields": {
        "p": "9007199254741009", "r": -2, "deleteGloballyIfPossible": 2,
        "m.p": "4294967297", "m.n": 3, "m.i": 0
    }});

    let actual = invoke("removechat", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {
                "peerId": "9007199254741009", "reportChatSpam": true,
                "deleteGloballyIfPossible": true,
                "topMessageId": {"peerId": "4294967297", "namespace": 3, "id": 0}
            },
            "encoded": [
                {"p": "9007199254741009"}, {"r": 1}, {"deleteGloballyIfPossible": 1},
                {"m.p": "4294967297"}, {"m.n": 3}, {"m.i": 0}
            ]
        })
    );
}

#[test]
fn remove_chat_nil_namespace_clears_all_three_message_fields() {
    let input = json!({"fields": {
        "p": "68", "r": "-1", "deleteGloballyIfPossible": 5,
        "m.p": "69", "m.n": null, "m.i": 10
    }});

    let actual = invoke("removechat", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {
                "peerId": "68", "reportChatSpam": false,
                "deleteGloballyIfPossible": true, "topMessageId": null
            },
            "encoded": [
                {"p": "68"}, {"r": 0}, {"deleteGloballyIfPossible": 1},
                {"m.p": null}, {"m.n": null}, {"m.i": null}
            ]
        })
    );
}

#[test]
fn remove_chat_round_trip_keeps_both_flags_and_maximum_message_id() {
    let input = json!({"values": {
        "peerId": "71", "reportChatSpam": true, "deleteGloballyIfPossible": true,
        "topMessageId": {"peerId": "72", "namespace": 0, "id": 2147483647}
    }});

    let actual = invoke("removechat", input);

    let expected_operation = json!({
        "peerId": "71", "reportChatSpam": true, "deleteGloballyIfPossible": true,
        "topMessageId": {"peerId": "72", "namespace": 0, "id": 2147483647}
    });
    assert_eq!(
        actual,
        json!({
            "constructed": expected_operation.clone(),
            "decoded": expected_operation,
            "encoded": [
                {"p": "71"}, {"r": 1}, {"deleteGloballyIfPossible": 1},
                {"m.p": "72"}, {"m.n": 0}, {"m.i": 2147483647}
            ]
        })
    );
}

#[test]
fn giveaway_premium_months_take_precedence_and_keep_winner_order() {
    let input = json!({"fields": {
        "flg": 5, "msgp": "8589934657", "msgi": 15, "chn": 1,
        "wnr": ["24", "28", "24"], "wnc": 4, "unc": 1,
        "mts": 2147483647, "str": "9223372036854775807", "unt": 100,
        "des": {"string": "2026 🎁"}
    }});

    let actual = invoke("giveaway", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {
                "flags": 5, "refunded": true, "onlyNewSubscribers": false,
                "launch": {"peerId": "8589934657", "namespace": 0, "id": 15},
                "additionalChannelsCount": 1, "winnersPeerIds": ["24", "28", "24"],
                "winnersCount": 4, "unclaimedCount": 1,
                "prize": {"kind": "premium", "months": 2147483647},
                "untilDate": 100, "description": "2026 🎁"
            },
            "encoded": [
                {"flg": 5}, {"msgp": "8589934657"}, {"msgi": 15}, {"chn": 1},
                {"wnr": ["24", "28", "24"]}, {"wnc": 4}, {"unc": 1},
                {"mts": 2147483647}, {"unt": 100}, {"des": {"string": "2026 🎁"}}
            ]
        })
    );
}

#[test]
fn giveaway_uses_stars_when_months_have_the_wrong_type() {
    let input = json!({"fields": {
        "msgi": -2147483648, "wnr": null, "mts": "0", "str": "9007199254740995",
        "unt": -1, "des": {"string": ""}
    }});

    let actual = invoke("giveaway", input);

    assert_eq!(
        actual,
        json!({
            "decoded": {
                "flags": 0, "refunded": false, "onlyNewSubscribers": false,
                "launch": {"peerId": "0", "namespace": 0, "id": -2147483648},
                "additionalChannelsCount": 0, "winnersPeerIds": [],
                "winnersCount": 0, "unclaimedCount": 0,
                "prize": {"kind": "stars", "amount": "9007199254740995"},
                "untilDate": -1, "description": ""
            },
            "encoded": [
                {"flg": 0}, {"msgp": "0"}, {"msgi": -2147483648}, {"chn": 0},
                {"wnr": []}, {"wnc": 0}, {"unc": 0}, {"str": "9007199254740995"},
                {"unt": -1}, {"des": {"string": ""}}
            ]
        })
    );
}

#[test]
fn giveaway_numeric_description_requires_a_postbox_string_field() {
    let input = json!({
        "op": "compare",
        "left": {"des": {"string": "0"}},
        "right": {"des": "0"}
    });

    let actual = invoke("giveaway", input);

    assert_eq!(
        actual,
        json!({"equal": false, "mediaEqual": false, "semanticEqual": false})
    );
}

#[test]
fn giveaway_stars_round_trip_restores_cloud_namespace() {
    let input = json!({
        "op": "namespaceRoundTrip", "namespace": 1,
        "fields": {"msgp": "76", "msgi": 10, "str": "23"}
    });

    let actual = invoke("giveaway", input);

    assert_eq!(
        actual,
        json!({
            "originalNamespace": 1, "decodedNamespace": 0, "equal": false,
            "encoded": [
                {"flg": 0}, {"msgp": "76"}, {"msgi": 10}, {"chn": 0}, {"wnr": []},
                {"wnc": 0}, {"unc": 0}, {"str": "23"}, {"unt": 0}, {"des": null}
            ]
        })
    );
}

#[test]
fn json_dictionary_literal_keeps_value_when_nested_replacement_is_unsupported() {
    let input = json!({
        "operation": "dictionaryLiteral",
        "entries": [
            {"key": "settings", "value": {"mode": "original"}},
            {"key": "settings", "value": {"options": [null, {"fixtureType": "unsupported"}]}},
            {"key": "present", "value": null}
        ]
    });

    let actual = invoke("json", input);

    assert_eq!(
        actual,
        json!({"accepted": true, "value": {"settings": {"mode": "original"}, "present": null}})
    );
}

#[test]
fn json_codec_replaces_unknown_nested_tag_with_null() {
    let input = json!({
        "operation": "codec",
        "tagged": {"r": 4, "v": [
            {"r": 2, "v": "kept"}, {"r": -2147483648, "v": ["ignored"]},
            {"r": 3, "v": false}, {"r": 1, "v": 0.125}
        ]}
    });

    let actual = invoke("json", input);

    assert_eq!(
        actual,
        json!({"accepted": true, "value": ["kept", null, false, 0.125], "tag": 4, "roundTrip": true})
    );
}

#[test]
fn json_data_preserves_utf8_and_escaped_nul() {
    let bytes = r#"{"line":"\u0000雪","nested":[null,"☃"]}"#.as_bytes();
    let input = json!({"operation": "data", "bytes": bytes});

    let actual = invoke("json", input);

    assert_eq!(
        actual,
        json!({"accepted": true, "value": {"line": "\0雪", "nested": [null, "☃"]}})
    );
}

#[test]
fn foundation_data_decoding_bridges_nested_booleans_to_integers() {
    let bytes = r#"{"line":"\u0000雪","nested":[null,false,true]}"#.as_bytes();
    let input = json!({"operation":"data","bytes":bytes});
    let actual = invoke("json", input);
    assert_eq!(
        actual,
        json!({"accepted":true,"value":{"line":"\0雪","nested":[null,0,1]}})
    );
}
