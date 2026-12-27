mod common;

use common::invoke;
use serde_json::json;

#[test]
fn premium_gift_cache_constructor_preserves_input_order_and_exact_amounts() {
    let input = json!({
        "op": "constructCache",
        "fields": { "t": [
            { "users": 2, "months": 3, "currency": "EUR", "amount": "9223372036854775807", "storeQuantity": 0 },
            { "users": 1, "months": 12, "currency": "USD", "amount": "45", "storeProductId": "annual" }
        ] }
    });
    let actual = invoke("billing", input);
    assert_eq!(
        actual,
        json!({
            "decoded": [
                { "users": 2, "months": 3, "currency": "EUR", "amount": "9223372036854775807", "storeProductId": null, "storeQuantity": 0 },
                { "users": 1, "months": 12, "currency": "USD", "amount": "45", "storeProductId": "annual", "storeQuantity": 1 }
            ],
            "encoded": { "t": [
                { "users": 2, "months": 3, "currency": "EUR", "amount": "9223372036854775807", "storeQuantity": 0 },
                { "users": 1, "months": 12, "currency": "USD", "amount": "45", "storeProductId": "annual", "storeQuantity": 1 }
            ] }
        })
    );
}

#[test]
fn premium_gift_api_default_quantity_keeps_a_present_empty_product() {
    let input = json!({
        "op": "api",
        "flags": 1,
        "fields": {
            "users": 7, "months": 18, "currency": "JPY",
            "amount": "9223372036854775806", "storeProductId": ""
        }
    });
    let actual = invoke("billing", input);
    assert_eq!(
        actual,
        json!({
            "decoded": { "users": 7, "months": 18, "currency": "JPY", "amount": "9223372036854775806", "storeProductId": "", "storeQuantity": 1 },
            "encoded": { "users": 7, "months": 18, "currency": "JPY", "amount": "9223372036854775806", "storeProductId": "", "storeQuantity": 1 }
        })
    );
}

#[test]
fn premium_gift_stored_zero_quantity_does_not_use_the_legacy_default() {
    let input = json!({
        "op": "stored",
        "fields": { "users": 1, "months": 2, "currency": "XTR", "amount": "-9007199254740993", "storeProductId": null, "storeQuantity": 0 }
    });
    let actual = invoke("billing", input);
    assert_eq!(
        actual,
        json!({
            "decoded": { "users": 1, "months": 2, "currency": "XTR", "amount": "-9007199254740993", "storeProductId": null, "storeQuantity": 0 },
            "encoded": { "users": 1, "months": 2, "currency": "XTR", "amount": "-9007199254740993", "storeQuantity": 0 }
        })
    );
}

#[test]
fn premium_gift_cache_preserves_option_order_and_discards_unknown_metadata() {
    let input = json!({
        "op": "cache",
        "fields": {
            "t": [
                { "users": 8, "months": 12, "currency": "EUR", "amount": "9007199254740997", "storeQuantity": null },
                { "users": 1, "months": 3, "currency": "USD", "amount": "41", "storeProductId": "gift.sku", "storeQuantity": 4 }
            ],
            "oldTimestamp": 70
        }
    });
    let actual = invoke("billing", input);
    assert_eq!(
        actual,
        json!({
            "decoded": [
                { "users": 8, "months": 12, "currency": "EUR", "amount": "9007199254740997", "storeProductId": null, "storeQuantity": 1 },
                { "users": 1, "months": 3, "currency": "USD", "amount": "41", "storeProductId": "gift.sku", "storeQuantity": 4 }
            ],
            "encoded": { "t": [
                { "users": 8, "months": 12, "currency": "EUR", "amount": "9007199254740997", "storeQuantity": 1 },
                { "users": 1, "months": 3, "currency": "USD", "amount": "41", "storeProductId": "gift.sku", "storeQuantity": 4 }
            ] }
        })
    );
}

#[test]
fn premium_gift_cache_reports_a_nested_required_field() {
    let input = json!({
        "op": "cache",
        "fields": { "t": [
            { "users": 3, "months": 1, "currency": "EUR", "amount": "4" },
            { "users": 1, "months": 2, "amount": "1" }
        ] }
    });
    let actual = invoke("billing", input);
    assert_eq!(
        actual,
        json!({ "error": "keyNotFound", "field": "currency" })
    );
}
