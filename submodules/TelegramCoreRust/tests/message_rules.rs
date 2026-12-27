mod common;

use common::{batch, invoke};
use serde_json::json;

#[test]
fn every_query_word_must_match_but_order_and_repetition_do_not_matter() {
    let inputs = [
        "morning jade",
        "jade jade",
        "morning jasper",
        "jade evening",
    ]
    .map(|query| json!({"text": "Jade arrived this morning", "query": query}));
    assert_eq!(
        batch("message-rules", &inputs),
        [json!(true), json!(true), json!(false), json!(false)]
    );
}

#[test]
fn prefix_difference_must_be_strictly_below_thirty_seven_percent() {
    let word = "a".repeat(100);
    let inputs = [62, 63, 64, 100].map(|n| json!({"text": word, "query": &word[..n]}));
    assert_eq!(
        batch("message-rules", &inputs),
        [json!(false), json!(false), json!(true), json!(true)]
    );
}

#[test]
fn a_suffix_or_a_longer_query_uses_only_the_shared_start() {
    let inputs = [
        "station",
        "stations",
        "stationary",
        "stationmaster",
        "tation",
    ]
    .map(|query| json!({"text": "station", "query": query}));
    assert_eq!(
        batch("message-rules", &inputs),
        [
            json!(true),
            json!(true),
            json!(true),
            json!(false),
            json!(false)
        ]
    );
}

#[test]
fn query_markers_and_apostrophes_split_search_terms() {
    let input = json!({"text": "We're meeting Maya", "query": "@MAYA, #meeting we're"});
    assert_eq!(invoke("message-rules", input), json!(true));
    let empty = json!({"text": "Maya", "query": "@ # !"});
    assert_eq!(invoke("message-rules", empty), json!(false));
}

#[test]
fn unicode_prefixes_count_characters_instead_of_bytes() {
    let inputs = [
        json!({"text": "Кофе готов", "query": "КОФ"}),
        json!({"text": "ééab", "query": "éé"}),
        json!({"text": "café", "query": "cafe\u{301}"}),
        json!({"text": "Кофе готов", "query": "офе"}),
    ];
    assert_eq!(
        batch("message-rules", &inputs),
        [json!(true), json!(false), json!(true), json!(false)]
    );
}
