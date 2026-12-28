use crate::common::batch;
use serde_json::json;

#[test]
fn partial_ids_are_skipped_and_shared_preload_holes_are_kept_once() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"kind": "fill", "peer": 200, "texts": ["partial", "numbered"]}),
        json!({"kind": "validation", "peer": 200, "texts": ["partial", "answer", "found partial", "found"]}),
        json!({"kind": "preload", "channel": 400, "group": 302, "releaseFirst": false}),
        json!({"kind": "preload", "channel": 400, "group": 302, "releaseFirst": true}),
    ];
    let outputs = batch("linked-r2_history", &inputs);
    assert_eq!(
        outputs[0],
        json!({"filled": true, "stored": ["numbered", "partial"]})
    );
    assert_eq!(outputs[1], json!({"stored": ["answer", "found"]}));
    assert_eq!(outputs[2], json!({"holesAdded": 2, "requests": 1}));
    assert_eq!(outputs[3], json!({"holesAdded": 2, "requests": 0}));
}
