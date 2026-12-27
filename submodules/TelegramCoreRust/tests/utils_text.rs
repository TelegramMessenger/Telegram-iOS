mod common;

use common::invoke;
use serde_json::json;

#[test]
fn platform_components_match_whole_tokens_between_ascii_dashes() {
    let input = json!({
        "platform": "win",
        "rules": [["darwin", "sensitive"], ["linux--win-", "policy"], ["win–macos", "policy"]]
    });
    let actual = invoke("utils-text", input);
    assert_eq!(
        actual,
        json!({"matches": [false, true, false], "sensitive": false})
    );
}

#[test]
fn platform_and_sensitive_reason_must_match_on_the_same_rule() {
    let input = json!({
        "platform": "linux",
        "rules": [["all", "copyright"], ["web", "sensitive"], ["linux", "Sensitive"]]
    });
    let actual = invoke("utils-text", input);
    assert_eq!(
        actual,
        json!({"matches": [true, false, true], "sensitive": false})
    );
}

#[test]
fn all_in_a_platform_list_matches_even_an_unknown_client() {
    let input = json!({
        "platform": "newclient",
        "rules": [["small", "policy"], ["desktop-all-mobile", "sensitive"]]
    });
    let actual = invoke("utils-text", input);
    assert_eq!(actual, json!({"matches": [false, true], "sensitive": true}));
}

#[test]
fn additional_platforms_extend_matching_without_splitting_configuration_entries() {
    let input = json!({
        "platform": "macos",
        "additional": ["web", "mobile-tablet"],
        "rules": [["tablet", "policy"], ["mobile-tablet", "policy"], ["mobile-web", "sensitive"]]
    });
    let actual = invoke("utils-text", input);
    assert_eq!(
        actual,
        json!({"matches": [false, false, true], "sensitive": true})
    );
}

#[test]
fn ignoring_a_reason_does_not_hide_the_sensitive_marker() {
    let input = json!({
        "platform": "linux",
        "ignore": ["sensitive"],
        "rules": [["linux", "sensitive"]]
    });
    let actual = invoke("utils-text", input);
    assert_eq!(actual, json!({"matches": [true], "sensitive": true}));
}
