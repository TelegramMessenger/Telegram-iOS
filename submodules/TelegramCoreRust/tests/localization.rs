mod common;

use common::invoke;
use serde_json::json;

#[test]
fn country_list_round_trip_preserves_dial_strings_and_explicit_empty_name() {
    let input = json!({"record": {
        "c": [
            {"c": "PL", "n": "Poland", "ln": "", "h": false,
             "cc": [{"c": "48", "pfx": ["0022", "02", "0022"], "ptrn": ["XX-XXX", "XXX-XX"]}]},
            {"c": "FR", "n": "France", "ln": null, "h": true, "cc": []}
        ],
        "h": -57
    }});

    let actual = invoke("localization", input);

    assert_eq!(
        actual,
        json!({
            "accepted": true, "roundTrip": true, "encoded": {
                "c": [
                    {"c": "PL", "n": "Poland", "ln": "", "h": false,
                     "cc": [{"c": "48", "pfx": ["0022", "02", "0022"], "ptrn": ["XX-XXX", "XXX-XX"]}]},
                    {"c": "FR", "n": "France", "h": true, "cc": []}
                ],
                "h": -57
            }
        })
    );
}

#[test]
fn country_list_rejects_numeric_prefix_inside_otherwise_valid_record() {
    let input = json!({"record": {
        "c": [
            {"c": "CA", "n": "Canada", "h": false,
             "cc": [{"c": "1", "pfx": ["613", 416], "ptrn": ["XXX XXXX"]}]}
        ],
        "h": 9
    }});

    let actual = invoke("localization", input);

    assert_eq!(actual, json!({"accepted": false}));
}

#[test]
fn country_list_equality_is_sensitive_to_dial_code_order() {
    let input = json!({
        "op": "compare",
        "left": {"c": [{"c": "DO", "n": "Dominican Republic", "h": false, "cc": [
            {"c": "1", "pfx": ["809"], "ptrn": []}, {"c": "1", "pfx": ["829"], "ptrn": []}
        ]}], "h": 3},
        "right": {"c": [{"c": "DO", "n": "Dominican Republic", "h": false, "cc": [
            {"c": "1", "pfx": ["829"], "ptrn": []}, {"c": "1", "pfx": ["809"], "ptrn": []}
        ]}], "h": 3}
    });

    let actual = invoke("localization", input);

    assert_eq!(actual, json!({"equal": false}));
}

#[test]
fn country_list_equality_preserves_cache_hash_even_with_identical_countries() {
    let input = json!({
        "op": "compare",
        "left": {"c": [{"c": "DE", "n": "Germany", "h": false, "cc": []}], "h": i32::MIN},
        "right": {"c": [{"c": "DE", "n": "Germany", "h": false, "cc": []}], "h": i32::MAX}
    });

    let actual = invoke("localization", input);

    assert_eq!(actual, json!({"equal": false}));
}

#[test]
fn public_constructors_encode_country_list_with_nested_calling_codes() {
    let input = json!({
        "op": "construct", "cacheHash": 58,
        "countries": [{
            "id": "IS", "name": "Iceland", "localizedName": "Ísland", "hidden": false,
            "codes": [{"code": "354", "prefixes": ["05", "07"], "patterns": ["XXX XXXX", "XX XX"]}]
        }]
    });

    let actual = invoke("localization", input);

    assert_eq!(
        actual,
        json!({
            "accepted": true, "roundTrip": true,
            "encoded": {"h": 58, "c": [{
                "c": "IS", "n": "Iceland", "ln": "Ísland", "h": false,
                "cc": [{"c": "354", "pfx": ["05", "07"], "ptrn": ["XXX XXXX", "XX XX"]}]
            }]}
        })
    );
}
