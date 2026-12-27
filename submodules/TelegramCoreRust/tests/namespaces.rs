mod common;
use common::{batch, invoke};
use serde_json::json;

#[test]
fn ephemeral_local_is_regular_but_anchored_is_not() {
    let input = json!({"op":"messages"});
    let result = invoke("namespaces", input);
    assert_eq!(
        result,
        json!([
            [3, 4],
            [5, 6],
            [7, 8],
            [9, 10],
            [3, 4, 5, 6, 8, 9, 10],
            [1, 2, 4, 6, 7, 10, 8]
        ])
    );
}

#[test]
fn transcription_cache_shares_the_first_application_collection_id() {
    let input = json!({"op":"cache"});
    let result = invoke("namespaces", input);
    assert_eq!(result, json!([63, 64, 64]));
}

#[test]
fn signed_offsets_preserve_the_application_key_boundaries() {
    let inputs = [-128, -64, 0, 63].map(|raw| json!({"op":"offsets","raw":raw}));
    let result = batch("namespaces", &inputs);
    assert_eq!(
        result,
        [
            json!([-64, 872, 872, 872]),
            json!([0, 936, 936, 936]),
            json!([64, 1000, 1000, 1000]),
            json!([127, 1063, 1063, 1063])
        ]
    );
}

#[test]
fn bot_biometrics_extracts_only_the_expected_key_prefix_and_width() {
    let prefix = invoke("namespaces", json!({"op":"prefix"}));
    let result = invoke("namespaces", json!({"op":"peer","id":"8589934609"}));
    assert_eq!(prefix, json!([4, 39, true]));
    assert_eq!(
        result,
        json!([
            [12, 39, "8589934609", "8589934609"],
            [12, 42, "8589934609", null],
            [12, 45, "8589934609", null],
            [12, 56, "8589934609", null]
        ])
    );
}

#[test]
fn missing_and_zero_thread_share_a_key_but_large_threads_remain_distinct() {
    let inputs = [
        json!({"op":"thread"}),
        json!({"op":"thread","id":"0"}),
        json!({"op":"thread","id":"9007199254740993"}),
    ];
    let result = batch("namespaces", &inputs);
    assert_eq!(
        result,
        [
            json!([12, 34, "0"]),
            json!([12, 34, "0"]),
            json!([12, 34, "9007199254740993"])
        ]
    );
}
