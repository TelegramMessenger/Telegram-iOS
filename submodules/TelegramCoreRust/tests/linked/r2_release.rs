use crate::common::batch;
use serde_json::json;

#[test]
fn released_owners_and_empty_reset_cycles() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"kind": "empty_resets", "variant": "old"}),
        json!({"kind": "empty_resets", "variant": "core"}),
        json!({"kind": "empty_resets", "variant": "one"}),
        json!({"kind": "poll_difference", "variant": "core"}),
        json!({"kind": "poll_difference", "variant": "one"}),
        json!({"kind": "poll_channel", "variant": "core", "channel": 400}),
        json!({"kind": "poll_channel", "variant": "one", "channel": 400}),
        json!({"kind": "activity", "chat": 300, "user": 200}),
        json!({"kind": "transcription"}),
        json!({"kind": "done_twice", "variant": "core"}),
    ];
    let outputs = batch("linked-r2_release", &inputs);
    assert_eq!(
        outputs[0],
        json!({"contextTookEvents": true, "contextLeft": false, "updating": false})
    );
    for output in &outputs[1..3] {
        assert_eq!(
            output,
            &json!({"contextTookEvents": true, "contextLeft": false, "updating": true})
        );
    }
    for output in &outputs[3..5] {
        assert_eq!(
            output,
            &json!({"released": true, "values": [true], "requests": 0})
        );
    }
    for output in &outputs[5..7] {
        assert_eq!(
            output,
            &json!({"released": true, "coreHeld": true, "requests": 0})
        );
    }
    assert_eq!(
        outputs[7],
        json!({"released": true, "first": 0, "added": 0})
    );
    assert_eq!(outputs[8], json!({"scheduleLines": 1}));
    assert_eq!(outputs[9], json!({"values": [true], "completions": 1}));
}
