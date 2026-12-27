mod common;

use common::invoke;
use serde_json::json;

#[test]
fn signed_storage_preserves_the_sign_bit_but_count_ignores_it() {
    let inputs = [
        json!({"raw":i32::MIN}),
        json!({"raw":-1}),
        json!({"raw":-2147483647}),
    ];
    let actual = common::batch("admin-rights", &inputs);
    assert_eq!(
        actual,
        [
            json!([-2147483648i64, 0]),
            json!([-1, 31]),
            json!([-2147483647, 1])
        ]
    );
}

#[test]
fn all_excludes_direct_management_while_channel_includes_it() {
    let all = invoke("admin-rights", json!({"preset":"all"}));
    let channel = invoke("admin-rights", json!({"preset":"channel"}));
    assert_eq!(all, json!([1961663, 17]));
    assert_eq!(channel, json!([1305279, 15]));
}

#[test]
fn community_permissions_are_limited_to_four_actions() {
    let input = json!({"preset":"community"});
    let actual = invoke("admin-rights", input);
    assert_eq!(actual, json!([524817, 4]));
}
