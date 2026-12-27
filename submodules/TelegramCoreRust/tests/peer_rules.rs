mod common;

use common::invoke;
use serde_json::json;

#[test]
fn address_name_allows_clearing_when_empty_is_enabled() {
    let input = json!({"name": "", "canEmpty": true});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!(null));
}

#[test]
fn address_name_requires_four_characters_even_when_clearing_is_allowed() {
    let input = json!({"name": "A9B", "canEmpty": true});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("tooShort"));
}

#[test]
fn address_name_accepts_ascii_letter_then_internal_underscores_and_digit() {
    let input = json!({"name": "Z__0"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!(null));
}

#[test]
fn address_name_reports_short_trailing_underscore_as_too_short() {
    let input = json!({"name": "A1_"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("tooShort"));
}

#[test]
fn address_name_reports_trailing_underscore_at_minimum_length() {
    let input = json!({"name": "A12_"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("endsWithUnderscore"));
}

#[test]
fn address_name_reports_leading_digit_before_later_invalid_characters() {
    let input = json!({"name": "9é?"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("startsWithDigit"));
}

#[test]
fn address_name_reports_leading_underscore_before_length_failure() {
    let input = json!({"name": "_5"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("startsWithUnderscore"));
}

#[test]
fn address_name_reports_first_invalid_grapheme_before_trailing_underscore() {
    let input = json!({"name": "Go👩‍🚀_"});
    let actual = invoke("peer-rules", input);
    assert_eq!(actual, json!("invalidCharacters"));
}
