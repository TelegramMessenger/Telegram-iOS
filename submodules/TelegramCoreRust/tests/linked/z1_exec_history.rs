use serde_json::{json, Value};

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_exec_history", &[input])
        .pop()
        .unwrap()
}

#[test]
fn history_helpers_cover_custom_tag_descriptions_live_location_invalidation_and_static_guard_refusals(
) {
    let observed = run(json!({
        "kind": "helpers",
        "channel": [2, 901]
    }));
    let channel_packed: u64 = ((2_i64 << 32) | 901_i64) as u64;
    assert_eq!(
        observed,
        json!({
            "customSparseAround": true,
            "aroundDesc": format!("peer {channel_packed} thread - space 7 around 50 count 20"),
            "rangeDesc": format!("peer {channel_packed} thread 99 space 1 10...30 count 25"),
            "liveInvalidated": false,
            "outside": true,
            "above": true,
            "unconfirmed": true
        })
    );
}

#[test]
fn history_commit_paths_cover_missing_box_static_refusals_stale_swift_and_lean_writes_and_too_old()
{
    let observed = run(json!({
        "kind": "commits",
        "channel": [2, 902]
    }));
    assert_eq!(
        observed,
        json!({
            "remainingHoles": [[1, 9], [19, 30]]
        })
    );
}
