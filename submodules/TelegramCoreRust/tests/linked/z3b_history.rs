use serde_json::json;

#[test]
fn z3b_history_state_contracts() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"op": "accumulated_peers"}),
        json!({"op": "around_hole_empty"}),
        json!({"op": "forum_channel_state"}),
        json!({"op": "history_anchors"}),
        json!({"op": "foreign_feed_mark"}),
        json!({"op": "read_states_and_merge"}),
        json!({"op": "proved_writes"}),
        json!({"op": "reset_state_testing"}),
        json!({"op": "reindex_and_autosave_and_sticker"}),
        json!({"op": "difference_chain_log"}),
    ];
    let expected = vec![
        json!({"user": "MinU", "group": "FullGroup", "channel": "MinOverEmpty"}),
        json!(true),
        json!({"remaining": false, "media": 0}),
        json!({
            "fromDialogTopKept": 50,
            "fromDialogTopMirror": 50,
            "newStateKept": 60,
            "newStateMirror": 60,
            "initialFromState": 42,
            "storedHigherMirror": 42,
            "initialHoledAtTop": "none",
            "initialHoleBelowTop": 30
        }),
        json!({"before": false, "after": true}),
        json!({
            "openState": ["id", 1, 1, 1, 0, false],
            "nonIdServer": null,
            "keptPaidFull": true,
            "replacedFwdDate": 500,
            "replacedFwdSig": "sig",
            "killswitchNil": false
        }),
        json!({"guarded": "guarded", "stale": "stale", "topCount": 0, "resetCount": 0}),
        json!({"rootHoles": 0, "archiveHoles": 1}),
        json!({"autosaveZero": true, "sticker": "notFound"}),
        json!({
            "tooLongCount": 1,
            "tooLongGapPts": 40,
            "prefix": "getDifference chain from pts 10 ended without a difference: 1 request(s), 1 differenceTooLong (gaps 40 pts)",
            "hasSecondsSuffix": true
        }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3b_history", &inputs),
        expected
    );
}
