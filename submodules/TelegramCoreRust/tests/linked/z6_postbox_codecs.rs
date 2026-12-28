use serde_json::{json, Value};

const SUITE: &str = "linked-z6_postbox_codecs";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

#[test]
fn new_session_reviews_skips_unreadable_entries() {
    let out = call(json!({"op": "newSessionReviewsSkipsInvalid"}));
    assert_eq!(
        out,
        json!({
            "reviews": [{
                "id": 55,
                "device": "Mac",
                "location": "Dubai",
                "timestamp": 1700000000
            }]
        })
    );
}

#[test]
fn allocate_sim_bind_seq_uses_max_of_saved_and_fresh_last_seq() {
    let saved_higher = call(json!({
        "op": "allocateSimBindSeqMaxOfSavedAndFresh",
        "savedLastSeq": 5000,
        "freshLastSeq": 3000,
        "nowMs": 1000
    }));
    assert_eq!(
        saved_higher,
        json!({"allocated": 5001, "persistedLastSeq": 5001})
    );
    let fresh_higher = call(json!({
        "op": "allocateSimBindSeqMaxOfSavedAndFresh",
        "savedLastSeq": 3000,
        "freshLastSeq": 7000,
        "nowMs": 1000
    }));
    assert_eq!(
        fresh_higher,
        json!({"allocated": 7001, "persistedLastSeq": 7001})
    );
}
