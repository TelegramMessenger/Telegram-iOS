mod common;

use common::invoke;
use serde_json::json;

#[test]
fn missing_code_type_defaults_to_phone_and_preserves_text() {
    let input = json!({
        "operation": "code",
        "fields": {"c": "٠٠١ 42", "ignored": "legacy"}
    });
    let actual = invoke("auth", input);
    assert_eq!(
        actual,
        json!({"kind": "phoneCode", "value": "٠٠١ 42", "encoded": {"t": 0, "c": "٠٠١ 42"}})
    );
}

#[test]
fn apple_verification_preserves_the_token_exactly() {
    let input = json!({"operation": "code", "fields": {"t": 2, "c": "fixture.00_-token"}});
    let actual = invoke("auth", input);
    assert_eq!(
        actual,
        json!({
            "kind": "appleToken",
            "value": "fixture.00_-token",
            "encoded": {"t": 2, "c": "fixture.00_-token"}
        })
    );
}

#[test]
fn sim_requirement_reads_bit_one_of_negative_flags() {
    let input = json!({"operation": "simCheckRequired", "flags": -2147483645_i32});
    let actual = invoke("auth", input);
    assert_eq!(actual, json!({"required": true}));
}

#[test]
fn required_sim_notice_calls_provider_once_and_writes_its_entry() {
    let input = json!({
        "operation": "simCheckNotice",
        "required": true,
        "notice": {"key": "signup.sim", "value": "awaiting-verification"}
    });
    let actual = invoke("auth", input);
    assert_eq!(
        actual,
        json!({"calls": 1, "entries": [{"key": "signup.sim", "value": "awaiting-verification"}]})
    );
}

#[test]
fn reset_wait_uses_truncated_clock_and_preserves_contact_preference() {
    let input = json!({
        "now": 75.75,
        "error": "2FA_CONFIRM_WAIT_+0009",
        "state": {
            "kind": "password", "testing": false, "dc": 5, "hint": "hint",
            "number": "+12025550141", "code": "00451", "suggestReset": false, "sync": true
        }
    });
    let actual = invoke("account-reset", input);
    assert_eq!(
        actual,
        json!({
            "result": "success", "requests": [{"flags": 0, "reason": "", "password": null}],
            "transactions": 1, "writes": 1,
            "state": {
                "kind": "waiting", "testing": false, "dc": 5,
                "number": "+12025550141", "until": 84, "sync": true
            }
        })
    );
}

#[test]
fn reset_wait_with_trailing_space_preserves_the_previous_deadline() {
    let waiting = json!({
        "kind": "waiting", "testing": true, "dc": 6,
        "number": "+12025550146", "until": 805, "sync": false
    });
    let input = json!({"now": 1000, "error": "2FA_CONFIRM_WAIT_60 ", "state": waiting.clone()});
    let actual = invoke("account-reset", input);
    assert_eq!(
        actual,
        json!({
            "result": "generic", "requests": [{"flags": 0, "reason": "", "password": null}],
            "transactions": 0, "writes": 0, "state": waiting
        })
    );
}

#[test]
fn successful_reset_reply_clears_waiting_state_even_with_false_payload() {
    let input = json!({
        "now": 500,
        "success": false,
        "state": {"kind": "waiting", "testing": true, "dc": 7, "number": "+12025550147", "until": 600, "sync": true}
    });
    let actual = invoke("account-reset", input);
    assert_eq!(
        actual,
        json!({
            "result": "success", "requests": [{"flags": 0, "reason": "", "password": null}],
            "transactions": 1, "writes": 1, "state": {"kind": "empty", "testing": true, "dc": 7}
        })
    );
}

#[test]
fn login_datacenter_key_preserves_large_id_and_empty_bytes() {
    let input = json!({
        "operation": "makeDatacenterKey", "id": 6, "keyId": "9007199254740997", "key": ""
    });
    let actual = invoke("login-keys", input);
    assert_eq!(
        actual,
        json!({"id": "6", "keyId": "9007199254740997", "key": ""})
    );
}

#[test]
fn login_key_seal_callback_receives_only_the_secret_fields() {
    let backup = r#"{
        "masterDatacenterId":5,"peerId":9007199254740995,"masterDatacenterKeyId":-17,
        "masterDatacenterKey":"AQI=","additionalDatacenterKeys":[]
    }"#;
    let input = json!({"operation": "encode", "cipher": "ready", "backup": backup});
    let actual = invoke("login-keys", input);
    assert_eq!(
        actual,
        json!({
            "nested": {"masterDatacenterId": "5", "peerId": "9007199254740995", "masterDatacenterKeyId": "-17", "sealedSecrets": "8A0="},
            "sealInputs": [{"masterDatacenterKey": "AQI=", "additionalDatacenterKeys": []}]
        })
    );
}

#[test]
fn sealed_backup_retains_identity_when_opened_data_has_no_secret_fields() {
    let nested = r#"{"masterDatacenterId":6,"peerId":55,"masterDatacenterKeyId":-12,"sealedSecrets":"8A0="}"#;
    let input = json!({"operation": "decode", "cipher": "open", "nested": nested, "secrets": "{}"});
    let actual = invoke("login-keys", input);
    assert_eq!(
        actual,
        json!({
            "form": "sealed",
            "identity": {"masterDatacenterId": "6", "peerId": "55", "masterDatacenterKeyId": "-12"},
            "data": null, "openInputs": ["8A0="], "sealCalls": 0, "preserved": true
        })
    );
}

#[test]
fn distinct_unreadable_login_backups_compare_by_decoded_content() {
    let input = json!({
        "operation": "compare", "cipher": "noCipher", "left": "truncated backup", "right": "{}"
    });
    let actual = invoke("login-keys", input);
    assert_eq!(
        actual,
        json!({"equal": true, "leftSealed": false, "rightSealed": false})
    );
}

#[test]
fn session_ignores_unknown_wire_bits_and_preserves_signed_hash() {
    let input = json!({"hash": "-9223372036854775807", "wireFlags": -2147483581_i32});
    let actual = invoke("account-session", input);
    assert_eq!(
        actual,
        json!({"hash": "-9223372036854775807", "isCurrent": false, "flags": 90})
    );
}

#[test]
fn current_session_updates_call_and_secret_chat_permissions_independently() {
    let input = json!({
        "hash": "0", "wireFlags": 82,
        "updates": [
            {"incomingCalls": true}, {"secretChats": false},
            {"secretChats": false}, {"incomingCalls": false}
        ]
    });
    let actual = invoke("account-session", input);
    assert_eq!(
        actual,
        json!({"hash": "0", "isCurrent": true, "flags": 66, "steps": [90, 82, 82, 66]})
    );
}

#[test]
fn session_equality_uses_normalized_permissions_and_metadata() {
    let input = json!({
        "hash": "0", "wireFlags": 0, "region": "Central",
        "comparisons": [{"wireFlags": 33}, {"hash": "1"}, {"region": "East"}, {"wireFlags": 8}]
    });
    let actual = invoke("account-session", input);
    assert_eq!(actual, json!([true, false, false, false]));
}
