use serde_json::{json, Value};

#[test]
fn engine_media_keeps_the_wrapped_object_its_id_and_equality_only_within_one_case() {
    super::require_linked_backend();
    let cases: [(&str, Value, bool); 21] = [
        ("image", json!([0, 1]), false),
        ("file", json!([5, 1]), false),
        ("geo", json!(null), false),
        ("contact", json!(null), false),
        ("action", json!(null), false),
        ("dice", json!(null), false),
        ("expiredContent", json!(null), false),
        ("game", json!([11, 1]), false),
        ("invoice", json!(null), false),
        ("poll", json!([14, 1]), false),
        ("unsupported", json!(null), true),
        ("webFile", json!(null), false),
        ("webpage", json!([6, 1]), false),
        ("story", json!(null), false),
        ("giveaway", json!(null), false),
        ("giveawayResults", json!(null), false),
        ("paidContent", json!(null), false),
        ("todo", json!(null), false),
        ("liveStream", json!(null), false),
        ("widget", json!(null), false),
        ("custom", json!([99, 1]), false),
    ];
    let kinds: Vec<_> = cases.iter().map(|x| x.0).collect();
    let expected: Vec<_> = cases
        .iter()
        .map(|(kind, id, equals_other)| json!([kind, id, true, true, equals_other]))
        .collect();
    let diagonal: Vec<_> = (0..cases.len()).map(|i| json!([i, i])).collect();
    assert_eq!(
        crate::common::batch("linked-msgmore_media", &[json!({"kinds": kinds})]),
        vec![json!({"cases": expected, "equalPairs": diagonal})]
    );
}
