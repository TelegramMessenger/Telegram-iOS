use serde_json::{json, Value};

fn observe(actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions});
    crate::common::batch("linked-engine_data_config", &[input])[0].clone()
}

const DEFAULT_LIMITS: [i64; 30] = [
    5, 5, 100, 500, 10, 200, 5, 10, 100, 1024, 4000, 70, 10, 1, 3, 2, 200, 3, 7, 30, 1, 3, 10, 10,
    2678400, 10, 100, 20, 5, 4096,
];

fn changed(changes: &[(usize, i64)]) -> Value {
    let mut limits = DEFAULT_LIMITS;
    for (index, value) in changes {
        limits[*index] = *value;
    }
    json!(limits)
}

fn defaults() -> Value {
    json!({
        "App": [0, null],
        "Limits": [200, 200000, 50, 20, 172800, false, 172800, 172800],
        "UserLimitsFree": DEFAULT_LIMITS,
        "UserLimitsPremium": DEFAULT_LIMITS,
        "SuggestedLocalization": null,
        "SearchBots": ["bing", "gif", "foursquare"],
        "Preference": null,
        "ContentSettings": [[], []],
        "LocalizationList": [],
        "PremiumPromo": "",
        "GlobalAutoremoveTimeout": null,
        "Links": null,
        "GlobalPrivacy": [false, true, true, false, "everybody", false],
        "StoryConfigurationState": [null, null],
        "AudioTranscriptionTrial": [null, 1],
        "Colors replies": [0, 0],
        "Colors profile": [0, 0],
        "ContactsSettings": true,
        "EmojiGame": "unavailable",
        "GlobalNotifications": true,
        "GlobalPostSearchState": null
    })
}

#[test]
fn configuration_items_fall_back_to_builtin_values() {
    assert_eq!(observe(json!([["read"]])), json!([defaults()]));
}

#[test]
fn configuration_items_return_stored_preferences_and_cache_entries() {
    let app = r#"{"dialogs_pinned_limit_default":7,"dialogs_pinned_limit_premium":12,"message_animated_emoji_max":50,"ignore_restriction_reasons":["y","x"],"restriction_add_platforms":["web","ios"]}"#;
    let free = changed(&[(0, 7), (12, 50), (20, 30), (28, 20)]);
    let premium = changed(&[
        (0, 12),
        (1, 100),
        (12, 50),
        (14, 100),
        (15, 100),
        (20, 30),
        (28, 20),
    ]);
    assert_eq!(
        observe(json!([
            ["store", "app", app],
            ["store", "limits", [1, 2, 3, 4, 5, true, 6, 7]],
            ["store", "suggested", ["de", true]],
            ["store", "searchBots", ["img", null, "venue"]],
            ["store", "preference", [9000, "hi"]],
            ["store", "localizations", ["en", "fr"]],
            ["store", "promo", "status"],
            ["store", "autoremove", 86400],
            ["store", "links", "token"],
            ["store", "privacy", [true, false, false, true, 25]],
            ["store", "stories", [10, 20]],
            ["store", "trial", [5, 0]],
            ["store", "colors", ["replies", 11]],
            ["store", "colors", ["profile", 12]],
            ["store", "contacts", false],
            ["store", "emoji", ["h", 100, 3, 4]],
            ["store", "globalNotifications", false],
            ["store", "searchState", [3, 2, 50]],
            ["read"]
        ])),
        json!([{
            "App": [9, 7],
            "Limits": [1, 2, 3, 4, 5, true, 6, 7],
            "UserLimitsFree": free,
            "UserLimitsPremium": premium,
            "SuggestedLocalization": ["de", true],
            "SearchBots": ["img", null, "venue"],
            "Preference": "hi",
            "ContentSettings": [["x", "y"], ["web", "ios"]],
            "LocalizationList": ["en", "fr"],
            "PremiumPromo": "status",
            "GlobalAutoremoveTimeout": 86400,
            "Links": "token",
            "GlobalPrivacy": [true, false, false, true, ["paid", 25], true],
            "StoryConfigurationState": [10, 20],
            "AudioTranscriptionTrial": [5, 0],
            "Colors replies": [11, 0],
            "Colors profile": [12, 0],
            "ContactsSettings": false,
            "EmojiGame": ["h", 100, 3, [4], null],
            "GlobalNotifications": false,
            "GlobalPostSearchState": [3, 2, 50, null]
        }])
    );
}

#[test]
fn multi_item_reads_and_subscriptions_keep_argument_order() {
    let values = [
        json!("a"),
        json!("b"),
        json!("c"),
        json!("d"),
        json!(null),
        json!("f"),
        json!("g"),
        json!(null),
        json!("i"),
        json!(null),
        json!("k"),
    ];
    let mut expected = (1..=6)
        .chain(1..=11)
        .map(|count| json!(values[..count]))
        .collect::<Vec<_>>();
    expected.push(json!([[false, false], "a", null]));
    assert_eq!(
        observe(json!([
            ["store", "preference", [9001, "a"]],
            ["store", "preference", [9002, "b"]],
            ["store", "preference", [9003, "c"]],
            ["store", "preference", [9004, "d"]],
            ["store", "preference", [9006, "f"]],
            ["store", "preference", [9007, "g"]],
            ["store", "preference", [9009, "i"]],
            ["store", "preference", [9011, "k"]],
            ["arities"]
        ])),
        json!([expected])
    );
}
