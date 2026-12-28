use serde_json::json;

#[test]
fn test_login_stops_at_sign_up() {
    super::require_linked_backend();
    let actual = crate::common::batch("linked-x6_flows", &[json!({})])
        .pop()
        .unwrap();
    assert_eq!(actual, json!({"outcome": ["done"], "requests": [1, 1, 0]}));
}
