mod common;

use common::invoke;
use serde_json::json;

#[test]
fn normalized_contact_value_preserves_local_punctuation() {
    let input =
        json!({"rawNumbers": ["020 7946 0123", "020-7946-0123", "020 7946 0123", "+442079460123"]});
    let actual = invoke("contacts", input);
    assert_eq!(
        actual,
        json!({
            "rawValues": ["020 7946 0123", "020-7946-0123", "020 7946 0123", "+442079460123"],
            "distinct": 3
        })
    );
}

#[test]
fn contact_equality_checks_display_and_normalized_numbers_separately() {
    let input = json!({
        "contact": {
            "id": "card-42", "firstName": "Kai", "lastName": "Lin",
            "numbers": [{"label": "work", "plain": "020 7946 0123", "normalized": "+442079460123"}]
        },
        "changes": [
            {},
            {"numbers": [{"label": "work", "plain": "(020) 7946 0123", "normalized": "+442079460123"}]},
            {"numbers": [{"label": "work", "plain": "020 7946 0123", "normalized": "+442079460124"}]}
        ]
    });
    let actual = invoke("contacts", input);
    assert_eq!(actual, json!([true, false, false]));
}

#[test]
fn contacts_with_identical_names_and_phone_numbers_keep_distinct_card_ids() {
    let input = json!({
        "contact": {
            "id": "card-a", "firstName": "Sara", "lastName": "Ali",
            "numbers": [{"label": "mobile", "plain": "555-0103", "normalized": "+12025550103"}]
        },
        "changes": [{"id": "card-b"}, {"firstName": "Sari"}, {"lastName": "Lee"}, {}]
    });
    let actual = invoke("contacts", input);
    assert_eq!(actual, json!([false, false, false, true]));
}

#[test]
fn phone_labels_remain_part_of_equality_for_extension_numbers() {
    let input = json!({
        "labeledPairs": [
            [{"label": "work", "number": "555-0112 x7"}, {"label": "fax", "number": "555-0112 x7"}],
            [{"label": "work", "number": "555-0112 x7"}, {"label": "work", "number": "555-0112 x8"}],
            [{"label": "work", "number": "555-0112 x7"}, {"label": "work", "number": "555-0112 x7"}]
        ]
    });
    let actual = invoke("contacts", input);
    assert_eq!(actual, json!([false, false, true]));
}
