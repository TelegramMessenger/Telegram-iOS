use crate::common::batch;
use serde_json::json;

#[test]
fn custom_notification_settings_and_removed_story_operations() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"kind": "settings", "peer": 200, "stored": 5, "pushed": 5}),
        json!({"kind": "settings", "peer": 200, "stored": 6, "pushed": 5}),
        json!({"kind": "stories", "peer": 200, "story": 7, "remove": true}),
        json!({"kind": "stories", "peer": 200, "story": 7, "remove": false}),
        json!({"kind": "views", "peer": 200, "story": 7, "remove": true}),
        json!({"kind": "views", "peer": 200, "story": 7, "remove": false}),
    ];
    let outputs = batch("linked-r2_operations", &inputs);
    assert_eq!(outputs[0], json!({"pending": [], "requests": 0}));
    assert_eq!(outputs[1], json!({"pending": [6], "requests": 0}));
    assert_eq!(outputs[2], json!({"requests": 0, "entries": 0}));
    assert_eq!(outputs[3], json!({"requests": 1, "entries": 0}));
    assert_eq!(outputs[4], json!({"requests": 0, "entries": 0}));
    assert_eq!(outputs[5], json!({"requests": 1, "entries": 0}));
}
