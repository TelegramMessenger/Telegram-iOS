use serde_json::{json, Value};

fn observe(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z5t_clocks", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_read_that_reaches_the_cap_while_the_user_is_active_is_sent_and_a_new_one_starts() {
    let result = observe(json!({"kind": "readMetrics", "steps": [
        ["show"],
        ["at", 1290],
        ["activity"],
        ["at", 1300],
        ["await", 1],
        ["settle"],
        ["at", 1302],
        ["end"]
    ]}));
    assert_eq!(
        result,
        json!([[[9, 300000, 300000, 0.25, 1]], [[9, 2000, 2000, 0.25, 1]]])
    );
}

#[test]
fn a_read_that_reaches_the_cap_while_idle_parks_the_post_until_the_next_input() {
    let result = observe(json!({"kind": "readMetrics", "steps": [
        ["show"],
        ["at", 1400],
        ["await", 1],
        ["at", 1500],
        ["show"],
        ["at", 1550],
        ["settle"],
        ["end"],
        ["at", 1600],
        ["activity"],
        ["at", 1601],
        ["end"]
    ]}));
    assert_eq!(
        result,
        json!([[[9, 400000, 0, 0.25, 1]], [], [[9, 1000, 1000, 0.25, 1]]])
    );
}

#[test]
fn an_unknown_debug_network_profile_is_logged_and_shapes_nothing() {
    let result = observe(json!({
        "kind": "shaper",
        "arguments": ["Telegram", "-debugNetworkProfile", "warp"],
        "responses": [[1000, 100, 100]]
    }));
    assert_eq!(
        result,
        json!({"created": false, "same": true, "holds": [null], "lines": ["unknown profile warp"]})
    );
}

#[test]
fn a_custom_debug_network_profile_from_the_launch_arguments_holds_responses() {
    let result = observe(json!({
        "kind": "shaper",
        "arguments": ["Telegram", "-debugNetworkProfile", "8000000,20"],
        "responses": [[1000, 100, 100], [2000, 100, 100.0105]]
    }));
    assert_eq!(
        result,
        json!({
            "created": true,
            "same": true,
            "holds": [21000, 12500],
            "lines": ["profile=8000000,20 on"]
        })
    );
}
