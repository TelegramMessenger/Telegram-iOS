mod common;

use common::invoke;
use serde_json::json;

#[test]
fn invoice_maps_independent_flags_and_forwards_exact_ordered_prices() {
    let input = json!({
        "flags": 3989,
        "currency": "EUR",
        "prices": [
            { "label": "Plan", "amount": "9007199254740995" },
            { "label": "Discount", "amount": "-9007199254740993" },
            { "label": "Plan", "amount": "0" }
        ],
        "maxTipAmount": "120",
        "suggestedTipAmounts": ["90", "30", "90"],
        "termsUrl": "https://example.test/subscription",
        "subscriptionPeriod": 2_592_000
    });
    let actual = invoke("invoice", input);
    assert_eq!(
        actual,
        json!({
            "isTest": true,
            "requestedFields": 74,
            "currency": "EUR",
            "prices": [
                { "label": "Plan", "amount": "9007199254740995" },
                { "label": "Discount", "amount": "-9007199254740993" },
                { "label": "Plan", "amount": "0" }
            ],
            "tip": { "max": "120", "suggested": ["90", "30", "90"] },
            "termsInfo": { "termsUrl": "https://example.test/subscription", "isRecurrent": true },
            "subscriptionPeriod": 2_592_000
        })
    );
}

#[test]
fn invoice_keeps_empty_terms_but_suppresses_a_partial_tip() {
    let input = json!({
        "flags": 1280,
        "currency": "USD",
        "prices": [],
        "maxTipAmount": "9223372036854775807",
        "termsUrl": ""
    });
    let actual = invoke("invoice", input);
    assert_eq!(
        actual,
        json!({
            "isTest": false,
            "requestedFields": 0,
            "currency": "USD",
            "prices": [],
            "tip": null,
            "termsInfo": { "termsUrl": "", "isRecurrent": false },
            "subscriptionPeriod": null
        })
    );
}

#[test]
fn invoice_preserves_a_zero_tip_and_zero_subscription_period() {
    let input = json!({
        "flags": 2304,
        "currency": "XTR",
        "prices": [{ "label": "Trial", "amount": "0" }],
        "maxTipAmount": "0",
        "suggestedTipAmounts": [],
        "subscriptionPeriod": 0
    });
    let actual = invoke("invoice", input);
    assert_eq!(
        actual,
        json!({
            "isTest": false,
            "requestedFields": 0,
            "currency": "XTR",
            "prices": [{ "label": "Trial", "amount": "0" }],
            "tip": { "max": "0", "suggested": [] },
            "termsInfo": null,
            "subscriptionPeriod": 0
        })
    );
}

#[test]
fn stars_carries_nanos_into_the_largest_whole_amount() {
    let input = json!({
        "op": "add",
        "lhs": { "value": "9223372036854775806", "nanos": 999_999_998 },
        "rhs": { "value": "0", "nanos": 2 }
    });
    let actual = invoke("stars", input);
    assert_eq!(
        actual,
        json!({ "value": "9223372036854775807", "nanos": 0 })
    );
}

#[test]
fn stars_negative_rhs_fraction_takes_the_subtraction_path() {
    let input = json!({
        "op": "add",
        "lhs": { "value": "9", "nanos": 10 },
        "rhs": { "value": "4", "nanos": -15 }
    });
    let actual = invoke("stars", input);
    assert_eq!(actual, json!({ "value": "4", "nanos": 999_999_995 }));
}

#[test]
fn stars_formats_an_exact_negative_halfway_fraction() {
    let input = json!({
        "op": "format",
        "amount": { "value": "-1", "nanos": 875_000_000 }
    });
    let actual = invoke("stars", input);
    assert_eq!(
        actual,
        json!({
            "description": "-0.12",
            "stringValue": "-0.12",
            "totalValueBits": "13817043656772681728"
        })
    );
}

#[test]
fn stars_flatbuffer_calls_preserve_field_widths_and_builder_offsets() {
    let input = json!({
        "op": "flatBuffers",
        "fields": { "value": "9007199254740995", "nanos": 2_147_483_647 },
        "startOffset": 34,
        "endOffset": 56
    });
    let actual = invoke("stars", input);
    assert_eq!(
        actual,
        json!({
            "decoded": { "value": "9007199254740995", "nanos": 2_147_483_647 },
            "calls": [
                { "kind": "start", "offset": 34 },
                { "kind": "addInt64", "field": "value", "value": "9007199254740995" },
                { "kind": "addInt32", "field": "nanos", "value": 2_147_483_647 },
                { "kind": "end", "start": 34 }
            ],
            "offset": 56
        })
    );
}

#[test]
fn gram_transfer_matches_the_same_receipt_bytes_across_prefixes() {
    let input = json!({
        "transactionId": "7:AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        "media": [
            { "kind": "otherAction" },
            { "kind": "transfer", "transactionId": "14:AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" }
        ]
    });
    let actual = invoke("gram-transfer", input);
    assert_eq!(actual, json!(true));
}

#[test]
fn gram_transfer_wrong_server_id_rejects_a_matching_transaction_id() {
    let input = json!({
        "messageId": 12,
        "pending": { "serverMessageId": 13, "transactionId": "receipt" },
        "media": [{ "kind": "transfer", "transactionId": "receipt" }]
    });
    let actual = invoke("gram-transfer", input);
    assert_eq!(actual, json!(false));
}

#[test]
fn gram_transfer_acceptance_replaces_preparation_deadline_and_preserves_previous_message() {
    let input = json!({
        "operation": "accept",
        "value": { "operationId": "invoice-receipt", "expiresAt": 800, "previousMessageId": 34 },
        "msgHash": "receipt-hash",
        "receivedAt": 700
    });
    let actual = invoke("gram-transfer", input);
    assert_eq!(
        actual,
        json!({
            "value": {
                "operationId": "invoice-receipt",
                "expiresAt": 790,
                "previousMessageId": 34,
                "msgHash": "receipt-hash"
            },
            "sameInstance": false
        })
    );
}

#[test]
fn gram_transfer_codec_writes_missing_optionals_as_explicit_nil() {
    let input = json!({
        "operation": "codec",
        "fields": [{ "p": -2_147_483_648 }, { "sid": 14 }, { "ct": "trace" }]
    });
    let actual = invoke("gram-transfer", input);
    assert_eq!(
        actual,
        json!({
            "decoded": {
                "operationId": "",
                "expiresAt": 0,
                "previousMessageId": -2_147_483_648,
                "chainTraceId": "trace",
                "serverMessageId": 14,
                "resolvedMessageId": "trace"
            },
            "encoded": [
                { "sid": 14 }, { "ct": "trace" }, { "o": "" }, { "e": 0 },
                { "p": -2_147_483_648 }, { "h": null }, { "t": null }
            ]
        })
    );
}
